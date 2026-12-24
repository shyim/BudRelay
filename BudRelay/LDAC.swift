import AppKit
import Combine
import CoreAudio
import CoreBluetooth
import Foundation
import IOBluetooth

enum LDACDriver {
    static var installer: URL? {
        Bundle.main.url(forResource: "BTPipeOutput", withExtension: "pkg", subdirectory: "LDAC")
    }

    // The virtual device is only published while a worker holds a reader
    // lease. Check the plug-in itself before interrupting native Bluetooth.
    static var loaded: Bool {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslateBundleIDToPlugIn,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var identifier = Unmanaged.passRetained("dev.btpipe.output.driver" as CFString)
        defer { identifier.release() }
        var plugin = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout.size(ofValue: plugin))
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address,
            UInt32(MemoryLayout.size(ofValue: identifier)), &identifier, &size, &plugin)
        return status == noErr && plugin != kAudioObjectUnknown
    }
}

enum LDACRoute {
    case selected, speakers, missing, other

    static func current() -> Self {
        guard let id = BluetoothOutput.defaultID else { return .missing }
        if BluetoothOutput.current(ldac: true) != nil { return .selected }
        guard BluetoothOutput.isBuiltIn(id) else { return .other }
        return BluetoothOutput.deviceID(for: BluetoothOutput.ldacUID) == nil ? .missing : .speakers
    }
}

// btpipe's pinned --tui-events protocol reports the encoder target separately
// from sent packets. Only a Progress event means audio has actually been sent.
struct LDACStatus: Equatable {
    enum Phase: Equatable {
        case idle, connecting, waiting, streaming, stopping, restoring, stopped
        case failed(String)
    }

    var phase: Phase = .idle
    var active: Bool {
        switch phase {
        case .idle, .stopped, .failed: false
        default: true
        }
    }
    private(set) var targetKbps: Int?
    private(set) var sample: LinkSample?
    private(set) var consecutiveStalls = 0
    struct LinkSample: Equatable {
        let second: UInt64?
        let measured: Int
        let peakMS: Double
        let at: Date

        init?(_ object: [String: Any], now: Date) {
            guard let rate = object["payload_kbps"] as? Double, (1...1500).contains(rate),
                  let peak = object["media_submit_peak"] as? [String: Any],
                  let seconds = peak["secs"] as? Int, (0...3600).contains(seconds),
                  let nanos = peak["nanos"] as? Int, (0..<1_000_000_000).contains(nanos) else { return nil }
            second = object["second"] as? UInt64
            measured = Int(rate.rounded())
            peakMS = Double(seconds) * 1000 + Double(nanos) / 1_000_000
            at = now
        }

        var stalled: Bool { peakMS >= 100 }
        var quality: String { stalled ? "Stalling" : peakMS < 20 ? "Steady" : "Delayed" }
    }

    // btpipe emits one peak per stream second. Count consecutive windows,
    // never Progress events, duplicated windows or UI refreshes.
    private mutating func updateSample(_ next: LinkSample?) {
        defer { sample = next }
        guard let next, next.stalled, let second = next.second else {
            consecutiveStalls = 0
            return
        }
        if let previous = liveSample(at: next.at)?.second, previous < second, second - previous == 1 {
            consecutiveStalls = min(3, consecutiveStalls + 1)
        } else {
            consecutiveStalls = 1
        }
    }

    func persistentStall(at now: Date) -> Bool {
        consecutiveStalls >= 3 && liveSample(at: now) != nil
    }

    func liveSample(at now: Date) -> LinkSample? {
        guard phase == .streaming, let sample, (0...4).contains(now.timeIntervalSince(sample.at)) else { return nil }
        return sample
    }
    enum Volume: Equatable { case hardware, software }
    private(set) var volume: Volume?
    private(set) var failure: String?

