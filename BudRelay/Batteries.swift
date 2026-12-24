import Foundation

struct Battery: Codable, Equatable {
    let level: Int?
    let charging: Bool

    init(_ percent: UInt8 = 0xff, charging: Bool = false) {
        level = percent <= 100 ? Int(percent) : nil
        self.charging = charging && percent <= 100
    }

    init(fastPair byte: UInt8) {
        // The status bit is independent of the seven level bits. Only
        // 127 means unknown. Values 101...126 are reserved, even with bit 7.
        let value = byte & 0x7f
        level = value <= 100 ? Int(value) : nil
        charging = byte & 0x80 != 0 && (level != nil || value == 127)
    }

    var description: String {
        guard let level else { return charging ? "charging, level unavailable" : "unavailable" }
        return "\(level) percent" + (charging ? ", charging" : "")
    }
}

struct Batteries: Codable, Equatable {
    var left = Battery()
    var right = Battery()
    var chargingCase = Battery()
    // Optional for backward compatibility with existing per-earbud history.
    var headphones: Battery?

    var description: String {
        if let headphones { return "Headphones \(headphones.description)" }
        return "Left \(left.description), right \(right.description), case \(chargingCase.description)"
    }

    static func fastPair(_ bytes: [UInt8]) -> Self? {
        guard bytes.count == 3 else { return nil }
        return Self(left: Battery(fastPair: bytes[0]), right: Battery(fastPair: bytes[1]),
                    chargingCase: Battery(fastPair: bytes[2]))
    }
}

typealias BatteryReports = [BatteryPart: BatteryReport]

struct BatteryReport: Codable, Equatable {
    struct LastLevel: Codable, Equatable {
        let value: Int
        let date: Date
    }
    let battery: Battery
    let date: Date
    var previousLevel: LastLevel?

    init?(_ battery: Battery, at date: Date) {
        guard battery.level != nil || battery.charging else { return nil }
        self.battery = battery
        self.date = date
    }

    func isRecent(at now: Date) -> Bool {
        (0...86400).contains(now.timeIntervalSince(date))
    }

    var knownLevel: LastLevel? {
        battery.level.map { LastLevel(value: $0, date: date) } ?? previousLevel
    }
}

// Previous readings are for display only. Never fill a gap in a live
// snapshot with an old percentage or use it to infer a charging state.
struct BatteryStatus {
    let live: Batteries
    var previous: BatteryReports = [:]

    var charging: String? {
        if let headphones = live.headphones { return headphones.charging ? "Headphones charging" : nil }
        return switch (live.left.charging, live.right.charging, live.chargingCase.charging) {
        case (true, true, true): "Both earbuds and case charging"
        case (true, true, false): "Both earbuds charging"
        case (true, false, true): "Left earbud and case charging"
        case (false, true, true): "Right earbud and case charging"
        case (true, false, false): "Left earbud charging"
        case (false, true, false): "Right earbud charging"
        case (false, false, true): "Case charging"
        default: nil
        }
    }

    func lastReadings(at now: Date) -> [String] {
        let single = live.headphones != nil || (live == Batteries() && previous[.headphones] != nil)
        return (single ? [.headphones] : BatteryPart.earbuds).compactMap { part in
            let current = part.reading(in: live)
            guard current.level == nil, let report = previous[part], report.isRecent(at: now) else { return nil }
            let today = Calendar.current.isDate(now, inSameDayAs: report.date)
            let time = report.date.formatted(date: today ? .omitted : .abbreviated, time: .shortened)
            guard let level = report.battery.level else {
                if !current.charging { return "\(part.rawValue) was charging · \(time)" }
                guard let prior = report.previousLevel, (0...86400).contains(now.timeIntervalSince(prior.date)) else { return nil }
                let sameDay = Calendar.current.isDate(now, inSameDayAs: prior.date)
                let stamp = prior.date.formatted(date: sameDay ? .omitted : .abbreviated, time: .shortened)
                return "\(part.rawValue) last reported \(prior.value)% · \(stamp)"
            }
            let state = report.battery.charging && !current.charging ? "was charging at" : "last reported"
            return "\(part.rawValue) \(state) \(level)% · \(time)"
        }
    }

    func description(at now: Date) -> String {
        let summary = live == Batteries() && previous[.headphones] != nil ? "Headphone battery unavailable" : live.description
        return ([summary] + lastReadings(at: now)).joined(separator: ". ")
    }
}

// Only use a case-open advertisement as a hint to refresh a paired device.
// Nearby advertisements are neither authenticated nor a stable device ID.
struct BatteryAdvertisement: Equatable {
    let batteries: Batteries
    let show: Bool

