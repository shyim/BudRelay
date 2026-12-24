import AppKit
import CoreAudio
import Foundation
import IOBluetooth
import Observation

// Initializing the legacy controller can wait indefinitely for Bluetooth
// permission. Views read only this in-memory value. Start a lookup after
// Core Bluetooth reports poweredOn, and discard replies from a prior radio.
@Observable
final class LocalBluetoothAddress {
    static let shared = LocalBluetoothAddress()
    private(set) var value: String?
    @ObservationIgnored private var generation = 0

    func update(powered: Bool, lookup: @escaping () -> String? = {
        IOBluetoothHostController.default()?.addressAsString()
    }) {
        generation &+= 1
        value = nil
        guard powered else { return }
        let request = generation
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let address = lookup()?.replacingOccurrences(of: "-", with: ":").uppercased()
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == request, let address,
                      BluetoothAddress.parse(Array(address.utf8)[...]) != nil else { return }
                self.value = address
            }
        }
    }
}

extension SonySource {
    var isLocal: Bool { id.uppercased() == Self.localAddress }
    var displayName: String { isLocal ? "This Mac" : name }
    var playbackKey: String { DeviceHistory.identifier(id.uppercased()) }

    static var localAddress: String? { LocalBluetoothAddress.shared.value }
}

// A meeting may have separate microphone and playback processes. Check
// activity flags only. No app names or audio samples are captured here.
struct RouteActivity: Equatable {
    var input: Bool
    var output: Bool

    static func blocker(_ activity: Self?, inCall: Bool, protectOutput: Bool) -> ConnectionEvent? {
        if inCall { return .heldCall }
        guard let activity else { return .unknownActivity }
        if activity.input { return .heldMic }
        if protectOutput && activity.output { return .heldAudio }
        return nil
    }

    static func switchBlocker(_ playback: SonyPlayback, protectingMedia: Bool) -> ConnectionEvent? {
        if playback.inCall { return .heldCall }
        guard protectingMedia else { return nil }
        switch playback.state {
        case .playing: return .heldRemote
        case .paused, .stopped: return nil
        default: return .unknownActivity
        }
    }
}

// Sample only active output processes on this device. The device's own
// "running" flag can stay set throughout a microphone session.
enum Playback {
    static func clients(on output: BluetoothOutput, excluding ignored: Set<String> = []) -> Set<AudioObjectID>? {
        guard let processes = activeProcesses(on: output) else { return nil }
        if ignored.isEmpty { return Set(processes.keys) }
        return Set(processes.compactMap { process, pid in
            if let id = bundleID(process, pid: pid), isIgnored(id, excluding: ignored) { return nil }
            return process
        })
    }

    // Resolve names only when a rule needs them. No audio or content is captured.
    static func applications(on output: BluetoothOutput) -> Set<String>? {
        guard let processes = activeProcesses(on: output) else { return nil }
        return Set(processes.compactMap { bundleID($0.key, pid: $0.value) })
    }

    static func routeActivity() -> RouteActivity? {
        guard let ids = property(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyProcessObjectList) else { return nil }
        var result = RouteActivity(input: false, output: false)
        for id in ids {
            guard property(id, kAudioProcessPropertyPID)?.first != UInt32(getpid()) else { continue }
            if property(id, kAudioProcessPropertyIsRunningInput)?.first == 1 { result.input = true }
            if property(id, kAudioProcessPropertyIsRunningOutput)?.first == 1 { result.output = true }
            if result.input && result.output { break }
        }
        return result
    }

    // A call-like Mac audio session needs an active microphone and output
    // from the same Core Audio client. No samples or microphone data are read.
    static func duplexClients() -> Set<AudioObjectID>? {
        guard let ids = property(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyProcessObjectList) else { return nil }
        return Set(ids.filter { id in
            property(id, kAudioProcessPropertyIsRunningInput)?.first == 1 &&
            property(id, kAudioProcessPropertyIsRunningOutput)?.first == 1 &&
            property(id, kAudioProcessPropertyPID)?.first != UInt32(getpid())
        })
    }

