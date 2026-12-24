import Combine
import Foundation

// Pausing affects BudRelay's Mac playback trigger, not Sony's own automatic
// handoffs. Keep the user's opt-in and temporary pause separate.
final class AutomaticSwitching: ObservableObject {
    @Published private(set) var enabled: Bool
    @Published private(set) var pausedUntil: Date?
    @Published private(set) var returnWhenIdle: Bool
    @Published private(set) var returnDelay: Int
    @Published private(set) var preferredSource: String?
    @Published private(set) var stayUntil: Date?
    @Published private(set) var ignoredApps: Set<String>
    var active: Bool { enabled && pausedUntil == nil }
    static let delays = [3, 5, 10, 15, 30, 60]

    private let defaults: UserDefaults
    private var timer: Timer?
    private var stayTimer: Timer?
    private var pairKey: String?
    private static let key = "automaticSwitching"
    private static let pauseKey = "automaticSwitchingPausedUntil"
    private static let returnKey = "returnWhenIdle"
    private static let delayKey = "playbackReturnDelay"
    private static let ignoredKey = "ignoredPlaybackApps"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        enabled = defaults.bool(forKey: Self.key)
        returnWhenIdle = defaults.bool(forKey: Self.returnKey)
        let seconds = defaults.integer(forKey: Self.delayKey)
        returnDelay = Self.delays.contains(seconds) ? seconds : 5
        ignoredApps = Set(defaults.stringArray(forKey: Self.ignoredKey) ?? [])
        if let end = defaults.object(forKey: Self.pauseKey) as? Date {
            if enabled && end > Date() { pause(until: end) } else { resume() }
        }
    }

    func setReturnDelay(_ seconds: Int) {
        guard Self.delays.contains(seconds), seconds != returnDelay else { return }
        returnDelay = seconds
        defaults.set(seconds, forKey: Self.delayKey)
    }

    func selectPair(_ key: String?) {
        guard key != pairKey else { return }
        endStay()
        pairKey = key
        preferredSource = key.flatMap { defaults.string(forKey: "preferredPlayback." + $0) }
    }

    func prefer(_ sourceKey: String?) {
        guard let pairKey, sourceKey != preferredSource else { return }
        preferredSource = sourceKey
        defaults.set(sourceKey, forKey: "preferredPlayback." + pairKey)
    }

    // This hold belongs to the current connection. Leave Sony's own source
    // selection alone and never send a command to reclaim the Mac.
    func stay(until end: Date) {
        guard active, end > Date() else { return }
        stayTimer?.invalidate()
        stayUntil = end
        let timer = Timer(fire: end, interval: 0, repeats: false) { [weak self] _ in self?.endStay() }
        stayTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func endStay() {
        stayTimer?.invalidate()
        stayTimer = nil
        if stayUntil != nil { stayUntil = nil }
    }

    func setReturnWhenIdle(_ value: Bool) {
        returnWhenIdle = value
        defaults.set(value, forKey: Self.returnKey)
    }

    func setIgnored(_ id: String, ignored: Bool) {
        guard !id.isEmpty, ignoredApps.contains(id) != ignored else { return }
        if ignored { ignoredApps.insert(id) } else { ignoredApps.remove(id) }
        defaults.set(ignoredApps.sorted(), forKey: Self.ignoredKey)
    }

    func setEnabled(_ value: Bool) {
        enabled = value
        defaults.set(value, forKey: Self.key)
        if !value { endStay(); resume() }
    }

    func pause(until end: Date) {
        guard enabled, end > Date() else { return }
        endStay()
        timer?.invalidate()
        pausedUntil = end
        defaults.set(end, forKey: Self.pauseKey)
        let timer = Timer(fire: end, interval: 0, repeats: false) { [weak self] _ in self?.resume() }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func resume() {
        timer?.invalidate()
        timer = nil
        pausedUntil = nil
        defaults.removeObject(forKey: Self.pauseKey)
    }

    deinit { timer?.invalidate(); stayTimer?.invalidate() }
}