    mutating func receive(_ line: String, now: Date = Date()) {
        guard phase != .stopping, failure == nil,
              let message = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { return }
        if let error = message["Error"] as? String {
            // Don't display raw diagnostics containing a Bluetooth address.
            if error.contains("did not advertise") {
                failure = "LDAC is unavailable. Set the Bluetooth priority to Sound Quality in Earbud Settings (⌘6), then reconnect."
            } else if error.contains("in use") {
                failure = "The earbuds are busy. Pause playback on both devices and try again."
            } else if error.contains("btpipe Output") {
                failure = "The virtual output is unavailable. Install the driver and restart your Mac."
            } else {
                failure = "Couldn’t start or keep the LDAC connection. Check Bluetooth access and reconnect the earbuds."
            }
        } else if message["Playback"] as? String == "Suspended" {
            phase = .waiting
            updateSample(nil)
        } else if let event = message["Playback"] as? [String: Any] {
            if let trend = event["TrendSample"] as? [String: Any], phase == .streaming {
                updateSample(LinkSample(trend, now: now))
            } else if event["Reconnecting"] != nil {
                phase = .connecting
                updateSample(nil)
                targetKbps = nil
            } else if let settings = (event["Configured"] ?? event["BitrateChanged"]) as? [String: Any],
               let rate = settings["target_kbps"] as? Int, (1...990).contains(rate) {
                targetKbps = rate
            } else if event["VolumeChanged"] as? String == "Software" {
                volume = .software
            } else if let change = event["VolumeChanged"] as? [String: Any],
                      let hardware = change["Hardware"] as? [String: Int],
                      let level = hardware["level"], (0...127).contains(level) {
                volume = .hardware
            } else if (event["CaptureReady"] as? [String: Any])?["input"] as? String == "Hal"
                        || event["WaitingForAudio"] as? String == "Hal" {
                phase = .waiting
                updateSample(nil)
            } else if event["Progress"] != nil, targetKbps != nil {
                phase = .streaming
            }
        }
    }

    mutating func finish() {
        phase = phase == .stopping ? .stopped : .failed(failure ?? "The LDAC connection ended unexpectedly.")
        targetKbps = nil
        updateSample(nil)
        volume = nil
    }
}

// The address stays in memory. Recover a saved pair by comparing the existing
// DeviceHistory key against the Core Audio UIDs of still-paired devices.
struct NativeAudioReturn {
    let target: BluetoothOutput
    let address: String

    init?(target: BluetoothOutput, address: String) {
        let normalized = address.replacingOccurrences(of: "-", with: ":").lowercased()
        guard target.bluetoothAddress == normalized
        else { return nil }
        self.target = target
        self.address = normalized
    }

    static func remembered(key: String?, addresses: [String], names: [String: String] = [:]) -> Self? {
        guard let key else { return nil }
        for address in addresses {
            let normalized = address.replacingOccurrences(of: "-", with: ":").uppercased()
            guard BluetoothAddress.parse(Array(normalized.utf8)[...]) != nil else { continue }
            let dashed = normalized.replacingOccurrences(of: ":", with: "-")
            for prefix in [dashed, dashed.lowercased(), normalized, normalized.lowercased()] {
                let uid = prefix + ":output"
                if DeviceHistory.identifier(uid) == key {
                    return Self(target: BluetoothOutput(id: 0, uid: uid, name: names[address] ?? "Bluetooth Audio"), address: address)
                }
            }
        }
        return nil
    }

    static func paired(key: String?) -> Self? {
        guard key != nil else { return nil }
        let devices = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? []
        var names = [String: String]()
        for device in devices {
            if let address = device.addressString { names[address] = device.name ?? "Bluetooth Audio" }
        }
        return remembered(key: key, addresses: Array(names.keys), names: names)
    }

    enum Action { case wait, restored, respectSelection, reconnect, select }

    func action(current: AudioDeviceID?, fallback: AudioDeviceID?, published: BluetoothOutput?) -> Action {
        guard let current else { return .wait }
        let matches = published?.uid == target.uid && published?.bluetoothAddress == address
        if matches && current == published?.id { return .restored }
        if let fallback, current != fallback { return .respectSelection }
        return matches ? .select : .reconnect
    }

    enum Progress: String {
        case connecting = "Connecting Bluetooth…"
        case retrying = "Retrying Bluetooth…"
        case waiting = "Waiting for Mac audio…"
        case selecting = "Selecting earbuds…"
    }

    enum Result: Equatable {
        case restored, changed, canceled, unpaired, unavailable, missingAudio, selectionFailed, launchFailed

