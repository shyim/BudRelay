import Combine
import AppKit
import CoreBluetooth
import Foundation
import WidgetKit

// The menu extra stays alive when the last window closes. Own the connection,
// alerts and playback monitor here so they don't depend on a view being visible.
@MainActor
final class EarbudService: ObservableObject {
    static let shared = EarbudService()
    let scanner = FastPairManager()
    let audio = DeviceManager()
    let sony = SonyControls()
    let switching = AutomaticSwitching()
    let history = DeviceHistory()
    let profiles = AdaptiveProfiles()
    lazy var connection = EarbudConnection(audio: audio, scanner: scanner, sony: sony, history: history)
    let shortcuts = GlobalShortcuts()
    #if BUDRELAY_LDAC
    let ldac = LDACSession()
    #endif
    private let widget = BatteryWidgetServer()
    private var showWidget = false
    private let panel = StatusPanel()
    private var observers = Set<AnyCancellable>()
    private var output: BluetoothOutput?
    private var showConnections = true
    private var batteryPreferences = BatteryPreferences()
    @Published private(set) var menuBattery = Batteries()
    private var menuExpiry: Task<Void, Never>?
    private var lastBatteryReading = Date.distantPast
    private var drain = UnevenDrain()
    private var keepHistory = false
    private var autoSwitch = false
    private var lowBattery = [String: LowBatteryAlerts]()
    private var chargeAlerts = [String: ChargeTargetAlert]()
    private var presentingConnection = false
    private var lastHint = Date.distantPast
    private var snapshot: Task<Void, Never>?
    private var batteryTimer: Timer?
    private var playbackTimer: Timer?
    private var automation = PlaybackAutomation()
    private var playbackConnection = PlaybackConnection()
    private var automationGeneration = 0
    private var cooldown = Date.distantPast
    private var checkedMultipoint = Date.distantPast

