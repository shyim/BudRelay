import Carbon.HIToolbox
import Combine
import Foundation

enum PlaybackShortcut: UInt32, CaseIterable, Identifiable {
    case toggle = 1, previous, next, switchSource, noise, transparency, equalizer, reconnect, useMac
    var id: UInt32 { rawValue }

    enum Action: Equatable {
        case media(MediaAction)
        case switchTo(String)
        case mode(ANCMode), preset(UInt8), reconnect, useMac
    }

    func action(playback: SonyPlayback, sources: SonyMultipoint, settings: SonySettings = SonySettings()) -> Action? {
        guard !playback.inCall else { return nil }
        if [.noise, .transparency, .equalizer].contains(self), playback.state == nil { return nil }
        if [.toggle, .previous, .next].contains(self), !playback.enabled { return nil }
        switch self {
        case .reconnect: return .reconnect
        case .useMac: return .useMac
        case .noise: return settings.mode == nil ? nil : .mode(.noiseCancellation)
        case .transparency: return settings.mode == nil ? nil : .mode(.transparency)
        case .equalizer:
            guard let id = settings.preset, settings.presets.count > 1, settings.sound.eqAvailable,
                  let index = settings.presets.firstIndex(where: { $0.id == id }) else { return nil }
            return .preset(settings.presets[(index + 1) % settings.presets.count].id)
        case .toggle: return .media(playback.toggle)
        case .previous: return .media(.previous)
        case .next: return .media(.next)
        case .switchSource: return sources.otherSource.map { .switchTo($0.id) }
        }
    }

    var label: String {
        switch self {
        case .toggle: "Play or pause"
        case .previous: "Previous track"
        case .next: "Next track"
        case .switchSource: "Switch playback device"
        case .noise: "Noise cancellation"
        case .transparency: "Transparency"
        case .equalizer: "Next EQ preset"
        case .reconnect: "Reconnect earbuds"
        case .useMac: "Use This Mac"
        }
    }

    var key: String {
        switch self {
        case .toggle: "Space"
        case .previous: "←"
        case .next: "→"
        case .switchSource: "↑"
        case .noise: "N"
        case .transparency: "T"
        case .equalizer: "E"
        case .reconnect: "R"
        case .useMac: "M"
        }
    }

    static let keys = ["Space", "←", "→", "↑", "↓"] + (65...90).map { String(Unicode.Scalar($0)!) }
    static let codes = [kVK_Space, kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow,
        kVK_ANSI_A, kVK_ANSI_B, kVK_ANSI_C, kVK_ANSI_D, kVK_ANSI_E, kVK_ANSI_F, kVK_ANSI_G,
        kVK_ANSI_H, kVK_ANSI_I, kVK_ANSI_J, kVK_ANSI_K, kVK_ANSI_L, kVK_ANSI_M, kVK_ANSI_N,
        kVK_ANSI_O, kVK_ANSI_P, kVK_ANSI_Q, kVK_ANSI_R, kVK_ANSI_S, kVK_ANSI_T, kVK_ANSI_U,
        kVK_ANSI_V, kVK_ANSI_W, kVK_ANSI_X, kVK_ANSI_Y, kVK_ANSI_Z]
    static func code(_ key: String) -> Int? { keys.firstIndex(of: key).map { codes[$0] } }
    var code: Int { Self.code(key)! }
}

enum ShortcutModifiers: String, CaseIterable {
    case option = "⌃⌥⌘", shift = "⌃⇧⌘"
    var mask: UInt32 { UInt32(controlKey | cmdKey | (self == .option ? optionKey : shiftKey)) }
    var label: String { self == .option ? "Control–Option–Command" : "Control–Shift–Command" }
}

// Register only the chosen combinations. Carbon sends a release once per
// physical press, so holding a key can't repeatedly skip or switch devices.
private final class ShortcutRegistration {
    private var keys: [EventHotKeyRef] = []
    private var handler: EventHandlerRef?
    private let perform: (PlaybackShortcut) -> Void
    private static let signature: OSType = 0x4244524C // BDRL

    init(perform: @escaping (PlaybackShortcut) -> Void) {
        self.perform = perform
    }

