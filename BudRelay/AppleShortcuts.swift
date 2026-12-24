import AppIntents
import CoreBluetooth
import Foundation

enum NoiseOption: String, AppEnum {
    case cancel, ambient, off
    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "Noise Control")
    static var caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .cancel: "Noise Cancellation", .ambient: "Transparency", .off: "Off"
    ]
    var mode: ANCMode {
        switch self {
        case .cancel: .noiseCancellation
        case .ambient: .transparency
        case .off: .off
        }
    }
}

enum EqualizerOption: String, AppEnum {
    case off, heavy, clear, soft, gaming, custom, user1, user2
    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "Equalizer Preset")
    static var caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .off: "Off", .heavy: "Heavy", .clear: "Clear", .soft: "Soft", .gaming: "Gaming",
        .custom: "Custom", .user1: "User 1", .user2: "User 2"
    ]
    var preset: UInt8 {
        switch self {
        case .off: 0
        case .heavy: 0x30
        case .clear: 0x31
        case .soft: 0x32
        case .gaming: 0x20
        case .custom: 0xa0
        case .user1: 0xa1
        case .user2: 0xa2
        }
    }
}

private struct EarbudActionError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
    init(_ message: String) { self.message = message }
}

// Shortcuts launches the app on demand. Keep the shared channel open until
// Sony confirms the requested value and never resend an interrupted write.
@MainActor
private enum EarbudAction {
    case batteries, reconnect, useMac, noise(ANCMode), equalizer(UInt8)
    static var busy = false

