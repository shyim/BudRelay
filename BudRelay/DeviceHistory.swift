import Foundation
import Combine
import CryptoKit

enum BatteryPart: String, CaseIterable, Codable {
    case left = "Left", right = "Right", chargingCase = "Case", headphones = "Headphones"
    static let earbuds: [Self] = [.left, .right, .chargingCase]

    func reading(in batteries: Batteries) -> Battery {
        switch self {
        case .left: batteries.left
        case .right: batteries.right
        case .chargingCase: batteries.chargingCase
        case .headphones: batteries.headphones ?? Battery()
        }
    }
}

struct BatterySample: Codable, Equatable {
    let date: Date
    let values: Batteries
    let listening: Bool
    var session: Date? = nil
}

// Opt-in daily totals for matched listening intervals only. Persist no
// individual readings, timestamps of sessions, audio sources or app names.
struct DrainTrend: Codable, Equatable {
    struct Totals: Codable, Equatable {
        var seconds: TimeInterval = 0
        var left = 0
        var right = 0

        var rates: (left: Double, right: Double)? {
            guard seconds >= 1800, left >= 3, right >= 3 else { return nil }
            return (Double(left) * 3600 / seconds, Double(right) * 3600 / seconds)
        }
    }

    private(set) var days = [Date: Totals]()

    mutating func trim(at now: Date, calendar: Calendar = .current) {
        let today = calendar.startOfDay(for: now)
        guard let start = calendar.date(byAdding: .day, value: -29, to: today) else { return }
        days = days.filter { (start...today).contains($0.key) }
    }

    mutating func record(from a: BatterySample?, to b: BatterySample, calendar: Calendar = .current) {
        trim(at: b.date, calendar: calendar)
        guard let a, a.listening, b.listening, a.session == b.session,
              calendar.isDate(a.date, inSameDayAs: b.date) else { return }
        let elapsed = b.date.timeIntervalSince(a.date)
        var left = ListeningStats.Side(), right = ListeningStats.Side()
        guard elapsed > 0, elapsed <= 300, left.include(a.values.left, b.values.left, elapsed: elapsed),
              right.include(a.values.right, b.values.right, elapsed: elapsed) else { return }
        let day = calendar.startOfDay(for: b.date)
        var total = days[day] ?? Totals()
        total.seconds += elapsed
        total.left += left.drop
        total.right += right.drop
        days[day] = total
    }

    func comparison(at now: Date, calendar: Calendar = .current) -> (recent: Totals, earlier: Totals) {
        var recent = Totals(), earlier = Totals()
        let today = calendar.startOfDay(for: now)
        for (day, totals) in days {
            guard let age = calendar.dateComponents([.day], from: day, to: today).day,
                  (0..<30).contains(age) else { continue }
            if age < 7 {
                recent.seconds += totals.seconds
                recent.left += totals.left
                recent.right += totals.right
            } else {
                earlier.seconds += totals.seconds
                earlier.left += totals.left
                earlier.right += totals.right
            }
        }
        return (recent, earlier)
    }
}

struct EarbudProfile: Codable {
    var name = ""
    var connectedAt: Date?
    var model: String?
    var firmware: String?
    var genericHeadset: Bool?

    var samples: [BatterySample] = []
    // Playback samples can repeat a previous battery value. Only actual
    // battery messages can advance each part's "last reported" time.
    var lastReports: BatteryReports?
    var charging: ChargingLog?
    var drainTrend: DrainTrend?

    var singleBattery: Bool {
        genericHeadset == true || model.flatMap(SonyAdapter.Model.init(reported:))?.headphones == true ||
            lastReports?[.headphones] != nil
    }

    var hasReadings: Bool {
        !samples.isEmpty || lastReports?.isEmpty == false || charging?.sessions.isEmpty == false ||
            drainTrend?.days.isEmpty == false
    }

    mutating func clearReadings() {
        samples = []
        lastReports = nil
        charging = nil
    }

    mutating func trim(at now: Date) {
        drainTrend?.trim(at: now)
        samples.removeAll { $0.date > now || now.timeIntervalSince($0.date) > 86400 }
        lastReports = lastReports?.filter { $0.value.isRecent(at: now) }
        for part in BatteryPart.allCases {
            if let old = lastReports?[part]?.previousLevel, !(0...86400).contains(now.timeIntervalSince(old.date)) {
                lastReports?[part]?.previousLevel = nil
            }
        }
        charging?.trim(at: now)
    }

    mutating func record(_ sample: BatterySample) {
        guard sample.values != Batteries() else { return }
        trim(at: sample.date)
        if let last = samples.last, sample.session == last.session, sample.date.timeIntervalSince(last.date) < 60 {
            guard last.values != sample.values || last.listening != sample.listening else { return }
            if sample.date == last.date || (sample.listening == last.listening &&
                (sample.values.left.level == nil) == (last.values.left.level == nil) &&
                (sample.values.right.level == nil) == (last.values.right.level == nil) &&
                (sample.values.headphones == nil) == (last.values.headphones == nil) &&
                sample.values.headphones?.charging == last.values.headphones?.charging &&
                sample.values.left.charging == last.values.left.charging &&
                sample.values.right.charging == last.values.right.charging &&
                sample.values.chargingCase.charging == last.values.chargingCase.charging) {
                samples.removeLast()
            }
        }
        samples.append(sample)
        if samples.count > 1500 { samples.removeFirst(samples.count - 1500) }
    }