        var message: String? {
            switch self {
            case .unpaired: "Pair the earbuds in Bluetooth Settings first."
            case .unavailable: "Couldn’t reach the earbuds. Open the case and try again."
            case .missingAudio: "Bluetooth connected, but Mac audio didn’t appear. Try Bluetooth Settings."
            case .selectionFailed: "Select the earbuds in Sound Settings."
            case .launchFailed: "Couldn’t start the Bluetooth helper. Try Bluetooth Settings."
            default: nil
            }
        }
    }

    // The LDAC helper already retries a fast disconnect internally. Only
    // relaunch after it exits, with time for a late publication to arrive.
    struct Retry {
        enum Step { case wait, request, retry, failed }
        private var attempts = 0
        private var finishedAt: Int?

        mutating func step(tick: Int, pending: Bool, linked: Bool) -> Step {
            guard tick >= 4, !pending else { return .wait }
            if attempts == 0 {
                attempts = 1
                return .request
            }
            if finishedAt == nil { finishedAt = tick }
            guard !linked, let finishedAt, tick - finishedAt >= 12 else { return .wait }
            guard attempts < 2, tick <= 90 else { return .failed }
            attempts += 1
            self.finishedAt = nil
            return .retry
        }
    }

    @MainActor
    func restore() async -> Bool {
        let result = await restore(replacing: nil, allowed: { true })
        return result == .restored || result == .changed
    }

    @MainActor
    func restore(replacing expected: AudioDeviceID?, progress: (Progress) -> Void = { _ in },
                 allowed: () -> Bool) async -> Result {
        var fallback = expected
        var retry = Retry()
        var helper: Process?
        var opening: Task<Void, Never>?
        var linked = false
        var selecting = false
        defer {
            if let helper, helper.isRunning { helper.terminate() }
            opening?.cancel()
        }
        for tick in 0..<120 {
            guard !Task.isCancelled, allowed() else { return .canceled }
            let current = BluetoothOutput.defaultID
            let published = target.republished()
            if fallback == nil, BluetoothOutput.current(ldac: true) == nil, let current {
                // A user can choose another device while the worker exits.
                if current != published?.id && !BluetoothOutput.isBuiltIn(current) { return .changed }
                fallback = current
            }
            switch action(current: current, fallback: fallback, published: published) {
            case .restored: return .restored
            case .respectSelection: return .changed
            case .select:
                selecting = true
                progress(.selecting)
                if let fallback, let published, tick.isMultiple(of: 5) {
                    _ = published.select(replacing: fallback)
                }
            case .reconnect:
                guard let fallback, tick >= 4 else { break }
                selecting = false
                if tick.isMultiple(of: 4) {
                    guard let device = target.pairedDevice else { return .unpaired }
                    linked = device.isConnected()
                    if linked { progress(.waiting) }
                }
                let pending = helper?.isRunning == true || opening != nil
                let step = retry.step(tick: tick, pending: pending, linked: linked)
                switch step {
                case .wait: break
                case .failed: return .unavailable
                case .request, .retry:
                    guard target.pairedDevice != nil else { return .unpaired }
                    if step == .retry { progress(.retrying) }
                    if let url = Bundle.main.url(forAuxiliaryExecutable: "btpipe") {
                        let process = Process()
                        process.executableURL = url
                        process.arguments = ["connect-native", "--", address]
                        process.standardError = FileHandle.nullDevice
                        do { try process.run() } catch { return .launchFailed }
                        helper = process
                    } else if !linked {
                        // openConnection can block. The task only reports
                        // completion and never changes the selected output.
                        let request = Task.detached(priority: .userInitiated) {
                            guard let device = target.pairedDevice, !device.isConnected(),
                                  BluetoothOutput.defaultID == fallback, !Task.isCancelled else { return }
                            _ = device.openConnection()
                        }
                        opening = Task {
                            await withTaskCancellationHandler {
                                await request.value
                            } onCancel: { request.cancel() }
                            opening = nil
                        }
                    }
                }
            case .wait: break
            }
            do { try await Task.sleep(for: .milliseconds(100)) } catch { return .canceled }
        }
        if BluetoothOutput.current()?.uid == target.uid { return .restored }
        if selecting { return .selectionFailed }
        return linked ? .missingAudio : .unavailable
    }
}