    func run() async throws -> String {
        let service = EarbudService.shared
        let sony = service.sony
        let link = service.connection
        guard !Self.busy else { throw EarbudActionError("Another shortcut is running.") }
        Self.busy = true
        defer { Self.busy = false }
        for _ in 0..<45 {
            if service.scanner.bluetoothState == .poweredOn && link.destination != nil { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        guard service.scanner.bluetoothState == .poweredOn, !service.audio.ldacActive else {
            throw EarbudActionError("Use normal Bluetooth audio and enable Bluetooth.")
        }
        guard !sony.pending, !link.busy else { throw EarbudActionError("The earbuds are busy.") }
        if case .useMac = self {
            guard let request = link.useThisMac(), await request.value else {
                throw EarbudActionError(link.failure ?? "Couldn’t confirm this Mac as the playback device.")
            }
            return "Using This Mac"
        }
        if case .reconnect = self {
            guard link.canReconnect, let uid = link.destination?.target.uid else {
                throw EarbudActionError("The saved earbuds are unavailable or in a call.")
            }
            link.reconnect()
            for _ in 0..<140 {
                if !link.restoring { break }
                try await Task.sleep(for: .milliseconds(100))
            }
            guard link.failure == nil, !link.restoring, service.audio.output?.uid == uid else {
                throw EarbudActionError(link.failure ?? "Couldn’t restore the earbuds as Mac output.")
            }
        }
        // Core Audio can finish reconnecting before cached services arrive.
        if let route = service.audio.output, !route.canMonitor {
            for _ in 0..<40 {
                guard route.sameRoute(as: service.audio.output), service.audio.output?.canMonitor == false else { break }
                try await Task.sleep(for: .milliseconds(100))
            }
        }
        guard let target = service.audio.output, target.canMonitor,
              target.isCurrent else { throw EarbudActionError("Select compatible headphones as Mac audio first.") }
        sony.observe(target, from: .intent)
        defer { sony.observe(nil, from: .intent) }
        for _ in 0..<95 {
            try await Task.sleep(for: .milliseconds(100))
            guard target == service.audio.output, sony.output == target, !service.audio.ldacActive,
                  !sony.reconnecting, !sony.pending, sony.error == nil else {
                throw EarbudActionError("The earbud connection changed. Try again.")
            }
            let settings = sony.settings
            switch self {
            case .batteries:
                if let battery = settings.headphoneBattery { return battery.battery.description }
                if !sony.extendedControls && settings.batteries != Batteries() { return settings.batteries.description }
                guard settings.batteries != Batteries(), settings.leftConnected != nil,
                      settings.batteries.chargingCase.level != nil else { continue }
                return settings.batteries.description
            case .reconnect, .useMac:
                if !target.hasSonyService || sony.capabilities != nil { return "Connected" }
                continue
            case .noise, .equalizer:
                guard target.hasSonyService, sony.capabilities == nil || sony.extendedControls else {
                    throw EarbudActionError("This device doesn’t support sound shortcuts.")
                }
                guard sony.playback.state != nil else { continue }
                guard !sony.playback.inCall else { throw EarbudActionError("A call is in progress.") }
                switch self {
                case .noise(let mode):
                    guard settings.mode != nil else { continue }
                    if settings.mode == mode { return mode.rawValue }
                    sony.setMode(mode)
                case .equalizer(let id):
                    guard settings.preset != nil, !settings.presets.isEmpty, settings.sound.eqAvailable else { continue }
                    guard settings.command(forPreset: id) != nil else { throw EarbudActionError("This preset isn’t available.") }
                    if settings.preset == id { return "Selected" }
                    sony.setPreset(id)
                default: break
                }
            }
            guard sony.pending else { throw EarbudActionError("The earbuds didn’t accept the request.") }
            for _ in 0..<60 {
                try await Task.sleep(for: .milliseconds(100))
                guard sony.output == target, service.audio.output == target, !sony.reconnecting, sony.error == nil else { break }
                if sony.pending { continue }
                switch self {
                case .noise(let mode) where sony.settings.mode == mode: return mode.rawValue
                case .equalizer(let id) where sony.settings.preset == id: return "Selected"
                default: break
                }
                break
            }
            throw EarbudActionError("The earbuds didn’t confirm this change.")
        }
        if case .batteries = self, sony.settings.batteries != Batteries() { return sony.settings.batteries.description }
        throw EarbudActionError("The earbuds didn’t report the required settings.")
    }
}

struct SetEarbudNoiseIntent: AppIntent {
    static var title: LocalizedStringResource = "Set Earbud Noise Control"
    @Parameter(title: "Mode") var mode: NoiseOption
    static var parameterSummary: some ParameterSummary { Summary("Set earbud noise control to \(\.$mode)") }
    @MainActor func perform() async throws -> some IntentResult {
        _ = try await EarbudAction.noise(mode.mode).run()
        return .result()
    }
}

struct SetEarbudEQIntent: AppIntent {
    static var title: LocalizedStringResource = "Set Earbud Equalizer"
    @Parameter(title: "Preset") var preset: EqualizerOption
    static var parameterSummary: some ParameterSummary { Summary("Set earbud equalizer to \(\.$preset)") }
    @MainActor func perform() async throws -> some IntentResult {
        _ = try await EarbudAction.equalizer(preset.preset).run()
        return .result()
    }
}

struct EarbudBatteryIntent: AppIntent {
    static var title: LocalizedStringResource = "Get Earbud Batteries"
    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let levels = try await EarbudAction.batteries.run()
        return .result(value: levels, dialog: "\(levels)")
    }
}

struct ReconnectEarbudIntent: AppIntent {
    static var title: LocalizedStringResource = "Reconnect Earbuds"
    @MainActor func perform() async throws -> some IntentResult {
        _ = try await EarbudAction.reconnect.run()
        return .result()
    }
}

struct UseThisMacIntent: AppIntent {
    static var title: LocalizedStringResource = "Use This Mac"
    static var description = IntentDescription("Reconnect your earbuds and switch playback to this Mac without starting media.")
    @MainActor func perform() async throws -> some IntentResult {
        _ = try await EarbudAction.useMac.run()
        return .result()
    }
}

struct BudRelayShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: EarbudBatteryIntent(), phrases: ["Check batteries with \(.applicationName)"],
                    shortTitle: "Get Earbud Batteries", systemImageName: "battery.75percent")
        AppShortcut(intent: UseThisMacIntent(), phrases: ["Use this Mac with \(.applicationName)"],
                    shortTitle: "Use This Mac", systemImageName: "laptopcomputer")
        AppShortcut(intent: ReconnectEarbudIntent(), phrases: ["Reconnect earbuds with \(.applicationName)"],
                    shortTitle: "Reconnect Earbuds", systemImageName: "earbuds")
        AppShortcut(intent: SetEarbudNoiseIntent(), phrases: ["Set noise control with \(.applicationName)"],
                    shortTitle: "Set Noise Control", systemImageName: "waveform")
        AppShortcut(intent: SetEarbudEQIntent(), phrases: ["Set equalizer with \(.applicationName)"],
                    shortTitle: "Set Equalizer", systemImageName: "slider.horizontal.3")
    }
}