    // Never extrapolate across a pause, recharge, route change or missing reading.
    // Estimate each bud separately and stop at the first one expected to run out.
    func remainingMinutes(at now: Date) -> Int? {
        guard let last = samples.last, (0...300).contains(now.timeIntervalSince(last.date)),
              let connectedAt else { return nil }
        var estimates = [Int]()
        for part in [BatteryPart.left, .right] {
            guard let current = part.reading(in: last.values).level else { return nil }
            var start = last.date
            var highest = current
            for sample in samples.reversed() {
                let battery = part.reading(in: sample.values)
                guard sample.listening, sample.date >= connectedAt, !battery.charging,
                      let level = battery.level, level >= highest,
                      start.timeIntervalSince(sample.date) <= 300,
                      last.date.timeIntervalSince(sample.date) <= 3600 else { break }
                highest = level
                start = sample.date
            }
            let elapsed = last.date.timeIntervalSince(start)
            let drop = highest - current
            guard elapsed >= 600, drop >= 2 else { return nil }
            estimates.append(Int((Double(current) * elapsed / Double(drop) / 60).rounded()))
        }
        return estimates.min()
    }
}

// One profile per native output. Only the selected pair has a live session.
// Session samples are saved across launches only if the user opts in.
@MainActor
final class DeviceHistory: ObservableObject {
    @Published private(set) var profile = EarbudProfile()
    @Published private(set) var keepHistory: Bool
    @Published private(set) var key: String?
    private let defaults: UserDefaults
    private var clearedAt: Date?
    private var missing = Set<BatteryPart>()
    private var previousTrendSample: BatterySample?
    private static let lastKey = "recentEarbudProfile"
    private static let keepKey = "keepEarbudHistory"
    private static let indexKey = "earbudProfiles"

    init(defaults: UserDefaults = .standard, now: Date = Date()) {
        self.defaults = defaults
        keepHistory = defaults.bool(forKey: Self.keepKey)
        for id in defaults.stringArray(forKey: Self.indexKey) ?? [] where id.hasPrefix("earbuds.") {
            guard var other = read(id) else { continue }
            other.trim(at: now)
            if !keepHistory { other.clearReadings() }
            defaults.set(try? JSONEncoder().encode(other), forKey: id)
        }
        if let previous = defaults.string(forKey: Self.lastKey) { load(previous, now: now) }
    }

    nonisolated static func identifier(_ uid: String) -> String {
        "earbuds." + Data(SHA256.hash(data: Data(uid.utf8))).base64EncodedString()
    }

    func connected(_ output: BluetoothOutput, at now: Date = Date()) {
        guard !output.isLDAC else { return }
        previousTrendSample = nil
        let id = Self.identifier(output.uid)
        if id != key {
            load(id, now: now)
            defaults.set(id, forKey: Self.lastKey)
            var keys = defaults.stringArray(forKey: Self.indexKey) ?? []
            if !keys.contains(id) { keys.append(id); defaults.set(keys, forKey: Self.indexKey) }
        }
        profile.trim(at: now)
        missing = Set(BatteryPart.allCases)
        for part in BatteryPart.allCases { profile.charging?.finish(part) }
        profile.genericHeadset = output.isGenericHeadset
        profile.connectedAt = now
        save()
    }

    func title(for output: BluetoothOutput) -> String {
        guard output.isLDAC || key == Self.identifier(output.uid) else { return output.displayName }
        if !profile.name.isEmpty { return profile.name }
        return output.isLDAC ? (profile.model ?? output.displayName) : output.displayName
    }

    func rename(_ text: String) {
        let clean = text.components(separatedBy: .controlCharacters).joined().trimmingCharacters(in: .whitespacesAndNewlines)
        profile.name = String(clean.prefix(32))
        save()
    }

    func record(_ values: Batteries, listening: Bool, at now: Date = Date()) {
        guard key != nil, values != Batteries() else { previousTrendSample = nil; return }
        var next = profile
        let sample = BatterySample(date: now, values: values, listening: listening, session: profile.connectedAt)
        next.record(sample)
        if next.drainTrend != nil {
            next.drainTrend?.record(from: previousTrendSample, to: sample)
            previousTrendSample = sample
        }
        let trendChanged = next.drainTrend != profile.drainTrend
        guard trendChanged || next.samples != profile.samples else { return }
        profile = next
        if keepHistory || trendChanged { save() }
    }

    func setDrainTrend(_ enabled: Bool) {
        guard key != nil, enabled != (profile.drainTrend != nil) else { return }
        previousTrendSample = nil
        profile.drainTrend = enabled ? DrainTrend() : nil
        save()
    }