@MainActor
final class LDACSession: ObservableObject {
    @Published private(set) var status = LDACStatus()
    @Published private(set) var driverReady = LDACDriver.loaded
    @Published private(set) var preference = CodecPreference()
    @Published private(set) var pairKey: String?
    private var bindings = Set<AnyCancellable>()
    @Published private(set) var rules = CodecRules()
    @Published private(set) var awaitingCallEnd = false
    private var interruptedUID: String?
    private var callReturn: Task<Void, Never>?
    private var appChange: Task<Void, Never>?
    private var automaticStart: Task<Void, Never>?
    private var blocked: () -> Bool = { false }
    private var callMonitor: AnyCancellable?
    private var activity = CallActivity()
    private var lastRelease = Date.distantPast
    private var wasActive = false
    private var deadline: Task<Void, Never>?
    private var routeCheck: Task<Void, Never>?
    private var recoveryReason: String?
    private let connectionTimeout: Duration
    private let route: () -> LDACRoute
    private let microphoneIdle: () -> Bool
    private let defaults: UserDefaults
    private var process: Process?
    private var control: FileHandle?
    private var monitoring: AnyCancellable?
    private var destination: NativeAudioReturn?
    var targetName: String? { destination?.target.displayName }
    private var restoration: Task<Void, Never>?
    private let restore: (NativeAudioReturn) async -> Bool
    var running: Bool { process != nil || restoration != nil }

    init(defaults: UserDefaults = .standard, connectionTimeout: Duration = .seconds(25),
         route: @escaping () -> LDACRoute = LDACRoute.current,
         microphoneIdle: @escaping () -> Bool = { Playback.routeActivity()?.input == false },
         restore: @escaping (NativeAudioReturn) async -> Bool = { await $0.restore() }) {
        self.defaults = defaults
        self.connectionTimeout = connectionTimeout
        self.route = route
        self.microphoneIdle = microphoneIdle
        self.restore = restore
    }

    func selectPair(_ key: String?) {
        guard key != pairKey else { return }
        cancelAutomation()
        pairKey = key
        rules = key.flatMap { defaults.data(forKey: "codecRules." + $0) }
            .flatMap { try? JSONDecoder().decode(CodecRules.self, from: $0) } ?? CodecRules()
        preference = key.flatMap { defaults.data(forKey: "codec." + $0) }
            .flatMap { try? JSONDecoder().decode(CodecPreference.self, from: $0) } ?? CodecPreference()
    }

    func setPreference(_ change: WritableKeyPath<CodecPreference, Bool>, _ value: Bool) {
        guard let pairKey else { return }
        cancelAutomation()
        preference[keyPath: change] = value
        if !preference.preferLDAC { preference.automatic = false }
        defaults.set(try? JSONEncoder().encode(preference), forKey: "codec." + pairKey)
        updateCallMonitor()
    }

    func setRule(_ app: String, to choice: CodecRules.Choice?) {
        guard !app.isEmpty else { return }
        changeRules { $0.apps[app] = choice }
    }

    func setCallReturn(_ enabled: Bool) {
        changeRules { $0.resumeAfterCall = enabled }
    }

    private func changeRules(_ change: (inout CodecRules) -> Void) {
        guard let pairKey else { return }
        cancelAutomation()
        change(&rules)
        defaults.set(try? JSONEncoder().encode(rules), forKey: "codecRules." + pairKey)
    }

    func cancelAutomation() {
        automaticStart?.cancel()
        appChange?.cancel()
        interruptedUID = nil
        callReturn?.cancel()
        callReturn = nil
        if awaitingCallEnd { awaitingCallEnd = false }
    }