    init?(_ data: Data) {
        let bytes = Array(data)
        guard bytes.count >= 7, bytes[0] == 0, [0, 2].contains(bytes[1] & 0xf) else { return nil }
        var offset = 1
        var result: (Batteries, Bool)?
        while offset < bytes.count {
            let length = Int(bytes[offset] >> 4)
            let type = bytes[offset] & 0xf
            offset += 1
            guard length > 0, offset + length <= bytes.count else { return nil }
            if type == 3 || type == 4 {
                guard result == nil, let values = Batteries.fastPair(Array(bytes[offset..<offset + length]))
                else { return nil }
                result = (values, type == 3)
            }
            offset += length
        }
        guard let result else { return nil }
        (batteries, show) = result
    }
}

struct BatteryPreferences: Equatable {
    static let levels = [5, 10, 15, 20, 25, 30, 40, 50]
    static let differences = [5, 10, 15, 20]
    let showMenu: Bool
    let buds: Int
    let chargingCase: Int
    let difference: Int
    let chargeTarget: Int
    static let targets = [80, 100]
    var monitor: Bool { showMenu || buds > 0 || chargingCase > 0 || difference > 0 || chargeTarget > 0 }

    init(_ defaults: UserDefaults = .standard) {
        func number(_ key: String, options: [Int], fallback: Int) -> Int {
            guard let value = defaults.object(forKey: key) as? Int, options.contains(value) else { return fallback }
            return value
        }
        let enabled = defaults.object(forKey: "lowBatteryAlerts") as? Bool ?? true
        showMenu = defaults.bool(forKey: "menuBattery") &&
            (defaults.object(forKey: "showMenuExtra") as? Bool ?? true)
        buds = enabled ? number("earbudWarningLevel", options: Self.levels, fallback: 20) : 0
        chargingCase = enabled ? number("caseWarningLevel", options: [0] + Self.levels, fallback: 20) : 0
        difference = number("unevenDrainPoints", options: Self.differences, fallback: 0)
        chargeTarget = number("earbudChargeTarget", options: Self.targets, fallback: 0)
    }
}

extension Batteries {
    var menuLevel: Int? { headphones?.level ?? [left.level, right.level].compactMap { $0 }.min() }
    var isCharging: Bool { headphones?.charging == true || left.charging || right.charging || chargingCase.charging }
}

struct LowBatteryAlerts {
    typealias Part = BatteryPart
    private var warned = Set<Part>()

    // Preserve each latch through missing readings and small fluctuations.
    mutating func update(_ batteries: Batteries, buds: Int = 20, chargingCase: Int = 20) -> [Part] {
        var alerts: [Part] = []
        for part in Part.allCases {
            let threshold = part == .chargingCase ? chargingCase : buds
            guard threshold > 0 else { warned.remove(part); continue }
            let battery = part.reading(in: batteries)
            guard let level = battery.level else { continue }
            if level > threshold + 5 { warned.remove(part) }
            if level <= threshold && !battery.charging && warned.insert(part).inserted {
                alerts.append(part)
            }
        }
        return alerts
    }
}

// Compare percentage points lost, never the absolute gap. A pause, a lost
// side or a recharge breaks the interval. Require a second sustained reading.
struct UnevenDrain {
    struct Warning: Equatable {
        let faster: BatteryPart
        let points: Int
    }
    private var first: BatterySample?
    private var last: BatterySample?
    private var pending: (BatteryPart, Date)?
    private var warned = false

    mutating func update(_ sample: BatterySample, threshold: Int) -> Warning? {
        let values = sample.values
        guard threshold > 0, sample.listening, !values.left.charging, !values.right.charging,
              let left = values.left.level, let right = values.right.level else {
            first = nil
            last = nil
            pending = nil
            if values.left.charging || values.right.charging { warned = false }
            return nil
        }
        defer { last = sample }
        guard let last, let first, last.session == sample.session,
              (0...300).contains(sample.date.timeIntervalSince(last.date)),
              let a = last.values.left.level, let b = last.values.right.level,
              a >= left, b >= right, let startL = first.values.left.level, let startR = first.values.right.level else {
            self.first = sample
            pending = nil
            return nil
        }
        let difference = (startL - left) - (startR - right)
        guard !warned, sample.date.timeIntervalSince(first.date) >= 600,
              abs(difference) >= threshold else { pending = nil; return nil }
        let side: BatteryPart = difference > 0 ? .left : .right
        guard let pending, pending.0 == side else { pending = (side, sample.date); return nil }
        guard sample.date.timeIntervalSince(pending.1) >= 60 else { return nil }
        warned = true
        return Warning(faster: side, points: abs(difference))
    }
}