    private static func activeProcesses(on output: BluetoothOutput) -> [AudioObjectID: pid_t]? {
        guard let processes = property(AudioObjectID(kAudioObjectSystemObject),
                                       kAudioHardwarePropertyProcessObjectList) else { return nil }
        var active = [AudioObjectID: pid_t]()
        for process in processes {
            guard property(process, kAudioProcessPropertyIsRunningOutput)?.first == 1,
                  let devices = property(process, kAudioProcessPropertyDevices, kAudioObjectPropertyScopeOutput),
                  devices.contains(output.id) else { continue }
            guard let pid = property(process, kAudioProcessPropertyPID)?.first else { return nil }
            guard pid != UInt32(getpid()) else { continue }
            active[process] = pid_t(bitPattern: pid)
        }
        return active
    }

    // Electron and browser audio often belongs to a nested helper bundle.
    static func isIgnored(_ id: String, excluding ignored: Set<String>) -> Bool {
        ignored.contains { matches(id, app: $0) }
    }

    static func matches(_ id: String, app: String) -> Bool {
        let id = id.lowercased()
        let prefix = app.lowercased()
        return !prefix.isEmpty && (id == prefix || id.hasPrefix(prefix + "."))
    }

    private static func bundleID(_ process: AudioObjectID, pid: pid_t) -> String? {
        processIdentifier(process) ?? NSRunningApplication(processIdentifier: pid)?.bundleIdentifier
    }

    private static func processIdentifier(_ process: AudioObjectID) -> String? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioProcessPropertyBundleID,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout.size(ofValue: value))
        guard AudioObjectGetPropertyData(process, &address, 0, nil, &size, &value) == noErr,
              let value else { return nil }
        let id = value.takeRetainedValue() as String
        return id.isEmpty ? nil : id
    }

    private static func property(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector,
                                 _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> [UInt32]? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: 0)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr,
              size.isMultiple(of: 4) else { return nil }
        guard size > 0 else { return [] }
        var values = [UInt32](repeating: 0, count: Int(size / 4))
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &values) == noErr else { return nil }
        return Array(values.prefix(Int(size / 4)))
    }
}

struct PlaybackStart {
    private var last: Set<AudioObjectID>?
    private var newClients = Set<AudioObjectID>()

    // Require two consecutive samples. Enabling this feature or changing
    // outputs establishes a baseline and never moves existing playback.
    mutating func sample(_ clients: Set<AudioObjectID>?) -> Set<AudioObjectID> {
        defer { last = clients }
        guard let clients, let last else {
            newClients = []
            return []
        }
        let started = newClients.intersection(clients)
        newClients = clients.subtracting(last)
        return started
    }
}

// The XM6 can continue reporting Playing even after all Mac clients
// have stopped. Only corroborate local playback, never infer phone state
// or translate this observation into a Play or Pause command.
struct MacPlaybackActivity {
    private var quietChecks = 0

    mutating func sample(outputIdle: Bool?) -> Bool {
        quietChecks = outputIdle == true ? min(2, quietChecks + 1) : 0
        return quietChecks == 2
    }
}

struct SourceSwitch: Equatable {
    let from: SonySource
    let to: SonySource

    init?(state: SonyMultipoint, destination: String) {
        guard state.switchCommand(to: destination) != nil, let sources = state.sources,
              let from = sources.first(where: { $0.id == state.activeID }),
              let to = sources.first(where: { $0.id == destination }) else { return nil }
        self.from = from
        self.to = to
    }

    func canUndo(in state: SonyMultipoint) -> Bool {
        state.activeID == to.id && state.switchCommand(to: from.id) != nil
    }

    func reverses(_ previous: SourceSwitch?) -> Bool {
        guard let previous else { return false }
        return from.id == previous.to.id && to.id == previous.from.id
    }
}