    func bind(audio: DeviceManager, history: DeviceHistory, sony: SonyControls, scanner: FastPairManager,
              blocked: @escaping () -> Bool = { false }) {
        self.blocked = blocked
        let center = NSWorkspace.shared.notificationCenter
        center.publisher(for: NSWorkspace.willSleepNotification).sink { [weak self] _ in
            self?.cancelAutomation()
        }.store(in: &bindings)
        center.publisher(for: NSWorkspace.didActivateApplicationNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak audio, weak sony, weak scanner] _ in
                guard let self, !self.rules.apps.isEmpty, let audio, let sony, let scanner else { return }
                self.appChange?.cancel()
                guard let id = NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
                      let choice = self.rules.apps[id], self.interruptedUID == nil else { return }
                self.appChange = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(1)) } catch { return }
                    guard let self, !self.blocked(), scanner.bluetoothState == .poweredOn,
                          self.frontRule == choice, self.interruptedUID == nil, let output = audio.output,
                          output.isCurrent else { return }
                    switch choice {
                    case .native:
                        guard self.status.phase == .waiting, output.isLDAC,
                              Playback.clients(on: output)?.isEmpty == true,
                              Playback.routeActivity()?.input == false else { return }
                        self.stop(restoreNative: true)
                    case .ldac:
                        guard output.hasSonyService, !self.running else { return }
                        self.scheduleStart(on: output, audio: audio, sony: sony, trigger: .app(id))
                    }
                }
            }.store(in: &bindings)
        history.$key.removeDuplicates().sink { [weak self] in self?.selectPair($0) }.store(in: &bindings)
        $status.map(\.active).removeDuplicates().sink { [weak self] active in
            guard let self else { return }
            if !active && self.wasActive { self.lastRelease = Date() }
            self.wasActive = active
            self.updateCallMonitor()
        }.store(in: &bindings)
        audio.$output.combineLatest(scanner.$bluetoothState, audio.$ldacActive)
            .map { output, radio, active in
                !active && radio == .poweredOn && output?.hasSonyService == true ? output : nil
            }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak sony, weak audio] output in
                guard let self, let sony, let audio else { return }
                self.automaticStart?.cancel()
                sony.observe(nil, from: .codec)
                guard let output, output == audio.output, !audio.ldacActive else {
                    if self.awaitingCallEnd { self.cancelAutomation() }
                    return
                }
                self.selectPair(DeviceHistory.identifier(output.uid))
                if self.interruptedUID == output.uid {
                    self.waitForCallEnd(on: output, audio: audio, sony: sony)
                } else {
                    self.scheduleStart(on: output, audio: audio, sony: sony, trigger: .connection)
                }
            }.store(in: &bindings)
    }

    private var frontRule: CodecRules.Choice? {
        guard !rules.apps.isEmpty, let id = NSWorkspace.shared.frontmostApplication?.bundleIdentifier else { return nil }
        return rules.apps[id]
    }

    private func startAllowed(_ trigger: CodecRules.Trigger) -> Bool {
        guard !running, !blocked() else { return false }
        // A failed session must not loop when the native output reappears.
        if case .failed = status.phase { return false }
        let front = rules.apps.isEmpty ? nil : NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        return rules.shouldStart(trigger, preference: preference, front: front,
                                 sinceRelease: Date().timeIntervalSince(lastRelease))
    }

    // One attempt per trigger, only while the original source is still idle.
    private func scheduleStart(on output: BluetoothOutput, audio: DeviceManager, sony: SonyControls,
                               trigger: CodecRules.Trigger) {
        guard startAllowed(trigger), DeviceHistory.identifier(output.uid) == pairKey else { return }
        automaticStart?.cancel()
        automaticStart = Task { [weak self, weak sony, weak audio] in
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            guard let self, let audio, let sony, audio.output == output, self.startAllowed(trigger) else { return }
            sony.observe(output, from: .codec)
            defer { sony.observe(nil, from: .codec) }
            var confirmed = false
            for _ in 0..<20 {
                do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
                let playback = sony.playback
                guard self.startAllowed(trigger), !audio.ldacActive, audio.output == output, sony.output == output,
                      !sony.pending, !playback.inCall, playback.state != .playing, sony.error == nil else { return }
                guard sony.earbuds.priority != nil, playback.state != nil, !sony.checkingProfile else { continue }
                if !confirmed {
                    confirmed = true
                    sony.checkProfileContext()
                    continue
                }
                let local = sony.multipoint.enabled == false || sony.multipoint.activeSource?.isLocal == true
                self.refreshDriver()
                guard CodecPreference.safeToStart(playback: playback, priority: sony.earbuds.priority,
                    pending: sony.pending, local: local, driver: self.driverReady,
                    clientsIdle: Playback.clients(on: output)?.isEmpty == true,
                    duplexIdle: Playback.routeActivity()?.input == false) else { return }
                self.start(output, sony: sony, automatic: true)
                return
            }
        }
    }

    private func updateCallMonitor() {
        callMonitor = nil
        activity = CallActivity()
        guard wasActive && preference.nativeForCalls else { return }
        callMonitor = Timer.publish(every: 0.7, tolerance: 0.1, on: .main, in: .common)
            .autoconnect().sink { [weak self] _ in
                guard let self, self.process != nil, self.activity.sample(Playback.duplexClients()) else { return }
                self.interruptForCall()
            }
    }

    private func interruptForCall() {
        guard process != nil, status.phase != .stopping else { return }
        if preference.nativeForCalls && rules.resumeAfterCall {
            interruptedUID = destination?.target.uid
        }
        stop(restoreNative: preference.nativeForCalls)
    }

    private func waitForCallEnd(on output: BluetoothOutput, audio: DeviceManager, sony: SonyControls) {
        guard !awaitingCallEnd else { return }
        awaitingCallEnd = true
        callReturn = Task { [weak self, weak audio, weak sony] in
            var quiet = CallEnd()
            for _ in 0..<7200 {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                guard let self, let audio, let sony else { return }
                guard !self.running, !self.blocked(), self.interruptedUID == output.uid,
                      audio.output == output, !audio.ldacActive, output.isCurrent else {
                    self.cancelAutomation()
                    return
                }
                guard quiet.sample(duplexIdle: Playback.routeActivity()?.input == false,
                                   inCall: sony.playback.inCall) else { continue }
                self.interruptedUID = nil
                self.awaitingCallEnd = false
                self.callReturn = nil
                self.scheduleStart(on: output, audio: audio, sony: sony, trigger: .callEnded)
                return
            }
            self?.cancelAutomation()
        }
    }

    func refreshDriver() {
        let ready = LDACDriver.loaded
        if ready != driverReady { driverReady = ready }
    }

    // The virtual device appears after takeover. Ignore the initial period
    // without a route, but stop if the user subsequently chooses another one.
    func monitor(output: Published<BluetoothOutput?>.Publisher,
                 bluetooth: Published<CBManagerState>.Publisher,
                 playback: Published<SonyPlayback>.Publisher) {
        let lostRoute = output.map { $0?.isLDAC == true }.removeDuplicates()
            .dropFirst().filter { !$0 }.map { _ in () }
        let unavailable = bluetooth.filter { $0 != .poweredOn }.map { _ in () }
        let call = playback.filter(\.inCall).map { _ in () }
        enum Interruption { case output, bluetooth, call }
        monitoring = Publishers.Merge3(lostRoute.map { Interruption.output },
            unavailable.map { Interruption.bluetooth }, call.map { Interruption.call })
            .sink { [weak self] interruption in
                guard let self else { return }
                if interruption == .call {
                    self.interruptForCall()
                    return
                }
                if interruption == .bluetooth {
                    self.cancelAutomation()
                    self.destination = nil
                    self.restoration?.cancel()
                    self.stop()
                } else {
                    self.lostOutput()
                }
            }
    }

    // Core Audio can report the default output change before unpublishing
    // the virtual device. A different output with a live driver is intentional.
    private func lostOutput() {
        guard let process, status.phase != .stopping else { return }
        if route() == .other { stop(); return }
        routeCheck?.cancel()
        routeCheck = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
            guard let self, self.process === process, self.status.phase != .stopping else { return }
            switch self.route() {
            case .selected: return
            case .other, .speakers: self.stop()
            case .missing: self.recover("The LDAC output disappeared.")
            }
        }
    }

    private func watchConnection() {
        deadline?.cancel()
        guard let process, status.phase == .connecting else { return }
        deadline = Task { [weak self, connectionTimeout] in
            do { try await Task.sleep(for: connectionTimeout) } catch { return }
            guard let self, self.process === process, self.status.phase == .connecting else { return }
            self.recover("The LDAC connection timed out.")
        }
    }

    private func recover(_ message: String) {
        guard process != nil, status.phase != .stopping else { return }
        recoveryReason = message
        stop(restoreNative: route() != .other)
    }

    func dismissFailure() {
        if case .failed = status.phase { status = LDACStatus() }
    }

    func startBlocker(for target: BluetoothOutput?, sony: SonyControls) -> String? {
        guard let target, target.hasSonyService else { return "Select compatible headphones" }
        if blocked() { return "Connecting earbuds…" }
        if sony.error != nil { return "Reconnect earbuds" }
        if sony.output != target || sony.playback.state == nil { return "Checking playback…" }
        if !sony.canUseLDAC(on: target) { return "LDAC unavailable" }
        if sony.playback.inCall { return "Call in progress" }
        if sony.playback.state == .playing { return "Pause to enable" }
        if sony.pending { return "Updating earbuds…" }
        return nil
    }

    static func arguments(address: String) -> [String]? {
        let normalized = address.replacingOccurrences(of: "-", with: ":")
        guard BluetoothAddress.parse(Array(normalized.utf8)[...]) != nil else { return nil }
        return ["--tui-events", "stream", "--input", "hal", "--auto-output", "--takeover",
                "--bitrate", "auto", "--", normalized]
    }

    func start(_ target: BluetoothOutput, sony: SonyControls, automatic: Bool = false) {
        guard !running else { return }
        if !automatic { cancelAutomation() }
        refreshDriver()
        guard driverReady else {
            status = LDACStatus(phase: .failed("Install the btpipe Output driver and restart your Mac."))
            return
        }
        if let blocked = RouteActivity.blocker(Playback.routeActivity(), inCall: sony.playback.inCall, protectOutput: false) {
            status = LDACStatus(phase: .failed(blocked.help?.0 ?? blocked.rawValue))
            return
        }
        guard target.isCurrent, startBlocker(for: target, sony: sony) == nil,
              let address = target.connectedDevice?.addressString, let arguments = Self.arguments(address: address),
              let destination = NativeAudioReturn(target: target, address: address),
              let helper = Bundle.main.url(forAuxiliaryExecutable: "btpipe") else {
            status = LDACStatus(phase: .failed("Check the selected earbuds and pause playback before starting LDAC."))
            return
        }
        let worker = Process()
        worker.executableURL = helper
        worker.arguments = arguments
        launch(worker, destination: destination)
    }

    func launch(_ worker: Process, destination: NativeAudioReturn? = nil) {
        guard !running else { return }
        let input = Pipe()
        let events = Pipe()
        worker.standardInput = input
        worker.standardOutput = events
        worker.standardError = FileHandle.nullDevice
        do {
            try worker.run()
        } catch {
            status = LDACStatus(phase: .failed("Couldn’t launch the LDAC helper. Rebuild with LDAC support."))
            return
        }
        process = worker
        self.destination = destination
        control = input.fileHandleForWriting
        status = LDACStatus(phase: .connecting)
        watchConnection()
        // Drain stdout before handling exit so a final error can't be lost.
        Task.detached(priority: .utility) { [weak self] in
            do {
                for try await line in events.fileHandleForReading.bytes.lines {
                    await self?.receive(line)
                }
            } catch {
                if worker.isRunning { worker.terminate() }
            }
            worker.waitUntilExit()
            await self?.finish()
        }
    }

    private func receive(_ line: String) {
        var next = status
        next.receive(line)
        guard next != status else { return }
        let phaseChanged = next.phase != status.phase
        let sampleChanged = next.sample != status.sample
        status = next
        if phaseChanged {
            watchConnection()
            // A driver can fail before Core Audio ever reports it as selected.
            if next.phase == .waiting && route() == .missing { lostOutput() }
        }
        if let error = next.failure {
            recover(error)
        } else if sampleChanged, next.persistentStall(at: Date()), preference.fallbackOnStalls,
                  destination != nil, route() == .selected, microphoneIdle(), !blocked() {
            recover("LDAC stopped after repeated audio delays.")
        }
    }

    private func finish() {
        deadline?.cancel()
        routeCheck?.cancel()
        process = nil
        control = nil
        defer { destination = nil; recoveryReason = nil }
        let reason = recoveryReason ?? (status.phase == .stopping ? nil :
            status.failure ?? "The LDAC connection ended unexpectedly.")
        guard let destination, reason == nil || route() != .other else {
            var finished = status
            finished.finish()
            if let reason { finished.phase = .failed(reason) }
            status = finished
            return
        }
        // Wait for the LDAC process to release its Bluetooth channels before
        // asking macOS to take over. Keep the controls suspended until verified.
        status = LDACStatus(phase: .restoring)
        restoration = Task { [weak self, restore] in
            let success = await restore(destination)
            guard let self else { return }
            self.restoration = nil
            if Task.isCancelled || !success || BluetoothOutput.current()?.uid != self.interruptedUID {
                self.interruptedUID = nil
            }
            if Task.isCancelled {
                self.status = LDACStatus(phase: .stopped)
            } else if !success {
                self.status = LDACStatus(phase: .failed("Couldn’t restore Bluetooth audio. Reconnect the earbuds in Bluetooth Settings."))
            } else {
                self.status = LDACStatus(phase: reason.map(LDACStatus.Phase.failed) ?? .stopped)
            }
        }
    }

    func stop(restoreNative: Bool = false) {
        guard let process, status.phase != .stopping else { return }
        routeCheck?.cancel()
        deadline?.cancel()
        if !restoreNative { destination = nil }
        status.phase = .stopping
        // EOF also stops the worker if BudRelay quits while waiting for audio.
        try? control?.close()
        if process.isRunning {
            process.terminate()
            // Bound shutdown if the worker is stuck inside a driver call.
            deadline = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(3)) } catch { return }
                guard let self, self.process === process, process.isRunning else { return }
                kill(process.processIdentifier, SIGKILL)
            }
        }
    }
}