    func register(_ modifiers: ShortcutModifiers, bindings: [PlaybackShortcut: String]) -> String? {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))
        let target = GetApplicationEventTarget()
        let status = InstallEventHandler(target, { _, event, context in
            var id = EventHotKeyID()
            guard let context, let event,
                  GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                    nil, MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr,
                  id.signature == ShortcutRegistration.signature,
                  let shortcut = PlaybackShortcut(rawValue: id.id) else { return OSStatus(eventNotHandledErr) }
            let registration = Unmanaged<ShortcutRegistration>.fromOpaque(context).takeUnretainedValue()
            registration.perform(shortcut)
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard status == noErr else { return "Couldn’t start keyboard shortcuts. Try again." }
        for shortcut in PlaybackShortcut.allCases {
            guard let choice = bindings[shortcut], let code = PlaybackShortcut.code(choice) else { continue }
            var key: EventHotKeyRef?
            let id = EventHotKeyID(signature: Self.signature, id: shortcut.id)
            guard RegisterEventHotKey(UInt32(code), modifiers.mask, id, target,
                                      OptionBits(kEventHotKeyExclusive), &key) == noErr, let key else {
                return "\(modifiers.rawValue)\(choice) is unavailable. Choose another key."
            }
            keys.append(key)
        }
        return nil
    }

    deinit {
        for key in keys { UnregisterEventHotKey(key) }
        if let handler { RemoveEventHandler(handler) }
    }
}

@MainActor
final class GlobalShortcuts: ObservableObject {
    @Published private(set) var enabled: Bool
    @Published private(set) var modifiers: ShortcutModifiers
    @Published private(set) var connected = false
    @Published private(set) var choices: [String: String]
    private var savedPair = false
    @Published private(set) var error: String?
    var onPress: ((PlaybackShortcut) -> Void)?
    private var registration: ShortcutRegistration?
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        choices = defaults.dictionary(forKey: "shortcutAssignments") as? [String: String] ?? [:]
        enabled = defaults.bool(forKey: "globalShortcuts")
        modifiers = defaults.string(forKey: "shortcutModifiers").flatMap(ShortcutModifiers.init) ?? .option
    }

    func setEnabled(_ value: Bool) {
        enabled = value
        defaults.set(value, forKey: "globalShortcuts")
        update()
    }

    func setConnected(_ value: Bool, savedPair: Bool = false) {
        guard value != connected || savedPair != self.savedPair else { return }
        connected = value
        self.savedPair = savedPair
        update()
    }

    func key(_ shortcut: PlaybackShortcut) -> String {
        choices[String(shortcut.id)] ?? (shortcut == .useMac ? "" : shortcut.key)
    }

    func assign(_ key: String, to shortcut: PlaybackShortcut) {
        guard key.isEmpty || PlaybackShortcut.code(key) != nil else { return }
        choices[String(shortcut.id)] = key
        defaults.set(choices, forKey: "shortcutAssignments")
        update()
    }

    func reset() {
        choices = [:]
        defaults.removeObject(forKey: "shortcutAssignments")
        update()
    }

    var bindings: [PlaybackShortcut: String] {
        var result = [PlaybackShortcut: String]()
        for shortcut in PlaybackShortcut.allCases where connected || (savedPair && (shortcut == .reconnect || shortcut == .useMac)) {
            let key = key(shortcut)
            if PlaybackShortcut.code(key) != nil { result[shortcut] = key }
        }
        return result
    }

    func setModifiers(_ value: ShortcutModifiers) {
        modifiers = value
        defaults.set(value.rawValue, forKey: "shortcutModifiers")
        update()
    }

    func update() {
        registration = nil
        error = nil
        guard enabled else { return }
        var taken = Set<String>()
        for shortcut in PlaybackShortcut.allCases {
            let name = key(shortcut)
            if !name.isEmpty && !taken.insert(name).inserted {
                error = "Choose a different key for \(shortcut.label.lowercased())."
                return
            }
        }
        guard !bindings.isEmpty else { return }
        let group = ShortcutRegistration { [weak self] shortcut in self?.onPress?(shortcut) }
        error = group.register(modifiers, bindings: bindings)
        // On a conflict, dropping the group also releases any earlier keys.
        if error == nil { registration = group }
    }
}