    func remember(_ reports: BatteryReports, for output: BluetoothOutput, disconnected: Set<BatteryPart> = []) {
        guard key == Self.identifier(output.uid) else { return }
        var next = profile
        for part in disconnected where reports[part] == nil {
            missing.insert(part)
            next.charging?.finish(part)
        }
        // A case-only update also contains the unchanged left and right
        // readings. Don't restore those after the user cleared history.
        var updated = profile.lastReports ?? [:]
        // A more specific service may replace a provisional single reading.
        // Keep historical samples, but never mix the two live layouts.
        if !reports.isEmpty, (reports[.headphones] != nil) != (updated[.headphones] != nil) {
            updated.removeAll()
        }
        var log = next.charging ?? ChargingLog()
        for (part, report) in reports where report.date > (clearedAt ?? .distantPast) {
            let prior = updated[part]
            guard report.date > (prior?.date ?? .distantPast) else { continue }
            let gap = missing.remove(part) != nil
            if !output.isGenericHeadset { log.record(report, part: part, beforeGap: gap ? prior : nil) }
            updated[part] = report
            if report.battery.level == nil { updated[part]?.previousLevel = prior?.knownLevel }
        }
        if let latest = updated.values.map(\.date).max() { log.trim(at: latest) }
        guard updated != (profile.lastReports ?? [:]) || log != (profile.charging ?? ChargingLog()) else { return }
        next.lastReports = updated
        next.charging = log
        profile = next
        if keepHistory { save() }
    }

    func reports(for output: BluetoothOutput) -> BatteryReports {
        key == Self.identifier(output.uid) ? profile.lastReports ?? [:] : [:]
    }

    func updateModel(_ model: SonyAdapter.Model) {
        guard profile.model != model.rawValue else { return }
        profile.model = model.rawValue
        save()
    }

    func updateFirmware(_ version: String) {
        guard version != profile.firmware else { return }
        profile.firmware = version
        save()
    }

    func setKeepHistory(_ value: Bool) {
        keepHistory = value
        defaults.set(value, forKey: Self.keepKey)
        if !value {
            for id in defaults.stringArray(forKey: Self.indexKey) ?? [] where id.hasPrefix("earbuds.") {
                guard var other = read(id) else { continue }
                other.clearReadings()
                defaults.set(try? JSONEncoder().encode(other), forKey: id)
            }
        }
        save()
    }

    func clearSamples(at now: Date = Date()) {
        clearedAt = now
        missing.removeAll()
        previousTrendSample = nil
        if profile.drainTrend != nil { profile.drainTrend = DrainTrend() }
        profile.clearReadings()
        save()
    }

    private func read(_ id: String) -> EarbudProfile? {
        guard let data = defaults.data(forKey: id) else { return nil }
        return try? JSONDecoder().decode(EarbudProfile.self, from: data)
    }

    private func load(_ id: String, now: Date) {
        key = id
        clearedAt = nil
        profile = read(id) ?? EarbudProfile()
        profile.trim(at: now)
        if !keepHistory { profile.clearReadings() }
        save()
    }

    private func save() {
        guard let key else { return }
        var copy = profile
        if !keepHistory { copy.clearReadings() }
        defaults.set(try? JSONEncoder().encode(copy), forKey: key)
    }
}

// Use only short intervals with confirmed playback on the same connection.
// Keep the two sides independent so single-bud use doesn't dilute either rate.
struct ListeningStats {
    struct Side {
        var seconds: TimeInterval = 0
        var drop = 0
        var rate: Double? {
            guard seconds >= 600, drop >= 2 else { return nil }
            return Double(drop) * 3600 / seconds
        }

        mutating func include(_ a: Battery, _ b: Battery, elapsed: TimeInterval) -> Bool {
            guard !a.charging, !b.charging, let first = a.level, let last = b.level, first >= last else { return false }
            seconds += elapsed
            drop += first - last
            return true
        }
    }

    private(set) var left = Side()
    private(set) var right = Side()
    private(set) var seconds: TimeInterval = 0
    private(set) var sessions = 0
    private(set) var together: TimeInterval = 0
    private(set) var sharedLeftDrop = 0
    private(set) var sharedRightDrop = 0

    init(_ samples: [BatterySample], at now: Date) {
        var continuing = false
        for (a, b) in zip(samples, samples.dropFirst()) {
            let elapsed = b.date.timeIntervalSince(a.date)
            guard a.session == b.session, a.listening, b.listening,
                  a.date >= now.addingTimeInterval(-86400), b.date <= now,
                  elapsed > 0, elapsed <= 300 else { continuing = false; continue }
            let priorLeft = left.drop
            let priorRight = right.drop
            let l = left.include(a.values.left, b.values.left, elapsed: elapsed)
            let r = right.include(a.values.right, b.values.right, elapsed: elapsed)
            if l || r {
                if !continuing { sessions += 1 }
                seconds += elapsed
                if l && r {
                    together += elapsed
                    sharedLeftDrop += left.drop - priorLeft
                    sharedRightDrop += right.drop - priorRight
                }
            }
            continuing = l || r
        }
    }
}
