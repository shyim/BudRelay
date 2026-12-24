import AppKit
import Combine
import Foundation

// Keep the original raw strings so existing per-device profiles still decode.
enum SoundContext: Hashable, RawRepresentable, Codable {
    case mac, other, idle, app(String), device(String)

    static let activities: [Self] = [.mac, .other, .idle]

    init?(rawValue: String) {
        switch rawValue {
        case "This Mac": self = .mac
        case "Other Device": self = .other
        case "Idle": self = .idle
        default:
            if rawValue.hasPrefix("device:earbuds."), rawValue.count > 15 {
                self = .device(String(rawValue.dropFirst(7)))
                return
            }
            guard rawValue.hasPrefix("app:"), rawValue.count > 4 else { return nil }
            self = .app(String(rawValue.dropFirst(4)))
        }
    }

    var rawValue: String {
        switch self {
        case .mac: "This Mac"
        case .other: "Other Device"
        case .idle: "Idle"
        case .app(let id): "app:" + id
        case .device(let key): "device:" + key
        }
    }

    static func paired(_ address: String) -> Self {
        .device(DeviceHistory.identifier(address.uppercased()))
    }

    var isDevice: Bool {
        if case .device = self { return true }
        return false
    }

    func title(in sources: SonyMultipoint) -> String {
        guard isDevice else { return title }
        return sources.paired.first { Self.paired($0.id) == self }?.displayName ?? title
    }

    var appID: String? {
        if case .app(let id) = self { return id }
        return nil
    }

    var title: String {
        if case .device(let id) = self { return "Saved Device · \(id.dropFirst(8).prefix(5))" }
        guard let appID else { return rawValue }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: appID)?
            .deletingPathExtension().lastPathComponent ?? appID
    }

    var delay: TimeInterval { self == .idle ? 5 : 2 }

    static func detect(_ playback: SonyPlayback, sources: SonyMultipoint, localID: String?, profiles: ProfilePreferences? = nil) -> Self? {
        guard playback.enabled, !playback.inCall else { return nil }
        switch playback.state {
        case .paused, .stopped: return .idle
        case .playing:
            if sources.enabled == false { return .mac }
            guard let localID, let source = sources.activeSource,
                  sources.sources?.contains(where: { $0.id.uppercased() == localID.uppercased() }) == true
            else { return nil }
            if source.id.uppercased() == localID.uppercased() { return .mac }
            let device = Self.paired(source.id)
            return profiles?.profiles[device] != nil ? device : .other
        default: return nil
        }
    }
}

// A missing selection leaves that part of the sound alone. The EQ choice is
// a preset number, never a replacement for the user's saved curve.
struct SoundProfile: Codable, Equatable {
    var mode: ANCMode?
    var preset: UInt8?
    var chat: Bool?
    var isEmpty: Bool { mode == nil && preset == nil && chat == nil }

    enum Step: Equatable {
        case noise(ANCMode), equalizer(UInt8), speakToChat(Bool)

        func matches(_ settings: SonySettings) -> Bool {
            switch self {
            case .noise(let value): return settings.mode == value
            case .equalizer(let value): return settings.preset == value
            case .speakToChat(let value): return settings.sound.chatEnabled == value
            }
        }
    }

    func steps(in settings: SonySettings, functions: Set<UInt8>, earbuds: EarbudSettings) -> [Step]? {
        guard earbuds.hasPowerStatus else { return nil }
        let limited = earbuds.savingActive == true ? earbuds.limitedFunctions : []
        var result: [Step] = []
        if let mode, mode != settings.mode {
            guard functions.contains(8), settings.command(for: mode) != nil else { return nil }
            result.append(.noise(mode))
        }
        if let preset, preset != settings.preset {
            guard functions.contains(0x10), !limited.contains(0x57), settings.sound.eqAvailable,
                  settings.command(forPreset: preset) != nil else { return nil }
            result.append(.equalizer(preset))
        }
        if let chat, chat != settings.sound.chatEnabled {
            guard functions.contains(0x20), !limited.contains(0xfc),
                  SoundChange.chat(chat).command(in: settings) != nil else { return nil }
            result.append(.speakToChat(chat))
        }
        return result
    }
}

