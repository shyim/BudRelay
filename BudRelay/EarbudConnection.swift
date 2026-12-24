import AppKit
import Combine
import CoreAudio
import CoreBluetooth
import Foundation

@MainActor
final class EarbudConnection: ObservableObject {
    nonisolated static let preference = "recoverEarbudAudio"
    let log = ConnectionHistory()
    private var responsiveness: ResponsivenessMonitor?
    @Published private(set) var destination: NativeAudioReturn?
    @Published private(set) var restoring = false
    @Published private(set) var progress = NativeAudioReturn.Progress.connecting
    @Published private(set) var macStep: MacStep?
    @Published private(set) var failure: String?
    private var macTask: Task<Bool, Never>?
    var onMacRequest: (() -> Void)?
    var busy: Bool { restoring || macStep != nil }

    enum MacStep: String {
        case connecting = "Connecting earbuds…"
        case checking = "Checking playback…"
        case switching = "Switching to this Mac…"
    }
    @Published private(set) var available = false
    private let audio: DeviceManager
    private let scanner: FastPairManager
    private let sony: SonyControls
    private let history: DeviceHistory
    private var subscriptions = Set<AnyCancellable>()
    private var policy = RouteRecovery()
    @Published private(set) var preferred = PreferredPair()
    private var startupChecked = false
    private var startupRetry: Task<Void, Never>?
    private var watchingPreferred = false
    @Published private var sleeping = false
    private var wakeWithEarbuds = false
    @Published private var radio: Bool?
    private var ldac = false
    private var lastBuds: ConnectionEvent?
    private var restoreTask: Task<Void, Never>?
    private var recoveryTask: Task<Void, Never>?
    private var settleTask: Task<Void, Never>?
    private var controlLease: Task<Void, Never>?
    private var restoringAutomatically = false
    private var lastCase = Date.distantPast
    private var automatic: Bool {
        UserDefaults.standard.object(forKey: Self.preference) as? Bool ?? true
    }

    init(audio: DeviceManager, scanner: FastPairManager, sony: SonyControls, history: DeviceHistory) {
        self.audio = audio
        self.scanner = scanner
        self.sony = sony
        self.history = history
    }

