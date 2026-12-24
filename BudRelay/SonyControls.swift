import Combine
import Foundation

// Retry only the control handshake. A connection that repeatedly opens and
// closes shouldn't restart the retry budget on each successful first packet.
struct SonyRecovery {
    private var attempts = 0
    private var healthySince: TimeInterval?

    mutating func receivedSettings(at now: TimeInterval) {
        if healthySince == nil { healthySince = now }
    }

    mutating func retryDelay(at now: TimeInterval) -> TimeInterval? {
        if let healthySince, now - healthySince >= 20 { attempts = 0 }
        healthySince = nil
        guard attempts < 2 else { return nil }
        attempts += 1
        return attempts == 1 ? 0.6 : 1.8
    }
}

final class SonyControls: ObservableObject {
    enum Surface { case window, menu, finder, background, sound, shortcuts, info, earbuds, profiles, applyingProfile, recovery, codec, intent, macRequest }

    @Published private(set) var settings = SonySettings()
    @Published private(set) var earbuds = EarbudSettings()
    @Published private(set) var earbudError: String?
    @Published private(set) var profileFunctions = Set<UInt8>()
    @Published private(set) var playback = SonyPlayback()
    @Published private(set) var macAudioIdle = false
    private var activityTimer: Timer?
    private var activity = MacPlaybackActivity()
    @Published private(set) var playbackError: String?
    @Published private(set) var error: String?
    @Published private(set) var reconnecting = false
    @Published private(set) var checkingConnection = false
    private var recovery = SonyRecovery()
    private var connectionTimeout: Timer?
    @Published private(set) var multipoint = SonyMultipoint()
    @Published private(set) var sourceError: String?
    @Published private(set) var restoreMultipoint = false
    private var watch = MultipointWatch()
    private var checkingSwitch = false
    private(set) var switchContextReady = false
    @Published private(set) var bothRemoved: Bool?
    var onBatteryReading: (() -> Void)?
    var onControlEvent: ((ConnectionEvent) -> Void)?
    private var reportedReady = false
    var onSourceList: ((_ previous: SonyMultipoint, _ isReply: Bool) -> Void)?
    @Published private var change: Change?
    var pending: Bool { change != nil }
    var reconnectBlocked: AnyPublisher<Bool, Never> {
        $change.combineLatest($playback)
            .map { change, playback in change != nil || playback.inCall }
            .removeDuplicates()
            .eraseToAnyPublisher()
    }
    var switchingTo: String? {
        if case .source(let id, _) = change { return id }
        return nil
    }

    private enum Change: Equatable {
        case mode(ANCMode), preset(UInt8), multipoint(Bool), source(String, resume: Bool), media(MediaAction), autoPause(Bool)
        case tuning(SoundChange)
        case earbud(EarbudWrite)
        case connection(SonyMultipoint.Connection, String)
        case resume(String), verifyResume(String)
    }

    private(set) var linkGeneration: UInt64 = 0
    let fastPair = FastPairSession()
    private let headset = HeadsetMonitor()
    @Published private(set) var signalStrength: Int?

    private var channel: SonyChannel?
    private var handshake = SonyHandshake()
    @Published private(set) var capabilities: SonyCapabilities?
    var extendedControls: Bool { capabilities?.extended == true }
    var readingSound: Bool {
        error == nil && (capabilities == nil || (capabilities?.telemetryOnly == false && settings.mode == nil && settings.preset == nil))
    }
    var hasSoundControls: Bool { settings.mode != nil || (settings.preset != nil && !settings.presets.isEmpty) }
    var showsEarbuds: Bool {
        if output?.isGenericHeadset == true || settings.headphoneBattery != nil { return false }
        if let model = capabilities?.model { return !model.headphones }
        return !settings.batteryReports.isEmpty
    }
    func canUseLDAC(on target: BluetoothOutput) -> Bool {
        output == target && capabilities?.model?.allowsLDAC == true && playback.supported
    }
    func canFind(_ target: BluetoothOutput?) -> Bool {
        guard let target, target == output, showsEarbuds else { return false }
        let reports = settings.batteryReports
        return extendedControls || (target.profile.fastPair && reports[.left] != nil && reports[.right] != nil)
    }