    init() {
        scanner.$bluetoothState.map { $0 == .poweredOn }.removeDuplicates()
            .sink { [weak audio] in audio?.setBluetoothReady($0) }.store(in: &observers)
        connection.start()
        connection.onMacRequest = { [weak self] in
            guard let self else { return }
            self.cancelAutomation()
            #if BUDRELAY_LDAC
            self.ldac.cancelAutomation()
            #endif
            self.panel.close()
            self.cooldown = Date().addingTimeInterval(15)
        }
        scanner.onCaseOpen = { [weak self] in self?.caseOpened() }
        sony.onSourceList = { [weak self] old, reply in self?.sourcesUpdated(from: old, reply: reply) }
        shortcuts.onPress = { [weak self] shortcut in self?.perform(shortcut) }
        shortcuts.$enabled.combineLatest(shortcuts.$error, connection.$destination, audio.$ldacActive)
            .map { _ in () }.merge(with: scanner.$bluetoothState.map { _ in () })
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.updateShortcuts() }.store(in: &observers)
        history.$key.removeDuplicates().sink { [weak switching] in switching?.selectPair($0) }
            .store(in: &observers)
        switching.$ignoredApps.combineLatest(switching.$returnWhenIdle, switching.$preferredSource).dropFirst()
            .sink { [weak self] _ in self?.cancelAutomation() }.store(in: &observers)
        switching.$returnDelay.combineLatest(switching.$stayUntil).dropFirst()
            .sink { [weak self] _ in self?.automation.interruptSample() }.store(in: &observers)
        sony.$playback.map(\.inCall).removeDuplicates().filter { $0 }
            .sink { [weak self] _ in self?.cancelAutomation() }.store(in: &observers)
        sony.onBatteryReading = { [weak self] in
            guard let self, let target = self.output, self.sony.output == target, self.audio.output == target else { return }
            self.lastBatteryReading = Date()
            self.updateMenu(self.sony.settings.batteries)
        }
        readPreferences()
        switching.$enabled.combineLatest(switching.$pausedUntil)
            .receive(on: DispatchQueue.main).sink { [weak self] _ in self?.readPreferences() }
            .store(in: &observers)
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: DispatchQueue.main).sink { [weak self] _ in self?.readPreferences() }
            .store(in: &observers)
        #if BUDRELAY_LDAC
        ldac.bind(audio: audio, history: history, sony: sony, scanner: scanner) { [weak self] in
            self?.connection.busy != false
        }
        ldac.monitor(output: audio.$output, bluetooth: scanner.$bluetoothState, playback: sony.$playback)
        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .sink { [weak ldac] _ in ldac?.refreshDriver() }.store(in: &observers)
        // A takeover briefly republishes the native output. Don't treat it as
        // a new connection or automatically switch sources during that time.
        ldac.$status.map(\.active).removeDuplicates()
            .sink { [weak audio] in audio?.ldacActive = $0 }.store(in: &observers)
        #endif
        audio.$output.combineLatest(scanner.$bluetoothState)
            .map { output, bluetooth in
                bluetooth == .poweredOn && output?.canMonitor == true ? output : nil
            }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.changeOutput($0) }.store(in: &observers)
        audio.$output.combineLatest(scanner.$bluetoothState, audio.$ldacActive)
            .map { output, bluetooth, ldac in
                !ldac && bluetooth == .poweredOn && output?.hasSonyService == true ? output : nil
            }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] target in
                guard let self else { return }
                self.profiles.observe(target, sony: self.sony)
            }.store(in: &observers)
        sony.$capabilities.compactMap { $0?.model }
            .sink { [weak self] model in
                guard let self, let output = self.output, output == self.sony.output, output == self.audio.output else { return }
                self.history.updateModel(model)
            }.store(in: &observers)
        sony.$settings.map(\.firmware).removeDuplicates().compactMap { $0 }
            .sink { [weak self] version in
                guard let self, let output = self.output, output == self.sony.output, output == self.audio.output else { return }
                self.history.updateFirmware(version)
            }.store(in: &observers)
        sony.$playback.combineLatest(sony.$macAudioIdle).map { playback, idle -> Bool? in
            guard playback.state != nil else { return nil }
            return playback.state == .playing && !playback.inCall && !idle
        }.removeDuplicates().compactMap { $0 }
            .sink { [weak self] listening in
                guard let self, let output = self.output, output == self.sony.output, output == self.audio.output else { return }
                self.history.record(self.sony.settings.batteries, listening: listening)
                if !listening { _ = self.drainWarning(self.sony.settings.batteries, listening: false) }
            }.store(in: &observers)
        // Save the last valid packet before a disconnect can cancel the
        // debounced alert update. Equal percentages can have new timestamps.
        sony.$settings.removeDuplicates {
            $0.leftConnected == $1.leftConnected && $0.rightConnected == $1.rightConnected &&
            $0.batteryReports == $1.batteryReports
        }
            .sink { [weak self] settings in
                guard let self, let output = self.output, output == self.sony.output, output == self.audio.output else { return }
                var missing = Set<BatteryPart>()
                if settings.leftConnected == false { missing.insert(.left) }
                if settings.rightConnected == false { missing.insert(.right) }
                self.history.remember(settings.batteryReports, for: output, disconnected: missing)
            }.store(in: &observers)
        sony.$settings.map(\.batteries).removeDuplicates()
            .debounce(for: .milliseconds(350), scheduler: DispatchQueue.main)
            .sink { [weak self] in self?.updateBatteries($0) }.store(in: &observers)
    }

    private func readPreferences() {
        let defaults = UserDefaults.standard
        let connections = defaults.object(forKey: "showConnectionPanel") as? Bool ?? true
        let preferences = BatteryPreferences(defaults)
        let share = defaults.bool(forKey: BatteryWidgetMessage.preference)
        let automatic = switching.active
        guard connections != showConnections || preferences != batteryPreferences || automatic != autoSwitch ||
                keepHistory != history.keepHistory || share != showWidget else { return }
        if share != showWidget {
            showWidget = share
            widget.setEnabled(share)
            if !share { WidgetCenter.shared.reloadTimelines(ofKind: BatteryWidgetMessage.kind) }
        }
        keepHistory = history.keepHistory
        showConnections = connections
        if preferences.difference != batteryPreferences.difference { drain = UnevenDrain() }
        if preferences.chargeTarget != batteryPreferences.chargeTarget { chargeAlerts.removeAll() }
        if preferences.buds == 0 { lowBattery.removeAll() }
        if preferences.chargingCase == 0 {
            for id in Array(lowBattery.keys) { _ = lowBattery[id]?.update(Batteries(), chargingCase: 0) }
        }
        batteryPreferences = preferences
        if !preferences.showMenu && preferences.difference == 0 { clearMenu() }
        if !preferences.showMenu && menuBattery != Batteries() { menuBattery = Batteries() }
        autoSwitch = automatic
        changeOutput(output, initial: false)
    }

    private func changeOutput(_ target: BluetoothOutput?, initial: Bool = true) {
        snapshot?.cancel()
        batteryTimer?.invalidate()
        playbackTimer?.invalidate()
        panel.close()
        cancelAutomation()
        if output != target {
            switching.endStay()
            playbackConnection = PlaybackConnection()
            clearMenu()
            drain = UnevenDrain()
        }
        if output != target, showWidget, widget.reading != nil {
            widget.reading = nil
            WidgetCenter.shared.reloadTimelines(ofKind: BatteryWidgetMessage.kind)
        }
        output = target
        updateShortcuts()
        presentingConnection = false
        guard let target else { sony.observe(nil, from: .background); return }
        if initial { history.connected(target) }
        if autoSwitch && target.hasSonyService {
            sony.observe(target, from: .background)
            playbackTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.checkPlayback() }
            }
        } else {
            sony.observe(nil, from: .background)
        }
        // Without background checks, only sample a channel already open for
        // another reason (e.g. someone viewing the battery chart).
        batteryTimer = Timer.scheduledTimer(withTimeInterval: 120, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.batteryPreferences.monitor || self.keepHistory || self.showWidget ||
                    self.history.profile.drainTrend != nil || self.sony.output == target else { return }
                self.readBatterySnapshot(show: false)
            }
        }
        batteryTimer?.tolerance = 12
        if batteryPreferences.monitor || keepHistory || showWidget || (initial && showConnections) { readBatterySnapshot(show: initial && showConnections) }
    }

    private func caseOpened() {
        connection.caseOpened()
        let now = Date()
        defer { lastHint = now }
        guard showConnections, now.timeIntervalSince(lastHint) > 30 else { return }
        readBatterySnapshot(show: true)
    }

    private func readBatterySnapshot(show: Bool) {
        guard let output else { return }
        if show { lastHint = Date() }
        snapshot?.cancel()
        presentingConnection = show
        sony.observe(output, from: .background)
        if !output.isGenericHeadset { sony.refreshBatteries() }
        if output.hasSonyService && !autoSwitch { sony.checkMultipoint() }
        snapshot = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            self?.finishSnapshot(for: output)
            try? await Task.sleep(for: .seconds(7))
            guard !Task.isCancelled, let self else { return }
            self.presentingConnection = false
            if !self.autoSwitch || !output.hasSonyService { self.sony.observe(nil, from: .background) }
        }
    }

    private func finishSnapshot(for target: BluetoothOutput) {
        guard target == output, target == audio.output else { return }
        updateBatteries(sony.settings.batteries)
        if presentingConnection, sony.showsEarbuds, target.connectedDevice != nil {
            presentingConnection = false
            panel.show(.connected, for: history.title(for: target), batteries: Batteries())
        }
    }

    private func clearMenu() {
        menuExpiry?.cancel()
        lastBatteryReading = .distantPast
        if menuBattery != Batteries() { menuBattery = Batteries() }
    }

    private func updateMenu(_ values: Batteries) {
        guard batteryPreferences.showMenu else { return }
        let age = Date().timeIntervalSince(lastBatteryReading)
        guard (0..<300).contains(age) else { clearMenu(); return }
        menuExpiry?.cancel()
        if menuBattery != values { menuBattery = values }
        menuExpiry = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(300 - age)) } catch { return }
            self?.clearMenu()
        }
    }

    private func drainWarning(_ values: Batteries, listening: Bool) -> UnevenDrain.Warning? {
        guard batteryPreferences.difference > 0 else { return nil }
        let sample = BatterySample(date: Date(), values: values, listening: listening, session: history.profile.connectedAt)
        return drain.update(sample, threshold: batteryPreferences.difference)
    }

    private func updateBatteries(_ values: Batteries) {
        guard let output, output == sony.output, output == audio.output, values == sony.settings.batteries else { return }
        let listening = sony.playback.state == .playing && !sony.playback.inCall && !sony.macAudioIdle
        history.record(values, listening: listening)
        updateMenu(values)
        if showWidget {
            let parts = values.headphones.map { [$0] } ?? [values.left, values.right, values.chargingCase]
            let old = widget.reading
            let next = values == Batteries() ? nil :
                BatteryWidgetMessage(sampled: Date(), levels: parts.map(\.level), charging: parts.map(\.charging))
            widget.reading = next
            if old?.levels != next?.levels || old?.charging != next?.charging {
                WidgetCenter.shared.reloadTimelines(ofKind: BatteryWidgetMessage.kind)
            }
        }
        let prefs = batteryPreferences
        let low = lowBattery[output.uid, default: LowBatteryAlerts()].update(values, buds: prefs.buds, chargingCase: prefs.chargingCase)
        if !low.isEmpty {
            presentingConnection = false
            panel.show(.low(low), for: history.title(for: output), batteries: values)
            return
        }
        if prefs.chargeTarget > 0, panel.visibleSwitch == nil,
           chargeAlerts[output.uid, default: ChargeTargetAlert()].update(sony.settings.batteryReports,
                                                                        target: prefs.chargeTarget, at: Date()) {
            presentingConnection = false
            panel.show(.charged(prefs.chargeTarget), for: history.title(for: output), batteries: values)
            return
        }
        if Date().timeIntervalSince(lastBatteryReading) < 30, let warning = drainWarning(values, listening: listening) {
            presentingConnection = false
            panel.show(.uneven(warning), for: history.title(for: output), batteries: values)
            return
        }
        if presentingConnection, values != Batteries() {
            presentingConnection = false
            panel.show(.connected, for: history.title(for: output), batteries: values)
        } else {
            panel.refresh(values, for: history.title(for: output))
        }
    }

    private func updateShortcuts() {
        shortcuts.setConnected(output?.hasSonyService == true && !audio.ldacActive, savedPair: !audio.ldacActive && connection.destination != nil && scanner.bluetoothState == .poweredOn)
        sony.observe(shortcuts.enabled && shortcuts.error == nil && output?.hasSonyService == true ? output : nil, from: .shortcuts)
    }

    private func perform(_ shortcut: PlaybackShortcut) {
        guard shortcuts.enabled, shortcuts.error == nil, !audio.ldacActive else { return }
        if shortcut == .useMac { connection.useThisMac(); return }
        guard !connection.busy else { return }
        if shortcut == .reconnect { connection.reconnect(); return }
        guard let output, output == audio.output, output == sony.output,
              !audio.ldacActive, !sony.pending,
              let action = shortcut.action(playback: sony.playback, sources: sony.multipoint, settings: sony.settings) else { return }
        switch action {
        case .mode(let value): sony.setMode(value)
        case .preset(let value): sony.setPreset(value)
        case .reconnect, .useMac: break
        case .media(let command): sony.controlPlayback(command)
        case .switchTo(let destination): sony.selectSource(destination)
        }
    }

    private func cancelAutomation() {
        automation = PlaybackAutomation()
        automationGeneration += 1
    }

    private func checkPlayback() {
        if sony.multipoint.enabled == false {
            playbackConnection = PlaybackConnection()
            switching.endStay()
        }
        if Date().timeIntervalSince(checkedMultipoint) >= 30, output == sony.output, !sony.pending {
            checkedMultipoint = Date()
            sony.checkMultipoint()
        }
        // Some earbuds only report an external switch on a list read.
        if let change = panel.visibleSwitch {
            if sony.playback.inCall || !change.canUndo(in: sony.multipoint) {
                panel.close()
            } else {
                sony.refreshPlaybackSource()
            }
        }
        guard !connection.busy, autoSwitch, switching.active, !sony.playback.inCall, let output, output == sony.output,
              output == audio.output, sony.multipoint.sources?.count == 2, let mac = SonySource.localAddress else {
            cancelAutomation()
            return
        }
        if automation.returning, let blocker = RouteActivity.blocker(Playback.routeActivity(),
            inCall: sony.playback.inCall, protectOutput: false) {
            cancelAutomation()
            connection.log.record(blocker)
            return
        }
        guard !sony.pending, automation.returning || Date() >= cooldown else {
            automation.interruptSample()
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        if automation.replyExpired(at: now) {
            connection.log.record(.unknownActivity)
            cancelAutomation()
            // A transport ACK can arrive without the requested report.
            // Probe the control channel independently. Never retry a switch.
            sony.checkConnection(afterSwitchTimeout: true)
            return
        }
        let clients = Playback.clients(on: output, excluding: switching.ignoredApps)
        if automation.sample(clients, in: sony.multipoint, localID: mac, now: now,
                             delay: TimeInterval(switching.returnDelay), staying: switching.stayUntil != nil) {
            sony.checkAutomaticSwitch()
        }
    }

    private func sourcesUpdated(from old: SonyMultipoint, reply: Bool) {
        guard let output, output == sony.output, output == audio.output else { return }
        let state = sony.multipoint
        let preferred = playbackConnection.joined(state, preferred: switching.preferredSource,
                                                  localID: SonySource.localAddress)
        if switching.stayUntil != nil && state.activeSource?.isLocal != true { switching.endStay() }
        guard !connection.busy, autoSwitch, switching.active, !sony.playback.inCall else { return }
        let visible = panel.visibleSwitch
        if let visible, !visible.canUndo(in: state) { panel.close() }
        if old.sources != state.sources || old.activeID != state.activeID {
            // A matching notification can arrive before our own readback.
            // Keep that completion valid, but discard any previous return.
            if sony.switchingTo == state.activeID && state.activeID != nil {
                automation = PlaybackAutomation()
            } else {
                cancelAutomation()
            }
            if let id = state.activeID, let transition = SourceSwitch(state: old, destination: id),
               transition.canUndo(in: state) {
                cooldown = Date().addingTimeInterval(10)
                if sony.switchingTo == nil { offerUndo(transition, on: output, replacing: visible) }
            } else if let preferred, !sony.pending, switching.stayUntil == nil, Date() >= cooldown {
                automation.preferOnConnection(preferred)
            }
            return
        }
        let applyingPreference = automation.checkingPreference
        guard reply, automation.awaitingReply, sony.switchContextReady, !sony.pending,
              switching.stayUntil == nil,
              automation.returning || Date() >= cooldown,
              let change = automation.confirm(in: state,
                  clients: Playback.clients(on: output, excluding: switching.ignoredApps),
                  now: ProcessInfo.processInfo.systemUptime) else { return }
        // A connection preference requires silence on both devices. Never
        // let an ignored Mac client mask active playback for this decision.
        if let event = RouteActivity.blocker(Playback.routeActivity(), inCall: sony.playback.inCall,
                                             protectOutput: applyingPreference) ??
            RouteActivity.switchBlocker(sony.playback, protectingMedia: applyingPreference || change.to.isLocal) {
            connection.log.record(event)
            cancelAutomation()
            return
        }
        let generation = automationGeneration
        sony.selectSource(change.to.id) { [weak self] in
            guard let self, generation == self.automationGeneration, self.switching.active,
                  !self.sony.playback.inCall, self.output == output, self.audio.output == output,
                  change.canUndo(in: self.sony.multipoint) else { return }
            if change.to.isLocal {
                if !applyingPreference && self.switching.returnWhenIdle { self.automation.didTakeOver(change) }
            } else {
                // A new start right after a completed automatic return is valid.
                self.cooldown = .distantPast
            }
            self.offerUndo(change, on: output, replacing: visible)
        }
    }

    private func offerUndo(_ transition: SourceSwitch, on output: BluetoothOutput, replacing visible: SourceSwitch?) {
        guard autoSwitch, switching.active, !sony.playback.inCall, output == self.output, !transition.reverses(visible),
              transition.canUndo(in: sony.multipoint) else { return }
        panel.show(.switched(transition, { [weak self] in
            guard let self, self.autoSwitch, self.switching.active, self.output == output, !self.sony.pending,
                  !self.sony.playback.inCall,
                  transition.canUndo(in: self.sony.multipoint) else { return }
            self.cancelAutomation()
            self.cooldown = Date().addingTimeInterval(15)
            self.sony.selectSource(transition.from.id)
        }), for: history.title(for: output), batteries: sony.settings.batteries)
    }
}
