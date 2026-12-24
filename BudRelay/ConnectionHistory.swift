import Combine
import Foundation
import CoreAudio

// Only fixed event codes, local times and stall durations are saved. No accessory IDs, device
// names, app names, media details, or Bluetooth error strings enter this log.
enum ConnectionEvent: String, Codable {
    case sleeping = "Mac went to sleep"
    case waking = "Mac woke up"
    case caseOpened = "Case opening detected"
    case bluetoothOff = "Bluetooth unavailable"
    case bluetoothOn = "Bluetooth available"
    case selected = "Earbuds selected for Mac audio"
    case lost = "Earbuds left the Mac audio output"
    case ldac = "LDAC took over audio"
    case native = "LDAC released audio"
    case preferred = "Preferred earbuds available"
    case multipointOff = "Multipoint is off"
    case multipointOn = "Multipoint restored"
    case multipointFailed = "Multipoint change unconfirmed"
    case heldCall = "Switch blocked by an earbud call"
    case heldMic = "Switch blocked by microphone use"
    case heldAudio = "Kept active Mac audio"
    case heldRemote = "Kept playback on the other device"
    case unknownActivity = "Couldn’t check audio activity"
    case sourceMissing = "Playback device unavailable"
    case sourceService = "Device unavailable for media audio"
    case sourceAssistant = "Voice assistant in use"
    case sourceRejected = "Earbuds declined the playback switch"
    case sourceTimeout = "Playback switch unconfirmed"
    case switchReady = "Playback switch confirmed"
    case manual = "Reconnect requested"
    case restoring = "Restoring Mac audio"
    case retryAudio = "Retrying Bluetooth connection"
    case noLink = "Earbuds unreachable over Bluetooth"
    case noAudio = "Bluetooth connected without an audio output"
    case selectionFailed = "Mac did not select the earbud output"
    case helperFailed = "Bluetooth helper could not launch"
    case macRequested = "Use This Mac requested"
    case macReady = "This Mac is the playback source"
    case macFailed = "Couldn’t confirm Mac playback source"
    case restored = "Mac audio restored"
    case canceled = "Reconnect canceled"
    case changed = "Kept the new Mac output"
    case failed = "Couldn’t restore Mac audio"
    case unpaired = "Saved earbuds no longer paired"
    case controlLost = "Sony controls stopped responding"
    case writeTimeout = "Bluetooth write timed out"
    case stalled = "BudRelay stopped responding"
    case interrupted = "BudRelay quit while unresponsive"
    case controlRetry = "Retrying Sony controls"
    case controlReady = "Sony controls ready"
    case controlFailed = "Sony controls unavailable"
    case unconfirmed = "Control connection lost during a change"
    case both = "Both earbuds connected"
    case left = "Only the left earbud connected"
    case right = "Only the right earbud connected"
    case neither = "Both earbuds disconnected"

    var symbol: String {
        switch self {
        case .heldCall: "phone"
        case .heldMic: "microphone"
        case .heldAudio, .heldRemote: "pause.circle"
        case .multipointOff, .multipointFailed, .unknownActivity, .sourceMissing,
             .sourceService, .sourceAssistant, .sourceRejected, .sourceTimeout: "exclamationmark.triangle"
        case .preferred, .multipointOn, .switchReady: "checkmark.circle"
        case .sleeping: "moon"
        case .waking: "sunrise"
        case .caseOpened: "airpods.chargingcase"
        case .stalled, .interrupted, .writeTimeout, .noLink, .noAudio, .selectionFailed, .helperFailed, .macFailed,
             .bluetoothOff, .lost, .neither, .controlFailed, .failed, .unpaired, .unconfirmed, .controlLost:
            "exclamationmark.triangle"
        case .manual, .macRequested, .retryAudio, .restoring, .controlRetry: "arrow.triangle.2.circlepath"
        case .canceled, .changed: "arrow.turn.up.right"
        case .ldac, .native, .selected, .restored: "speaker.wave.2"
        case .macReady, .controlReady, .bluetoothOn: "checkmark.circle"
        case .both, .left, .right: "earbuds"
        }
    }

    enum Fix { case bluetooth, sound, reconnect, controls, sources, multipoint }