    @Published private(set) var output: BluetoothOutput?
    private var viewers: Set<Surface> = []
    private var timeout: Timer?
    private var readback: (table: SonyTable, command: UInt8, type: UInt8)?
    private var supportsAlerts = false
    private var supportsWearCheck = false
    private var batteryQueries: [[UInt8]] = []
    private var batteryExpiry: Timer?
    private var tuningQueries: [[UInt8]] = []
    private var supportsCodec = false
    private var supportsConnections = false
    private var poll: Timer?
    private var afterSelection: (() -> Void)?
    private var refreshAfterChange = false
    private var answeredAlert = false
    private var audioFunctions = Set<UInt8>()
    private var checkingPlayback = false
    private var checkingSource = false
    var checkingProfile: Bool { checkingPlayback || checkingSource }

    // All surfaces share the same RFCOMM channel. Closing one must
    // leave the other connected and allow a pending write to finish.
    func observe(_ target: BluetoothOutput?, from surface: Surface) {
        guard let target else {
            viewers.remove(surface)
            if surface == .info { finishConnectionCheck() }
            if viewers.isEmpty && !pending { disconnect() }
            return
        }
        viewers.insert(surface)
        if output == target {
            if target.isGenericHeadset {
                refreshHeadset(target)
                return
            }
            if surface == .menu, multipoint.available { refreshSources() }
            if surface == .menu || surface == .window { refreshPlayback() }
            if surface == .sound { refreshTuning() }
            if surface == .info { refreshInfo() }
            if surface == .earbuds { refreshEarbuds() }
            if surface == .codec { refreshCodecPriority() }
            if surface == .intent { refreshLink() }
            if extendedControls && (surface == .intent || surface == .shortcuts) && audioFunctions.contains(0x57) {
                channel?.request([0x52, 4])
            }
            if surface == .profiles { refreshProfileOptions() }
            if surface == .finder, supportsWearCheck { channel?.request([0xf2, 0], on: .peripherals) }
            return
        }
        // IOBluetooth briefly caches closed channels. Coalesce rapid navigation.
        recovery = SonyRecovery()
        scheduleConnection(to: target, after: 0.25)
    }

    func connect(to target: BluetoothOutput) {
        guard !pending, !viewers.isEmpty, output == nil || output == target else { return }
        recovery = SonyRecovery()
        scheduleConnection(to: target, after: 0.25)
    }