struct CodecPreference: Codable, Equatable {
    var preferLDAC = false
    var automatic = false
    var nativeForCalls = false
    // Existing per-pair preferences predate this opt-in.
    private var stallFallback: Bool?
    var fallbackOnStalls: Bool {
        get { stallFallback == true }
        set { stallFallback = newValue ? true : nil }
    }

    func permits(playback: SonyPlayback, priority: UInt8?, pending: Bool, local: Bool,
                 driver: Bool, clientsIdle: Bool, duplexIdle: Bool) -> Bool {
        preferLDAC && automatic && Self.safeToStart(playback: playback, priority: priority, pending: pending,
            local: local, driver: driver, clientsIdle: clientsIdle, duplexIdle: duplexIdle)
    }

    static func safeToStart(playback: SonyPlayback, priority: UInt8?, pending: Bool, local: Bool,
                            driver: Bool, clientsIdle: Bool, duplexIdle: Bool) -> Bool {
        driver && local && clientsIdle && duplexIdle && !pending &&
        priority == 0 && playback.enabled && !playback.inCall &&
        (playback.state == .paused || playback.state == .stopped)
    }
}

struct CodecRules: Codable, Equatable {
    enum Choice: String, Codable { case native, ldac }
    enum Trigger: Equatable { case connection, app(String), callEnded }
    var apps: [String: Choice] = [:]
    var resumeAfterCall = false

    func shouldStart(_ trigger: Trigger, preference: CodecPreference, front: String?, sinceRelease: TimeInterval) -> Bool {
        let choice = front.flatMap { apps[$0] }
        guard choice != .native else { return false }
        switch trigger {
        case .connection: return sinceRelease > 15 && (choice == .ldac || (preference.preferLDAC && preference.automatic))
        case .app(let app): return sinceRelease > 15 && front == app && choice == .ldac
        case .callEnded: return resumeAfterCall && preference.nativeForCalls
        }
    }
}

struct CallEnd {
    private var quietSeconds = 0
    mutating func sample(duplexIdle: Bool, inCall: Bool) -> Bool {
        quietSeconds = duplexIdle && !inCall ? quietSeconds + 1 : 0
        return quietSeconds >= 5
    }
}

struct CallActivity {
    private var previous = Set<AudioObjectID>()
    mutating func sample(_ current: Set<AudioObjectID>?) -> Bool {
        defer { previous = current ?? [] }
        guard let current else { return false }
        return !previous.isDisjoint(with: current)
    }
}