    func start() {
        responsiveness = ResponsivenessMonitor(log: log)
        let center = NSWorkspace.shared.notificationCenter
        center.publisher(for: NSWorkspace.willSleepNotification)
            .sink { [weak self] _ in self?.sleep() }.store(in: &subscriptions)
        center.publisher(for: NSWorkspace.didWakeNotification)
            .sink { [weak self] _ in self?.wake() }.store(in: &subscriptions)
        audio.$output.combineLatest(audio.$selectedID, audio.$ldacActive, scanner.$bluetoothState)
            .map { _ in () }
            .merge(with: audio.devicesChanged)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.synchronize() }.store(in: &subscriptions)
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.preferencesChanged() }.store(in: &subscriptions)
        // The menu can be built before Bluetooth is ready. Its button
        // observes this object, so forward changes to its other prerequisites.
        sony.reconnectBlocked.dropFirst()
            .sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &subscriptions)
        sony.onControlEvent = { [weak self] event in
            MainActor.assumeIsolated { self?.log.record(event) }
        }
        sony.fastPair.onWriteTimeout = { [weak self] in self?.log.record(.writeTimeout) }
        sony.$settings.compactMap { ConnectionEvent.buds(left: $0.leftConnected, right: $0.rightConnected) }
            .sink { [weak self] state in
                guard let self, state != self.lastBuds else { return }
                self.lastBuds = state
                self.log.record(state)
            }.store(in: &subscriptions)
    }

    func choosePreferred(_ key: String?) {
        preferred.choose(key)
        startupRetry?.cancel()
        startupRetry = nil
        if watchingPreferred {
            cancel()
            policy.cancel()
            watchingPreferred = false
            destination = nil
        }
        startupChecked = false
        synchronize()
    }

    private func preferencesChanged() {
        if !automatic {
            recoveryTask?.cancel()
            if restoringAutomatically { cancel() }
        }
        updateCaseWatch()
    }

    var genericDestination: Bool {
        guard let target = destination?.target else { return false }
        if target.canMonitor { return target.isGenericHeadset }
        return history.key == DeviceHistory.identifier(target.uid) && history.profile.genericHeadset == true
    }

    private func updateCaseWatch() {
        let cards = UserDefaults.standard.object(forKey: "showConnectionPanel") as? Bool ?? true
        let watch = !sleeping && !audio.ldacActive && scanner.bluetoothState == .poweredOn &&
            ((cards && audio.output?.profile.fastPair == true) ||
             (automatic && policy.armed && !genericDestination))
        let name = audio.output?.canMonitor == true ? audio.output?.name : destination?.target.name
        scanner.watchCaseFor = watch ? name : nil
    }

    private func synchronize() {
        defer { updateCaseWatch() }
        if audio.ldacActive != ldac {
            ldac = audio.ldacActive
            log.record(ldac ? .ldac : .native)
        }
        if ldac {
            policy.cancel()
            watchingPreferred = false
            startupChecked = true
            cancel()
            releaseControls()
            available = false
            return
        }
        guard !sleeping else { return }
        let enabled = scanner.bluetoothState == .poweredOn
        let radioReturned = radio == false && enabled
        if radio != enabled {
            if radio != nil { log.record(enabled ? .bluetoothOn : .bluetoothOff) }
            radio = enabled
        }
        if !enabled && busy { cancel() }
        if !enabled { releaseControls() }
        if let output = audio.output, output.canMonitor, let address = output.bluetoothAddress,
           let pair = NativeAudioReturn(target: output, address: address) {
            startupChecked = true
            if let old = destination, old.target.uid != output.uid, preferred.matches(old.target.uid) {
                preferred.pause(true)
            }
            watchingPreferred = false
            if preferred.suspended && preferred.matches(output.uid) { preferred.pause(false) }
            settleTask?.cancel()
            settleTask = nil
            if destination?.target.uid == output.uid && destination?.target != output { destination = pair }
            if policy.state != .selected || destination?.target.uid != output.uid {
                if destination?.target.uid != output.uid { releaseControls() }
                failure = nil
                destination = pair
                policy.selected()
                lastBuds = nil
                log.record(.selected)
            }
            if !available { available = true }
            return
        }
        let id = audio.selectedID
        let builtIn = id.map(BluetoothOutput.isBuiltIn) ?? false
        if enabled, !startupChecked, let id, !busy, !sleeping {
            checkPreferred(id: id, builtIn: builtIn)
        }
        if enabled, destination == nil { destination = NativeAudioReturn.paired(key: history.key) }
        guard let destination else { return }
        let published = destination.target.republished() != nil
        let appeared = published && !available
        if available != published { available = published }
        guard policy.armed else { return }
        if policy.state == .selected {
            log.record(.lost)
            lastCase = .distantPast
            failure = nil
            releaseControls()
        }
        // Core Audio can announce the temporary fallback before removing
        // the old headset. Let publication settle before deciding intent.
        if published && builtIn && policy.state == .selected {
            policy.lost(current: nil, builtIn: false, stillAvailable: false)
            settleTask?.cancel()
            settleTask = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(900)) } catch { return }
                guard let self else { return }
                self.settleTask = nil
                self.synchronize()
            }
            return
        }
        if policy.state == .waiting, settleTask != nil, builtIn { return }
        policy.lost(current: id, builtIn: builtIn, stillAvailable: published)
        if !policy.armed {
            watchingPreferred = false
            if preferred.matches(destination.target.uid) { preferred.pause(true) }
            recoveryTask?.cancel()
            settleTask?.cancel()
            settleTask = nil
            log.record(.changed)
        } else if automatic && !busy && (radioReturned || appeared), let id, policy.state == .fallback(id) {
            // A late radio or a republished output can arrive after the wake
            // window, even when the case never issued a display request.
            recover()
        }
    }

    private func checkPreferred(id: AudioDeviceID, builtIn: Bool) {
        guard automatic, let key = preferred.key, !preferred.suspended, builtIn else {
            startupChecked = true
            return
        }
        guard let pair = NativeAudioReturn.paired(key: key) else {
            // A cold Bluetooth stack can publish its pairings after reporting
            // poweredOn. Wait briefly without making a connection request.
            if startupRetry == nil {
                startupRetry = Task { [weak self] in
                    for _ in 0..<4 {
                        do { try await Task.sleep(for: .seconds(1)) } catch { return }
                        guard let self, !self.startupChecked, self.preferred.key == key,
                              self.audio.selectedID == id else { return }
                        self.synchronize()
                    }
                }
            }
            return
        }
        startupChecked = true
        guard policy.watchPreferred(id, builtIn: builtIn, matches: preferred.matches(pair.target.uid),
                                    suspended: preferred.suspended) else { return }
        destination = pair
        watchingPreferred = true
        if pair.target.republished() != nil || pair.target.connectedDevice != nil {
            log.record(.preferred)
            recover()
        }
    }

    private func sleep() {
        guard !sleeping else { return }
        responsiveness?.setSleeping(true)
        sleeping = true
        log.record(.sleeping)
        lastCase = .distantPast
        wakeWithEarbuds = !audio.ldacActive && audio.output?.canMonitor == true
        cancel()
        releaseControls()
        updateCaseWatch()
        if !audio.ldacActive { audio.suspend(true) }
    }

    private func wake() {
        responsiveness?.setSleeping(false)
        sleeping = false
        log.record(.waking)
        if wakeWithEarbuds { policy.woke(at: ProcessInfo.processInfo.systemUptime) }
        wakeWithEarbuds = false
        audio.suspend(false)
        synchronize()
        if automatic && policy.armed { recover() }
    }

    func caseOpened() {
        let now = Date()
        defer { lastCase = now }
        guard !sleeping, !audio.ldacActive, now.timeIntervalSince(lastCase) > 30 else { return }
        log.record(.caseOpened)
        if automatic && policy.armed { recover() }
    }

    private func recover() {
        guard !busy else { return }
        recoveryTask?.cancel()
        recoveryTask = Task { [weak self] in
            // Wait for the radio, native audio devices and default selection
            // to settle. There is no background reconnect loop.
            for tick in 0..<18 {
                do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
                guard let self, !self.sleeping, !self.audio.ldacActive, self.automatic,
                      self.policy.armed, !self.busy else { return }
                self.audio.refresh()
                guard tick >= 2, self.scanner.bluetoothState == .poweredOn else { continue }
                self.synchronize()
                guard self.policy.armed else { return }
                if let output = self.audio.output, output.canMonitor {
                    self.refreshControls(output, force: false)
                    return
                }
                guard self.settleTask == nil, self.audio.selectedID != nil else { continue }
                self.reconnect(automatic: true)
                return
            }
        }
    }

    var canReconnect: Bool {
        destination != nil && scanner.bluetoothState == .poweredOn && !sleeping &&
            !audio.ldacActive && !sony.pending && !sony.playback.inCall && !busy
    }

    func reconnect(automatic: Bool = false, controlsOnly: Bool = false) {
        guard canReconnect, let destination else { return }
        guard !automatic || self.automatic else { return }
        if !automatic {
            recoveryTask?.cancel()
            log.record(.manual)
        }
        failure = nil
        if let current = BluetoothOutput.current(), current.uid == destination.target.uid {
            audio.refresh()
            if let output = audio.output { refreshControls(output, force: !automatic) }
            return
        }
        // The output can change while the menu is still tracking a click.
        guard !controlsOnly else { audio.refresh(); return }
        guard allowRouteChange(automatic: automatic) else { return }
        guard let original = BluetoothOutput.defaultID else {
            if !automatic {
                log.record(.failed)
                failure = "Mac audio isn’t ready. Try again in a moment."
            }
            return
        }
        guard policy.permits(original, automatic: automatic, bluetooth: scanner.bluetoothState == .poweredOn,
                             ldac: audio.ldacActive, sleeping: sleeping, busy: sony.pending || sony.playback.inCall),
              !automatic || BluetoothOutput.isBuiltIn(original) else { return }
        guard destination.target.pairedDevice != nil else {
            log.record(.unpaired)
            failure = "Pair the earbuds in Bluetooth Settings first."
            return
        }
        progress = .connecting
        restoring = true
        restoringAutomatically = automatic
        log.record(.restoring)
        restoreTask = Task { [weak self] in
            guard let self else { return }
            var blocked: ConnectionEvent?
            let result = await destination.restore(replacing: original, progress: { step in
                if self.progress != step {
                    self.progress = step
                    if step == .retrying { self.log.record(.retryAudio) }
                }
            }) {
                guard !self.sleeping, !self.audio.ldacActive, self.scanner.bluetoothState == .poweredOn,
                      !self.sony.pending, !automatic || (self.automatic && self.policy.armed) else { return false }
                blocked = RouteActivity.blocker(Playback.routeActivity(), inCall: self.sony.playback.inCall,
                                                protectOutput: automatic)
                return blocked == nil
            }
            guard !Task.isCancelled else { return }
            self.restoreTask = nil
            self.restoring = false
            self.restoringAutomatically = false
            self.audio.refresh()
            if let output = self.audio.output, output.uid == destination.target.uid {
                self.log.record(.restored)
                self.refreshControls(output, force: false)
            } else if let selected = BluetoothOutput.defaultID, selected != original {
                self.log.record(.changed)
            } else if let blocked {
                self.log.record(blocked)
                self.failure = blocked.help?.0
            } else {
                switch result {
                case .unpaired: self.log.record(.unpaired)
                case .unavailable: self.log.record(.noLink)
                case .missingAudio: self.log.record(.noAudio)
                case .selectionFailed: self.log.record(.selectionFailed)
                case .launchFailed: self.log.record(.helperFailed)
                case .changed: self.log.record(.changed)
                case .canceled, .restored: self.log.record(.canceled)
                }
                self.failure = result.message
            }
        }
    }

    private func allowRouteChange(automatic: Bool) -> Bool {
        guard let issue = RouteActivity.blocker(Playback.routeActivity(), inCall: sony.playback.inCall,
                                               protectOutput: automatic) else { return true }
        log.record(issue)
        failure = issue.help?.0
        return false
    }

    // A manual source request owns a separate observer until readback.
    // Closing the popover cannot release the channel halfway through it.
    @discardableResult
    func useThisMac() -> Task<Bool, Never>? {
        guard canReconnect, let target = destination?.target, allowRouteChange(automatic: false) else { return nil }
        onMacRequest?()
        log.record(.macRequested)
        failure = nil
        recoveryTask?.cancel()
        if BluetoothOutput.current()?.uid != target.uid {
            reconnect()
            guard restoring || audio.output?.uid == target.uid else { return nil }
        } else {
            audio.refresh()
        }
        macStep = .connecting
        macTask = Task { [weak self] in
            guard let self else { return false }
            while self.restoring {
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return false }
            }
            guard !Task.isCancelled else { return false }
            defer {
                if !Task.isCancelled {
                    self.macStep = nil
                    self.macTask = nil
                }
            }
            for _ in 0..<40 {
                guard self.audio.output?.uid == target.uid, self.audio.output?.canMonitor != true else { break }
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return false }
            }
            guard self.failure == nil, let output = self.audio.output, output.canMonitor, output.uid == target.uid,
                  self.stillSelected(output) else { return false }
            guard output.hasSonyService else { self.log.record(.macReady); return true }
            self.macStep = .checking
            self.sony.observe(output, from: .macRequest)
            defer { self.sony.observe(nil, from: .macRequest) }
            let problem = await self.claimSource(output)
            guard !Task.isCancelled else { return false }
            guard self.stillSelected(output) else { self.log.record(.changed); return false }
            if let problem {
                self.failure = problem
                self.log.record(.macFailed)
            } else {
                self.log.record(.macReady)
            }
            return problem == nil
        }
        return macTask
    }

    private func stillSelected(_ output: BluetoothOutput) -> Bool {
        !sleeping && scanner.bluetoothState == .poweredOn && !audio.ldacActive &&
            audio.output == output && output.isCurrent
    }

    private func claimSource(_ output: BluetoothOutput) async -> String? {
        var checkpoint: UInt64?
        var sent: String?
        var confirmed = false
        for tick in 0..<150 {
            guard !Task.isCancelled, stillSelected(output), sony.output == output, sony.error == nil else {
                return "Mac audio is selected. Reconnect Sony controls to check playback."
            }
            if let caps = sony.capabilities, !caps.peripherals || !caps.functions.contains(0xd2) { return nil }
            if sony.playback.inCall { return "Finish the call before switching devices." }
            if let sent {
                if !sony.pending {
                    if confirmed && sony.multipoint.activeID == sent { return nil }
                    return sony.sourceError ?? "Couldn’t confirm the switch. Refresh Devices to check playback."
                }
            } else {
                guard !sony.pending else { return "The earbuds are busy. Try again." }
                if tick >= 90 { break }
                if sony.reconnecting { checkpoint = nil }
                if !sony.reconnecting, sony.playback.state != nil, sony.multipoint.enabled != nil,
                   sony.multipoint.enabled == false || sony.multipoint.listQuery != nil {
                    if checkpoint != sony.linkGeneration {
                        checkpoint = sony.linkGeneration
                        sony.checkProfileContext()
                    } else if !sony.checkingProfile {
                        switch sony.multipoint.macAction(local: SonySource.localAddress) {
                        case .ready: return nil
                        case .unavailable: return "Couldn’t identify this Mac. Refresh Devices and try again."
                        case .unsupported: return "Start playback on this Mac to switch devices."
                        case .select(let id):
                            macStep = .switching
                            sent = id
                            sony.selectSource(id) { confirmed = true }
                        }
                    }
                }
            }
            do { try await Task.sleep(for: .milliseconds(100)) } catch { return nil }
        }
        return "Mac audio is selected. Couldn’t confirm the playback device."
    }

    func dismissFailure() { failure = nil }

    func cancelReconnect() {
        if restoring {
            if let target = destination?.target, preferred.matches(target.uid) { preferred.pause(true) }
            watchingPreferred = false
            policy.cancel()
        }
        cancel()
        updateCaseWatch()
    }

    private func cancel() {
        recoveryTask?.cancel()
        settleTask?.cancel()
        settleTask = nil
        restoreTask?.cancel()
        restoreTask = nil
        if busy { log.record(.canceled) }
        macTask?.cancel()
        macTask = nil
        macStep = nil
        restoring = false
        restoringAutomatically = false
        failure = nil
    }

    // Keep a manual request alive even when the menu immediately closes.
    private func refreshControls(_ output: BluetoothOutput, force: Bool) {
        guard output.canMonitor, !sony.pending, !sony.playback.inCall, !audio.ldacActive, output.isCurrent else { return }
        controlLease?.cancel()
        let alreadyOpen = sony.output == output
        sony.observe(output, from: .recovery)
        if alreadyOpen && !output.isGenericHeadset {
            if force { sony.connect(to: output) }
            else if !sony.reconnecting { sony.refreshLink() }
        }
        controlLease = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(12)) } catch { return }
            self?.releaseControls()
        }
    }

    private func releaseControls() {
        controlLease?.cancel()
        controlLease = nil
        sony.observe(nil, from: .recovery)
    }
}