    private func scheduleConnection(to target: BluetoothOutput, after delay: TimeInterval, retry: Bool = false) {
        disconnect()
        output = target
        reconnecting = retry
        if target.isGenericHeadset {
            refreshHeadset(target)
            return
        }
        timeout = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] timer in
            guard let self, self.timeout === timer, self.output == target, !self.viewers.isEmpty else { return }
            self.open(target)
        }
    }

    private func open(_ target: BluetoothOutput) {
        guard target.isCurrent else {
            fail("Select the earbuds as your Mac’s sound output and retry.")
            return
        }
        monitorFastPair()
        guard target.hasSonyService else { reconnecting = false; return }
        guard let device = target.connectedDevice else {
            controlLinkFailed("Reconnect the device in Bluetooth Settings, then retry.")
            return
        }
        let channel = SonyChannel()
        channel.onWriteTimeout = { [weak self] in self?.onControlEvent?(.writeTimeout) }
        self.channel = channel
        linkGeneration &+= 1
        channel.onFailure = { [weak self, weak channel] message in
            guard let self, let channel, self.channel === channel else { return }
            self.controlLinkFailed(message)
        }
        channel.onMessage = { [weak self, weak channel] table, packet in
            guard let self, let channel, self.channel === channel else { return }
            self.receive(packet, on: table)
        }
        timeout = Timer.scheduledTimer(withTimeInterval: 9, repeats: false) { [weak self] timer in
            guard let self, self.timeout === timer, !self.reportedReady else { return }
            self.controlLinkFailed("The earbuds didn’t report their audio settings.")
        }
        channel.open(device)
    }

    private func controlLinkFailed(_ message: String) {
        // A settings or playback change may already have reached the device.
        // Never replay it or claim success after losing its readback.
        guard !pending else {
            onControlEvent?(.unconfirmed)
            fail("The control connection closed before the earbuds confirmed the change. Retry to read their current settings.")
            return
        }
        onControlEvent?(.controlLost)
        guard let target = output, !viewers.isEmpty, target.isCurrent,
              let delay = recovery.retryDelay(at: ProcessInfo.processInfo.systemUptime) else {
            fail(message)
            return
        }
        onControlEvent?(.controlRetry)
        scheduleConnection(to: target, after: delay, retry: true)
    }

    private func disconnect() {
        handshake = SonyHandshake()
        capabilities = nil
        headset.cancel()
        signalStrength = nil
        fastPair.stopMonitoring()
        channel?.close()
        channel = nil
        output = nil
        timeout?.invalidate()
        timeout = nil
        reconnecting = false
        reportedReady = false
        finishConnectionCheck()
        change = nil
        afterSelection = nil
        readback = nil
        earbuds = EarbudSettings()
        earbudError = nil
        refreshAfterChange = false
        answeredAlert = false
        audioFunctions = []
        profileFunctions = []
        checkingPlayback = false
        checkingSource = false
        supportsAlerts = false
        supportsWearCheck = false
        bothRemoved = nil
        batteryQueries = []
        batteryExpiry?.invalidate()
        batteryExpiry = nil
        tuningQueries = []
        supportsCodec = false
        supportsConnections = false
        poll?.invalidate()
        poll = nil
        multipoint = SonyMultipoint()
        restoreMultipoint = false
        checkingSwitch = false
        switchContextReady = false
        sourceError = nil
        playback = SonyPlayback()
        stopPlaybackChecks()
        playbackError = nil
        settings = SonySettings()
        error = nil
    }

    private func fail(_ message: String) {
        onControlEvent?(.controlFailed)
        let fallback = output.flatMap { $0.profile.fastPair && $0.isCurrent ? $0 : nil }
        disconnect()
        if let fallback, !viewers.isEmpty {
            output = fallback
            monitorFastPair()
        }
        error = message
    }

    private func configure(_ negotiated: SonyCapabilities) {
        let functions = negotiated.functions
        audioFunctions = functions
        supportsAlerts = functions.contains(0x90)
        supportsCodec = functions.contains(0x12)
        supportsConnections = functions.contains(0x11)
        settings.expectConnections(supportsConnections)
        if negotiated.peripherals { channel?.request([6, 0], on: .peripherals) }
        if viewers.contains(.info) { channel?.request(SonySettings.firmwareQuery) }
        let queries = SonySettings.queries(for: functions)
        batteryQueries = queries.filter { $0.first == 0x22 }
        for query in queries { channel?.request(query) }
        // A telemetry-only device can finish without an ANC or EQ reply.
        if negotiated.telemetryOnly { linkReady() }
        guard negotiated.extended else { return }
        tuningQueries = SoundTuning.queries(functions)
        if !viewers.isDisjoint(with: [.intent, .shortcuts]), functions.contains(0x57) { channel?.request([0x52, 4]) }
        for query in playback.configure(functions) { channel?.request(query) }
        configureEarbuds(functions, on: .audio)
        if !viewers.isDisjoint(with: [.profiles, .earbuds]) { refreshProfileOptions() }
        if viewers.contains(.sound) { refreshTuning() }
    }

    private func linkReady() {
        recovery.receivedSettings(at: ProcessInfo.processInfo.systemUptime)
        guard !reportedReady else { return }
        reportedReady = true
        if reconnecting || viewers != [.background] { onControlEvent?(.controlReady) }
        reconnecting = false
    }

    private func receive(_ packet: [UInt8], on table: SonyTable) {
        guard packet.count >= 2 else { return }
        if capabilities == nil {
            guard table == .audio else { return }
            switch handshake.receive(packet) {
            case .requestIdentity:
                channel?.request([4, 1])
                channel?.request([6, 0])
            case .identified, .ignore: break
            case .unsupported: fail("Unsupported Sony protocol.")
            case .ready(let negotiated):
                capabilities = negotiated
                configure(negotiated)
            }
            return
        }
        guard capabilities?.accepts(packet, on: table) == true else { return }
        switch (table, packet[0]) {
        case (.audio, 0x71):
            guard audioFunctions.contains(0x71), packet.count >= 3, packet[1] == 1,
                  packet.count == 3 + Int(packet[2]) else { return }
            profileFunctions = Set(packet.dropFirst(3))
        case (.audio, 0xa3), (.audio, 0xa5), (.audio, 0xa7), (.audio, 0xa9),
             (.audio, 0xf7) where packet[1] == 1, (.audio, 0xf9) where packet[1] == 1:
            let wasInCall = playback.inCall
            let wasPlaying = playback.state == .playing
            guard playback.update(packet) else { return }
            if packet[0] == 0xa3 {
                checkingPlayback = false
                if checkingSwitch {
                    checkingSwitch = false
                    switchContextReady = true
                    refreshPlaybackSource()
                }
            }
            if playback.inCall {
                switch change {
                case .source(_, resume: true), .resume, .verifyResume: finishChange(); return
                default: break
                }
            }
            if wasInCall && !playback.inCall { channel?.request(SonyPlayback.trackQuery) }
            updatePlaybackChecks()
            if !wasPlaying && playback.state == .playing { refreshCodec() }
            if packet[0] == 0xa5 { playbackError = nil }
        case (.audio, 0xd1) where [0xd1, 0xd4].contains(packet[1]):
            if earbuds.update(packet, on: table) { channel?.request([0xd6, packet[1]]) }
        case (.audio, 0xd1) where packet[1] == 0xd2:
            if multipoint.identifySetting(packet) { channel?.request([0xd6, 0xd2]) }
        case (.audio, 0xd7) where packet[1] == 0xd2, (.audio, 0xd9) where packet[1] == 0xd2:
            let wasOff = multipoint.enabled == false
            guard multipoint.updateSetting(packet) else { return }
            updatePlaybackChecks()
            updateMultipointWatch()
            // The XM6 adds its list and source-switch functions only after enabling multipoint.
            if wasOff && multipoint.enabled == true { channel?.request([6, 0], on: .peripherals) }
        case (.audio, 0x99):
            // Only answer the fixed reconnect prompt the user approved.
            if supportsAlerts, let message = reconnectPrompt, !answeredAlert, packet.count == 4,
               packet[1] == 0, packet[2] == message, [1, 2].contains(packet[3]),
               canReconnect, (message != 0 || canChangePriority), output?.isCurrent == true {
                answeredAlert = true
                channel?.request([0x98, 0, message, 1])
            }
        case (.peripherals, 0x07):
            guard let functions = SonyTable.functions(in: packet) else { return }
            multipoint.configure(functions)
            if let query = multipoint.listQuery {
                if viewers.contains(.info) { channel?.request([0x30,query[1]], on: .peripherals) }
                channel?.request(query, on: .peripherals)
            }
            supportsWearCheck = functions.contains(0xf0)
            configureEarbuds(functions, on: table)
            if viewers.contains(.finder), supportsWearCheck { channel?.request([0xf2, 0], on: .peripherals) }
        case (.peripherals, 0xf3), (.peripherals, 0xf5):
            if packet.count == 3, packet[1] == 0 { bothRemoved = packet[2] == 4 }
        case (.peripherals, 0x31):
            _ = multipoint.updateCapacity(packet)
        case (.peripherals, 0x37), (.peripherals, 0x39):
            let previous = multipoint
            guard multipoint.updateList(packet) else { return }
            if packet[0] == 0x37 { checkingSource = false }
            if previous.sources != nil, previous.activeID != multipoint.activeID {
                playback.sourceChanged()
                settings.sourceChanged()
                refreshCodec()
                playbackError = nil
                refreshPlayback()
            }
            updatePlaybackChecks()
            onSourceList?(previous, packet[0] == 0x37)
            if case .resume(let target) = change, multipoint.activeID != target { finishChange(); return }
        case (.peripherals, 0x3d):
            if let target = switchingTo, let event = SonyMultipoint.switchFailure(packet, target: target) {
                sourceFailure(event)
                finishChange()
                if let query = multipoint.listQuery { channel?.request(query, on: .peripherals) }
            }
        default:
            var updated = earbuds
            if updated.update(packet, on: table) {
                if table == .audio, packet[1] == 13, [0xf7, 0xf9].contains(packet[0]), let output {
                    let key = "quickAccess." + DeviceHistory.identifier(output.uid)
                    let known = UserDefaults.standard.data(forKey: key)
                    if let known { updated.rememberQuickAccess(Array(known)) }
                    let services = Data(updated.quickAccess.observed.sorted())
                    if services != known { UserDefaults.standard.set(services, forKey: key) }
                }
                earbuds = updated
            } else {
                let left = settings.leftConnected
                let right = settings.rightConnected
                guard table == .audio, settings.update(packet) else { return }
                if left != nil && (left != settings.leftConnected || right != settings.rightConnected) {
                    // Ask the remaining bud immediately when its peer leaves or rejoins.
                    if !pending { for query in batteryQueries { channel?.request(query) } }
                }
                if packet.starts(with: [0x13, 1]) { finishConnectionCheck() }
                if [0x23, 0x25].contains(packet[0]) || left != settings.leftConnected || right != settings.rightConnected {
                    scheduleBatteryExpiry()
                    if [0x23, 0x25].contains(packet[0]), settings.batteries.menuLevel != nil,
                       [0, 1, 8, 9].contains(packet[1]) { onBatteryReading?() }
                }
                if settings.mode != nil || settings.preset != nil { linkReady() }
            }
        }

        // A transport ACK only means received. Confirm the specific operation
        // against a fresh reply on the correct table, never a notification.
        guard let readback, table == readback.table, packet[0] == readback.command,
              packet[1] == readback.type, let change else { return }
        switch change {
        case .earbud(let write):
            if !write.confirms(packet, on: table) {
                earbudError = "The earbuds reported a different setting. Try again."
            }
            if write.changesPriority { refreshCodec() }
        case .mode(let mode):
            if settings.mode != mode { error = "The earbuds didn’t apply this setting." }
        case .preset(let preset):
            if settings.preset != preset { error = "The earbuds didn’t apply this setting." }
        case .tuning(let edit):
            if !edit.matches(settings) { error = "The earbuds didn’t confirm this sound setting. Try again." }
            if case .dsee = edit, tuningQueries.contains(SoundTuning.effectQuery) {
                channel?.request(SoundTuning.effectQuery)
            }
        case .multipoint(let value):
            if multipoint.enabled != value { sourceFailure(.multipointFailed) }
        case .media(let action):
            if (action == .play && playback.state != .playing) || (action == .pause && playback.state == .playing) {
                playbackError = "The player didn’t respond. Open a media app on the active device."
            }
        case .autoPause(let value):
            if playback.autoPause != value { playbackError = "The earbuds didn’t change automatic pause." }
        case .connection(let operation, let id):
            // Connections may take a few seconds. Keep querying until the
            // requested link changes or the operation times out.
            guard multipoint.confirmed(operation, id: id) else { return }
        case .resume(let target):
            switch PlaybackResume.decision(target: target, active: multipoint.activeID, playback: playback) {
            case .wait: return
            case .cancel, .finished: break
            case .play:
                guard let query = multipoint.listQuery else { break }
                poll?.invalidate()
                self.change = .verifyResume(target)
                self.readback = (.peripherals, 0x37, query[1])
                channel?.request(query, on: .peripherals)
                return
            }
        case .verifyResume(let target):
            guard PlaybackResume.decision(target: target, active: multipoint.activeID, playback: playback) == .play,
                  let command = playback.command(.play), output?.isCurrent == true else { break }
            finishChange(release: false)
            send(.media(.play), command, query: SonyPlayback.statusQuery)
            return
        case .source(let id, let resume):
            if multipoint.activeID != id {
                sourceFailure(.sourceRejected)
            } else if resume && !playback.inCall {
                self.change = .resume(id)
                self.readback = (.audio, 0xa3, 1)
                repeatQuery(SonyPlayback.statusQuery, on: .audio)
                channel?.request(SonyPlayback.statusQuery)
                return
            } else {
                onControlEvent?(.switchReady)
                let confirmed = afterSelection
                finishChange()
                confirmed?()
                return
            }
        }
        finishChange()
    }

    private func repeatQuery(_ query: [UInt8], on table: SonyTable) {
        poll?.invalidate()
        poll = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: true) { [weak self] _ in
            self?.channel?.request(query, on: table)
        }
    }

    private func finishChange(release: Bool = true) {
        timeout?.invalidate()
        poll?.invalidate()
        poll = nil
        change = nil
        afterSelection = nil
        readback = nil
        answeredAlert = false
        if refreshAfterChange {
            refreshAfterChange = false
            if viewers.contains(.earbuds) { refreshEarbuds() }
        }
        if release && viewers.isEmpty { disconnect() }
    }

    func setMode(_ mode: ANCMode) {
        guard let command = settings.command(for: mode) else { return }
        send(.mode(mode), command, query: [0x66, 0x19])
    }

    func setPreset(_ id: UInt8) {
        guard let command = settings.command(forPreset: id) else { return }
        send(.preset(id), command, query: [0x56, 0x04])
    }

    func applySound(_ edit: SoundChange, to target: BluetoothOutput) {
        guard !pending, output == target, !playback.inCall, !edit.matches(settings),
              let command = edit.command(in: settings) else { return }
        send(.tuning(edit), command, query: edit.query)
    }

    private var reconnectPrompt: UInt8? {
        switch change {
        case .multipoint: return 7
        case .earbud(let write) where write.changesPriority: return 0
        default: return nil
        }
    }

    private func configureEarbuds(_ functions: Set<UInt8>, on table: SonyTable) {
        earbuds.configure(functions, on: table)
        if viewers.contains(.earbuds) {
            for query in earbuds.queries(on: table) { channel?.request(query, on: table) }
        } else if table == .audio && viewers.contains(.codec) {
            refreshCodecPriority()
        } else if table == .peripherals && viewers.contains(.info) {
            refreshChargeLimit()
        }
    }

    private func refreshChargeLimit() {
        for query in earbuds.queries(on: .peripherals) where query[1] == 1 && [0x20, 0x22, 0x26].contains(query[0]) {
            channel?.request(query, on: .peripherals)
        }
    }

    private func refreshCodecPriority() {
        guard audioFunctions.contains(0xe7), !pending else { return }
        channel?.request([0xe0, 5])
        channel?.request([0xe6, 5])
        refreshPlayback()
        refreshSources()
    }

    func refreshEarbuds() {
        guard !pending else { refreshAfterChange = true; return }
        earbudError = nil
        earbuds.startRefresh()
        sourceError = nil
        if multipoint.enabled != nil { channel?.request([0xd6, 0xd2]) }
        for table in [SonyTable.audio, .peripherals] {
            for query in earbuds.queries(on: table) { channel?.request(query, on: table) }
        }
        if playback.supported { channel?.request(SonyPlayback.statusQuery) }
        if playback.autoPause != nil { channel?.request(SonyPlayback.autoPauseQuery) }
        refreshProfileOptions()
    }

    private func refreshProfileOptions() {
        guard audioFunctions.contains(0x71) else { return }
        channel?.request([0x70, 1])
        if audioFunctions.contains(0x57) { channel?.request([0x52, 4]) }
        if audioFunctions.contains(0xfc) {
            channel?.request([0xf2, 12])
            channel?.request([0xf6, 12])
        }
        if !viewers.contains(.earbuds), audioFunctions.contains(0x2b) {
            channel?.request([0x20, 11])
            channel?.request([0x26, 11])
        }
    }

    // A source notification can lag a playback notification. Get current
    // status from both tables before applying an automatic sound profile.
    func checkProfileContext() {
        guard extendedControls, playback.supported else { return }
        let list = multipoint.listQuery
        checkingSource = list != nil
        checkingPlayback = true
        if let list { channel?.request(list, on: .peripherals) }
        channel?.request(SonyPlayback.statusQuery)
    }

    var canChangePriority: Bool {
        earbuds.priorityEnabled && canReconnect
    }

    var canReconnect: Bool {
        !playback.inCall && (playback.state == .paused || playback.state == .stopped)
    }

    func applyEarbud(_ edit: EarbudChange, to target: BluetoothOutput) {
        guard !pending, output == target, !playback.inCall, let write = earbuds.write(edit),
              !write.changesPriority || canChangePriority else { return }
        earbudError = nil
        send(.earbud(write), write.command, query: write.query, on: write.table)
    }

    private func refreshCodec() {
        if supportsCodec { channel?.request(SoundTuning.codecQuery) }
        if viewers.contains(.sound), tuningQueries.contains(SoundTuning.effectQuery) {
            channel?.request(SoundTuning.effectQuery)
        }
    }

    private func refreshTuning() {
        for query in tuningQueries { channel?.request(query) }
        if supportsCodec { channel?.request(SoundTuning.codecQuery) }
    }

    private func sourceFailure(_ event: ConnectionEvent) {
        sourceError = event.help?.0 ?? event.rawValue
        onControlEvent?(event)
    }

    private func permitsSourceChange(protectOutput: Bool = false) -> Bool {
        if let event = RouteActivity.blocker(Playback.routeActivity(), inCall: playback.inCall, protectOutput: protectOutput) {
            sourceFailure(event)
            return false
        }
        return true
    }

    private func updateMultipointWatch() {
        guard let enabled = multipoint.enabled, let output else { return }
        let state = watch.observe(enabled, pair: DeviceHistory.identifier(output.uid),
                                  automatic: UserDefaults.standard.bool(forKey: "automaticSwitching"))
        if restoreMultipoint != state.restore { restoreMultipoint = state.restore }
        if let event = state.event { onControlEvent?(event) }
    }

    func checkMultipoint() {
        guard !pending, !reconnecting, multipoint.enabled != nil else { return }
        channel?.request([0xd6, 0xd2])
        if multipoint.enabled == false && playback.supported { channel?.request(SonyPlayback.statusQuery) }
    }

    func setMultipoint(_ enabled: Bool, on target: BluetoothOutput) {
        guard !pending, output == target, canReconnect, permitsSourceChange(protectOutput: true),
              let command = multipoint.settingCommand(enabled) else { return }
        send(.multipoint(enabled), command, query: [0xd6, 0xd2])
        if pending { watch.requested(enabled, pair: DeviceHistory.identifier(target.uid)) }
    }

    private func finishConnectionCheck() {
        connectionTimeout?.invalidate()
        connectionTimeout = nil
        if checkingConnection { checkingConnection = false }
    }

    func refreshLink() {
        guard !pending, !reconnecting else { return }
        checkConnection()
        refreshPlayback()
        refreshSources()
        refreshBatteries()
        refreshCodec()
    }

    func checkConnection(afterSwitchTimeout: Bool = false) {
        let observers: Set<Surface> = afterSwitchTimeout ? [.background, .info, .recovery] : [.info, .recovery]
        guard !pending, !checkingConnection, !reconnecting, !viewers.isDisjoint(with: observers),
              supportsConnections, let channel else { return }
        checkingConnection = true
        connectionTimeout = Timer.scheduledTimer(withTimeInterval: 3.5, repeats: false) { [weak self] timer in
            guard let self, self.connectionTimeout === timer else { return }
            self.finishConnectionCheck()
            guard !self.pending, !self.viewers.isDisjoint(with: observers) else { return }
            self.controlLinkFailed("The earbuds didn’t report their connection status.")
        }
        channel.request(SonySettings.connectionQuery)
    }

    func refreshInfo() {
        guard !pending, !checkingConnection, !reconnecting else { return }
        if let output, output.isGenericHeadset { refreshHeadset(output); return }
        refreshChargeLimit()
        checkConnection()
        if capabilities != nil { channel?.request(SonySettings.firmwareQuery) }
        refreshCodec()
        if let type = multipoint.listType { channel?.request([0x30, type], on: .peripherals) }
        refreshBatteries()
        refreshSources()
    }

    func setConnection(_ operation: SonyMultipoint.Connection, id: String, on target: BluetoothOutput) {
        guard output == target, !pending, permitsSourceChange(), let query = multipoint.listQuery,
              let command = multipoint.connectionCommand(operation, id: id, local: SonySource.localAddress) else { return }
        send(.connection(operation, id), command, query: query, on: .peripherals)
    }

    func selectSource(_ id: String, resume: Bool = false, confirmed: (() -> Void)? = nil) {
        guard !pending, !resume || playback.supported, permitsSourceChange() else { return }
        guard let command = multipoint.switchCommand(to: id), let query = multipoint.listQuery else {
            if id != multipoint.activeID { sourceFailure(.sourceMissing) }
            return
        }
        afterSelection = confirmed
        send(.source(id, resume: resume), command, query: query, on: .peripherals)
        if !pending { afterSelection = nil; sourceFailure(.sourceMissing) }
    }

    func controlPlayback(_ action: MediaAction) {
        guard !pending, let command = playback.command(action) else { return }
        send(.media(action), command, query: SonyPlayback.statusQuery)
    }

    func setAutoPause(_ enabled: Bool) {
        guard !pending, let command = playback.autoPauseCommand(enabled) else { return }
        send(.autoPause(enabled), command, query: SonyPlayback.autoPauseQuery)
    }

    private func refreshPlayback() {
        guard playback.supported else { return }
        channel?.request(SonyPlayback.statusQuery)
        channel?.request(SonyPlayback.trackQuery)
    }

    private var checkLocalPlayback: Bool {
        playback.state == .playing && !playback.inCall &&
            (multipoint.enabled == false || multipoint.activeSource?.isLocal == true)
    }

    private func stopPlaybackChecks() {
        activityTimer?.invalidate()
        activityTimer = nil
        activity = MacPlaybackActivity()
        if macAudioIdle { macAudioIdle = false }
    }

    private func updatePlaybackChecks() {
        guard checkLocalPlayback, let output else { stopPlaybackChecks(); return }
        guard activityTimer == nil else { return }
        activityTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] timer in
            guard let self, self.output == output, self.checkLocalPlayback else {
                timer.invalidate()
                self?.stopPlaybackChecks()
                return
            }
            let idle = self.activity.sample(outputIdle: Playback.clients(on: output)?.isEmpty)
            if self.macAudioIdle != idle { self.macAudioIdle = idle }
        }
        activityTimer?.tolerance = 0.3
    }

    func refreshBatteries() {
        guard !pending else { return }
        if let target = output, target.isGenericHeadset {
            refreshHeadset(target)
            return
        }
        monitorFastPair()
        if supportsConnections && !checkingConnection { channel?.request(SonySettings.connectionQuery) }
        for query in batteryQueries { channel?.request(query) }
    }

    private func refreshHeadset(_ target: BluetoothOutput) {
        headset.refresh(target) { [weak self] reading in
            guard let self, self.output == target else { return }
            self.signalStrength = reading?.signal
            self.settings.receiveHeadphones(reading?.battery)
            self.scheduleBatteryExpiry()
            if reading?.battery != nil { self.onBatteryReading?() }
        }
    }

    private func monitorFastPair() {
        guard let target = output, target.profile.fastPair else { return }
        fastPair.monitor(target) { [weak self] batteries in
            guard let self, self.output == target else { return }
            self.settings.receiveFastPair(batteries)
            self.scheduleBatteryExpiry()
            if batteries.left.level != nil || batteries.right.level != nil { self.onBatteryReading?() }
        }
    }

    private func scheduleBatteryExpiry() {
        batteryExpiry?.invalidate()
        guard let oldest = settings.batteryReports.values.map(\.date).min() else { return }
        batteryExpiry = Timer.scheduledTimer(withTimeInterval: max(0.1, oldest.timeIntervalSinceNow + 300),
                                             repeats: false) { [weak self] timer in
            guard let self, self.batteryExpiry === timer else { return }
            self.settings.expireBatteries(at: Date())
            self.scheduleBatteryExpiry()
        }
    }

    // An automatic switch needs a fresh playback reply before its list read.
    func checkAutomaticSwitch() {
        switchContextReady = false
        guard !pending, playback.supported, let channel else { return }
        checkingSwitch = true
        channel.request(SonyPlayback.statusQuery)
    }

    func refreshPlaybackSource() {
        guard !pending, let query = multipoint.listQuery else { return }
        channel?.request(query, on: .peripherals)
    }

    func refreshSources() {
        guard !pending else { return }
        sourceError = nil
        checkMultipoint()
        if multipoint.listQuery != nil {
            refreshPlaybackSource()
        } else if multipoint.enabled == true {
            channel?.request([6, 0], on: .peripherals)
        }
    }

    private func send(_ action: Change, _ command: [UInt8], query: [UInt8], on table: SonyTable = .audio) {
        guard !pending, let channel, let output, output.isCurrent,
              capabilities?.permitsWrite(command, on: table) == true else { return }
        change = action
        sourceError = nil
        playbackError = nil
        error = nil
        timeout?.invalidate()
        timeout = Timer.scheduledTimer(withTimeInterval: 5, repeats: false) { [weak self] _ in
            guard let self else { return }
            switch self.change {
            case .earbud:
                self.earbudError = "Couldn’t confirm the change. Refresh to check the current settings."
                self.finishChange()
            case .resume, .verifyResume:
                self.playbackError = "Switched devices. Start playback on the selected device."
                self.finishChange()
            case .media, .autoPause:
                self.playbackError = "Couldn’t confirm playback settings. Try again."
                self.finishChange()
            case .source:
                self.sourceFailure(.sourceTimeout)
                self.finishChange()
            case .multipoint:
                self.sourceFailure(.multipointFailed)
                self.finishChange()
            case .connection:
                self.sourceFailure(.sourceMissing)
                self.finishChange()
            default:
                self.fail("Couldn’t confirm the change. Retry to read the current settings.")
            }
        }
        if reconnectPrompt != nil && supportsAlerts { channel.request([0x94, 0, 0]) }
        channel.request(command, on: table)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self, weak channel] in
            guard let self, let channel, channel === self.channel, self.change == action else { return }
            self.readback = (table, query[0] + 1, query[1])
            if case .connection = action { self.repeatQuery(query, on: table) }
            channel.request(query, on: table)
            if case .media = action { channel.request(SonyPlayback.trackQuery) }
        }
    }
}