// Consider a preference only once per connected pair of sources. A change of
// active device, slot order or control-channel restart is not a new connection.
struct PlaybackConnection {
    private var members: Set<String> = []

    mutating func joined(_ state: SonyMultipoint, preferred: String?, localID: String?) -> SourceSwitch? {
        guard let sources = state.sources else { return nil }
        let next = Set(sources.map { $0.id.uppercased() })
        guard members != next else { return nil }
        members = next
        guard next.count == 2, let localID, next.contains(localID), let preferred,
              let target = sources.first(where: { $0.playbackKey == preferred }) else { return nil }
        return SourceSwitch(state: state, destination: target.id)
    }
}

// A return belongs to one confirmed, BudRelay-initiated switch. No Bluetooth
// addresses are persisted. Each direction needs a fresh Sony list and a second
// Core Audio sample before it can send a command.
struct PlaybackAutomation {
    private var starts = PlaybackStart()
    private var takeover: SourceSwitch?
    private var onJoin: SourceSwitch?
    private var idleSince: TimeInterval?
    private var candidate: (change: SourceSwitch, clients: Set<AudioObjectID>, expires: TimeInterval)?
    var awaitingReply: Bool { candidate != nil }
    var returning: Bool { takeover != nil }
    var checkingPreference: Bool { candidate?.clients.isEmpty == true && !returning }
    func replyExpired(at now: TimeInterval) -> Bool { candidate.map { now >= $0.expires } ?? false }

    mutating func didTakeOver(_ change: SourceSwitch) {
        self = PlaybackAutomation()
        takeover = change
    }

    mutating func preferOnConnection(_ change: SourceSwitch) {
        self = PlaybackAutomation()
        onJoin = change
    }

    mutating func interruptSample() {
        starts = PlaybackStart()
        idleSince = nil
        candidate = nil
        onJoin = nil
    }

    // Returns true when the service should query the earbuds for confirmation.
    mutating func sample(_ clients: Set<AudioObjectID>?, in state: SonyMultipoint,
                         localID: String, now: TimeInterval, delay: TimeInterval = 5,
                         staying: Bool = false) -> Bool {
        guard let clients else { interruptSample(); return false }
        if let candidate, now >= candidate.expires { self.candidate = nil }
        if staying { interruptSample(); return false }
        if let change = onJoin {
            onJoin = nil
            guard clients.isEmpty, SourceSwitch(state: state, destination: change.to.id) == change else { return false }
            candidate = (change, [], now + 2)
            return true
        }
        if checkingPreference {
            if !clients.isEmpty { interruptSample() }
            return false
        }
        if let takeover {
            guard takeover.canUndo(in: state), takeover.to.id.uppercased() == localID else {
                self = PlaybackAutomation()
                return false
            }
            guard clients.isEmpty else { interruptSample(); return false }
            guard let idleSince else { self.idleSince = now; return false }
            guard now - idleSince >= delay, candidate == nil,
                  let change = SourceSwitch(state: state, destination: takeover.from.id) else { return false }
            candidate = (change, [], now + 2)
        } else {
            let started = starts.sample(clients)
            guard !started.isEmpty, let target = state.sources?.first(where: { $0.id.uppercased() == localID }),
                  let change = SourceSwitch(state: state, destination: target.id) else { return false }
            candidate = (change, started, now + 2)
        }
        return true
    }

    mutating func confirm(in state: SonyMultipoint, clients: Set<AudioObjectID>?, now: TimeInterval) -> SourceSwitch? {
        guard let candidate else { return nil }
        self.candidate = nil
        guard now < candidate.expires, let clients,
              SourceSwitch(state: state, destination: candidate.change.to.id) == candidate.change else {
            idleSince = nil
            return nil
        }
        if candidate.clients.isEmpty {
            guard clients.isEmpty else { idleSince = nil; return nil }
            // Consume the return before issuing it. A failed command must not loop.
            takeover = nil
        } else if clients.isDisjoint(with: candidate.clients) {
            return nil
        }
        return candidate.change
    }
}