    var help: (String, Fix?)? {
        switch self {
        case .bluetoothOff: ("Turn on Bluetooth and allow BudRelay access in Privacy & Security.", .bluetooth)
        case .unpaired: ("Pair these earbuds in Bluetooth Settings before trying again.", .bluetooth)
        case .noLink: ("Open the case near this Mac and retry the connection.", .reconnect)
        case .noAudio, .helperFailed, .failed: ("Reconnect the earbuds for audio in Bluetooth Settings.", .bluetooth)
        case .selectionFailed: ("Choose your earbuds under Sound Output.", .sound)
        case .stalled, .interrupted:
            ("The interface missed a response check. Compare nearby Bluetooth and control events to see what happened around that time.", nil)
        case .writeTimeout:
            ("Bluetooth took too long to send a control message. Check the current earbud settings before retrying a change.", .controls)
        case .controlFailed, .controlLost, .unconfirmed:
            ("Close Sony Sound Connect and reopen the controls to check the current settings.", .controls)
        case .heldCall: ("Finish the call before switching devices.", nil)
        case .heldMic: ("Finish the meeting or stop microphone use, then try again.", nil)
        case .heldAudio: ("Pause Mac audio before reconnecting, or choose the output manually.", .sound)
        case .heldRemote: ("Pause the other device or choose Use This Mac to switch manually.", nil)
        case .unknownActivity: ("Check that playback is paused and refresh the device list.", .sources)
        case .sourceMissing: ("Connect both devices to the earbuds and refresh the device list.", .sources)
        case .sourceService: ("Connect the other device for media audio, then refresh.", .sources)
        case .sourceAssistant: ("Wait for the voice assistant to finish, then try again.", nil)
        case .sourceRejected, .sourceTimeout, .macFailed:
            ("Refresh the playback source before requesting another switch.", .sources)
        case .multipointOff: ("Restore multipoint while paused to connect a second device.", .multipoint)
        case .multipointFailed: ("Refresh the device list to check whether multipoint changed.", .sources)
        default: nil
        }
    }

    static func buds(left: Bool?, right: Bool?) -> Self? {
        guard let left, let right else { return nil }
        return left ? (right ? .both : .left) : (right ? .right : .neither)
    }
}

@MainActor
final class ConnectionHistory: ObservableObject {
    struct Entry: Codable, Identifiable {
        private enum CodingKeys: CodingKey { case date, event, seconds }
        let id = UUID()
        let date: Date
        let event: ConnectionEvent
        var seconds: Int?
        var title: String {
            if event == .stalled, let seconds { return "Interface unresponsive for \(seconds) s" }
            return event.rawValue
        }
    }

    private static let key = "connectionEvents.v1"
    private let defaults: UserDefaults
    @Published private(set) var entries: [Entry] = []
    private var expiry: Task<Void, Never>?

    init(defaults: UserDefaults = .standard, now: Date = Date()) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.key),
           let recent = try? JSONDecoder().decode([Entry].self, from: data) {
            replace(recent, now: now)
        }
        if let start = defaults.object(forKey: ResponsivenessMonitor.marker) as? Date {
            recordStall(start: start, seconds: nil, now: now)
            defaults.removeObject(forKey: ResponsivenessMonitor.marker)
        }
    }

    func recordStall(start: Date, seconds: Int?, now: Date = Date()) {
        let entry = Entry(date: start, event: seconds == nil ? .interrupted : .stalled, seconds: seconds)
        replace((entries + [entry]).sorted { $0.date > $1.date }, now: now)
    }

    func record(_ event: ConnectionEvent, at date: Date = Date()) {
        if let latest = entries.first, latest.event == event,
           (0...3).contains(date.timeIntervalSince(latest.date)) { return }
        replace([Entry(date: date, event: event)] + entries, now: date)
    }

    func trim(now: Date = Date()) {
        replace(entries, now: now)
    }

    private func replace(_ events: [Entry], now: Date) {
        expiry?.cancel()
        entries = Array(events.filter { (0..<86400).contains(now.timeIntervalSince($0.date)) }.prefix(80))
        guard let last = entries.last else {
            defaults.removeObject(forKey: Self.key)
            return
        }
        defaults.set(try? JSONEncoder().encode(entries), forKey: Self.key)
        let remaining = 86400 - now.timeIntervalSince(last.date)
        expiry = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(remaining)) } catch { return }
            self?.trim()
        }
    }

    func clear() {
        expiry?.cancel()
        entries.removeAll()
        defaults.removeObject(forKey: Self.key)
    }
}