struct ProfilePreferences: Codable, Equatable {
    var enabled = false
    var profiles = [SoundContext: SoundProfile]()

    var apps: [String] { profiles.keys.compactMap(\.appID).sorted() }

    // Prefer an exact or more specific helper match. If several apps play,
    // keep the current app until it stops to avoid switching on each sample.
    func resolve(_ context: SoundContext?, keeping active: SoundContext?,
                 applications: () -> Set<String>?) -> SoundContext? {
        guard context == .mac, !apps.isEmpty else { return context }
        guard let running = applications() else { return nil }
        let rules = apps
        let matches = Set(running.compactMap { id in
            rules.filter { Playback.matches(id, app: $0) }.max { $0.count < $1.count }
        })
        if let id = active?.appID, matches.contains(id) { return active }
        return matches.min().map(SoundContext.app) ?? .mac
    }

    subscript(_ context: SoundContext) -> SoundProfile {
        get { profiles[context] ?? SoundProfile() }
        set {
            profiles[context] = newValue.isEmpty ? nil : newValue
            if profiles.isEmpty { enabled = false }
        }
    }
}

@MainActor
final class AdaptiveProfiles: ObservableObject {
    @Published private(set) var preferences = ProfilePreferences()
    @Published private(set) var message: String?
    @Published private(set) var applying = false
    @Published private(set) var active: SoundContext?
    private var appMonitor: AnyCancellable?
    private let applications: (BluetoothOutput) -> Set<String>?
    private var output: BluetoothOutput?
    private weak var sony: SonyControls?
    private var subscription: AnyCancellable?
    private var work: Task<Void, Never>?
    private var lastHandled: SoundContext?
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard,
         applications: @escaping (BluetoothOutput) -> Set<String>? = Playback.applications(on:)) {
        self.defaults = defaults
        self.applications = applications
    }

    private func key(_ output: BluetoothOutput) -> String {
        "adaptive." + DeviceHistory.identifier(output.uid)
    }

    func observe(_ target: BluetoothOutput?, sony: SonyControls) {
        guard target != output else { return }
        stop()
        self.sony = sony
        output = target
        preferences = target.flatMap { defaults.data(forKey: key($0)) }
            .flatMap { try? JSONDecoder().decode(ProfilePreferences.self, from: $0) } ?? ProfilePreferences()
        if preferences.enabled { start() }
    }

    func setEnabled(_ enabled: Bool, on target: BluetoothOutput) {
        guard target == output, enabled != preferences.enabled,
              !enabled || !preferences.profiles.isEmpty else { return }
        preferences.enabled = enabled
        save(target)
        if enabled { start() } else { stop() }
    }

    func set(_ profile: SoundProfile, for context: SoundContext, on target: BluetoothOutput) {
        guard target == output, context.appID?.isEmpty != true, preferences[context] != profile else { return }
        cancel()
        let wasEnabled = preferences.enabled
        preferences[context] = profile
        save(target)
        guard wasEnabled else { return }
        if !preferences.enabled { stop(); return }
        // Editing a rule never applies it to an already playing app.
        if let sony {
            updateMonitor()
            active = current(sony)
            lastHandled = active
        }
    }

    private func save(_ target: BluetoothOutput) {
        defaults.set(try? JSONEncoder().encode(preferences), forKey: key(target))
    }

    private func start() {
        guard let sony, let output else { return }
        sony.observe(output, from: .profiles)
        subscription = sony.$playback.combineLatest(sony.$multipoint)
            .map { [weak self] playback, sources in
                SoundContext.detect(playback, sources: sources, localID: SonySource.localAddress, profiles: self?.preferences)
            }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.updateMonitor()
                self?.sample()
            }
    }

    private func updateMonitor() {
        guard preferences.enabled, let sony, activity(sony) == .mac, !preferences.apps.isEmpty else {
            appMonitor = nil
            return
        }
        guard appMonitor == nil else { return }
        appMonitor = Timer.publish(every: 1, tolerance: 0.15, on: .main, in: .common)
            .autoconnect().sink { [weak self] _ in self?.sample() }
    }

    private func cancel() {
        work?.cancel()
        work = nil
        if applying { sony?.observe(nil, from: .applyingProfile) }
        applying = false
        message = nil
    }

    private func stop() {
        subscription = nil
        appMonitor = nil
        active = nil
        cancel()
        lastHandled = nil
        sony?.observe(nil, from: .profiles)
    }

    private func sample() {
        guard preferences.enabled, let sony else { return }
        let context = current(sony)
        guard context != active else { return }
        active = context
        cancel()
        guard let context, context != lastHandled else { return }
        schedule(context, automatic: true)
    }

    func applyNow(_ context: SoundContext, on target: BluetoothOutput) {
        guard output == target, sony?.output == target, !applying, !preferences[context].isEmpty else { return }
        cancel()
        schedule(context, automatic: false)
    }

    // Delay transitions so a short pause doesn't undo a manual adjustment.
    // Observe only changes of context. A manual edit stays put until the next one.
    private func schedule(_ context: SoundContext, automatic: Bool) {
        guard let output, let sony else { return }
        let profile = preferences[context]
        if !automatic {
            // Hold the shared connection across all readbacks if the settings window closes.
            sony.observe(output, from: .applyingProfile)
            applying = true
        }
        work = Task { [weak self] in
            if automatic { try? await Task.sleep(for: .seconds(context.delay)) }
            guard !Task.isCancelled, let self else { return }
            defer {
                if !Task.isCancelled {
                    if !automatic { sony.observe(nil, from: .applyingProfile) }
                    self.applying = false
                }
            }
            guard self.output == output, sony.output == output else { return }
            if automatic {
                guard self.current(sony) == context else { return }
                self.lastHandled = context
            }
            guard !profile.isEmpty else { return }
            self.applying = true
            guard await self.waitUntilReady(sony, output: output) else { return }
            let initial = automatic ? self.current(sony) : self.activity(sony)
            if automatic {
                guard initial == context else { return }
                sony.checkProfileContext()
                guard await self.waitUntilReady(sony, output: output, checking: true),
                      self.current(sony) == context else { return }
            }
            guard let steps = profile.steps(in: sony.settings, functions: sony.profileFunctions, earbuds: sony.earbuds)
            else { self.message = "Some settings are unavailable. Check Auto Power Save and try again."; return }
            for step in steps {
                guard !Task.isCancelled, (automatic ? self.current(sony) : self.activity(sony)) == initial, !sony.playback.inCall,
                      !sony.pending, self.output == output, sony.output == output,
                      profile.steps(in: sony.settings, functions: sony.profileFunctions, earbuds: sony.earbuds) != nil
                else { return }
                if step.matches(sony.settings) { continue }
                switch step {
                case .noise(let value): sony.setMode(value)
                case .equalizer(let value): sony.setPreset(value)
                case .speakToChat(let value): sony.applySound(.chat(value), to: output)
                }
                guard await self.waitUntilReady(sony, output: output) else { return }
                guard step.matches(sony.settings), sony.error == nil else {
                    self.message = "The earbuds didn’t confirm the full profile."
                    return
                }
            }
            self.message = "\(context.title(in: sony.multipoint)) profile applied."
        }
    }

    private func current(_ sony: SonyControls) -> SoundContext? {
        guard let output, output == sony.output else { return nil }
        return preferences.resolve(activity(sony), keeping: active) { applications(output) }
    }

    private func activity(_ sony: SonyControls) -> SoundContext? {
        SoundContext.detect(sony.playback, sources: sony.multipoint, localID: SonySource.localAddress, profiles: preferences)
    }

    private func waitUntilReady(_ sony: SonyControls, output: BluetoothOutput, checking: Bool = false) async -> Bool {
        for _ in 0..<60 {
            guard !Task.isCancelled, self.output == output, sony.output == output, !sony.playback.inCall else { return false }
            if !sony.pending && (!checking || !sony.checkingProfile) { return true }
            try? await Task.sleep(for: .milliseconds(100))
        }
        if !Task.isCancelled { message = "The earbuds are busy. Try again." }
        return false
    }
}