// Only explicitly chosen, hashed device identities survive a restart. Store
// manual opt-outs separately to avoid retaking the output on the next launch.
struct PreferredPair {
    private static let preference = "preferredEarbuds"
    private static let paused = "preferredEarbudsPaused"
    private let defaults: UserDefaults
    private(set) var key: String?
    private(set) var suspended: Bool

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        key = defaults.string(forKey: Self.preference)
        suspended = defaults.bool(forKey: Self.paused)
    }

    mutating func choose(_ value: String?) {
        key = value
        defaults.set(value, forKey: Self.preference)
        pause(false)
    }

    mutating func pause(_ value: Bool) {
        guard suspended != value else { return }
        suspended = value
        defaults.set(value, forKey: Self.paused)
    }

    func matches(_ uid: String) -> Bool {
        key != nil && key == DeviceHistory.identifier(uid)
    }
}

// A manual output switch or second route change cancels automatic recovery.
struct RouteRecovery {
    enum State: Equatable { case idle, selected, waking(until: TimeInterval), waiting, fallback(AudioDeviceID) }
    private(set) var state = State.idle
    var armed: Bool { state != .idle }

    mutating func watchPreferred(_ id: AudioDeviceID?, builtIn: Bool, matches: Bool, suspended: Bool) -> Bool {
        guard state == .idle, let id, builtIn, matches, !suspended else { return false }
        state = .fallback(id)
        return true
    }

    mutating func selected() { state = .selected }
    mutating func cancel() { state = .idle }

    // Core Audio may have no default at wake. Keep the pre-sleep selection
    // until the first published route, within the nine-second wake check.
    mutating func woke(at now: TimeInterval) {
        if state == .selected { state = .waking(until: now + 9) }
    }

    mutating func lost(current: AudioDeviceID?, builtIn: Bool, stillAvailable: Bool,
                       now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard armed else { return }
        if case .waking(let until) = state, now >= until { state = .waiting }
        guard let current else {
            if state == .selected { state = .waiting }
            return
        }
        guard builtIn else { cancel(); return }
        if case .waking = state {
            state = .fallback(current)
        } else if case .fallback(let previous) = state {
            if previous != current { cancel() }
        } else {
            state = stillAvailable ? .idle : .fallback(current)
        }
    }

    func permits(_ id: AudioDeviceID?, automatic: Bool, bluetooth: Bool, ldac: Bool,
                 sleeping: Bool, busy: Bool) -> Bool {
        guard let id, bluetooth, !ldac, !sleeping, !busy else { return false }
        return !automatic || state == .fallback(id)
    }
}

// A missing response on the control channel says nothing about either bud.
// Report a disconnect only when the earbuds themselves sent a negative flag.
struct ConnectionStatus {
    let audio: String
    let controls: String
    let left: String
    let right: String

    init(selected: Bool, available: Bool, ldac: Bool, restoring: Bool, powered: Bool,
         matching: Bool, retrying: Bool, failed: Bool, settings: SonySettings, telemetryOnly: Bool = false) {
        let ready = powered && matching && !failed && !retrying && (telemetryOnly || settings.mode != nil || settings.preset != nil)
        if ldac {
            audio = selected ? "LDAC" : "LDAC transition"
            controls = "Paused for LDAC"
        } else if restoring {
            audio = "Reconnecting…"
            controls = "Waiting for audio"
        } else if selected {
            audio = ready ? settings.sound.codec.map { "Selected · " + $0 } ?? "Selected" : "Selected"
            if !powered { controls = "Bluetooth unavailable" }
            else if failed { controls = "Unavailable" }
            else if retrying { controls = "Reconnecting…" }
            else { controls = ready ? "Ready" : "Connecting…" }
        } else {
            audio = available ? "Available, not selected" : "Unavailable"
            controls = powered ? "Inactive" : "Bluetooth unavailable"
        }
        let reporting = !ldac && selected && powered && !restoring && ready
        func status(_ linked: Bool?) -> String {
            guard reporting, let linked else { return "Unknown" }
            return linked ? "Connected" : "Disconnected"
        }
        left = status(settings.leftConnected)
        right = status(settings.rightConnected)
    }
}
