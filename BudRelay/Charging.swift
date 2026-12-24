import Foundation

// A target is a crossing, not a level check on launch. Keep the baseline
// through time in the case. Never substitute a remembered value for either
// current level when deciding to notify.
struct ChargeTargetAlert {
    private var below: Date?
    private var notified = false

    mutating func update(_ reports: BatteryReports, target: Int, at now: Date) -> Bool {
        guard BatteryPreferences.targets.contains(target) else { self = Self(); return false }
        let buds = [reports[.left], reports[.right]].compactMap { $0 }.filter {
            (0..<300).contains(now.timeIntervalSince($0.date)) && $0.battery.level != nil
        }
        for report in buds {
            guard let level = report.battery.level, level < target,
                  level > 0 || report.battery.charging else { continue }
            if !notified || level <= target - 3 {
                below = report.date
                notified = false
            }
        }
        guard !notified, let below, (0...86400).contains(now.timeIntervalSince(below)),
              buds.count == 2, buds.allSatisfy({ ($0.battery.level ?? -1) >= target }) else { return false }
        notified = true
        self.below = nil
        return true
    }
}

// Only real messages from a component advance its session. In particular,
// player state changes and a new reading for the opposite ear don't count.
struct ChargeSession: Codable, Equatable, Identifiable {
    let part: BatteryPart
    let start: Date
    let id: UUID
    private(set) var end: Date
    private(set) var firstLevel: Int?
    private(set) var lastLevel: Int?
    let betweenReadings: Bool
    var finished: Bool
    private var rateStart: Date?
    private var rateLevel: Int?
    private var lastRise: Date?
    private var rises = 0

    var gained: Int? {
        guard let firstLevel, let lastLevel, lastLevel >= firstLevel else { return nil }
        return lastLevel - firstLevel
    }

    init(part: BatteryPart, report: BatteryReport, previous: BatteryReport? = nil) {
        id = UUID()
        self.part = part
        start = previous?.date ?? report.date
        end = report.date
        firstLevel = (previous ?? report).battery.level
        lastLevel = report.battery.level
        betweenReadings = previous != nil
        finished = betweenReadings
        rateStart = report.battery.level == nil ? nil : report.date
        rateLevel = report.battery.level
    }

    mutating func append(_ report: BatteryReport) {
        end = report.date
        finished = !report.battery.charging
        guard let level = report.battery.level else {
            rateStart = nil
            lastRise = nil
            rises = 0
            return
        }
        if firstLevel == nil { firstLevel = level }
        if rateStart == nil {
            rateStart = report.date
            rateLevel = level
        } else if let lastLevel, level > lastLevel {
            rises += 1
            lastRise = report.date
        }
        lastLevel = level
    }

    func minutes(to target: Int, at now: Date) -> Int? {
        guard !finished, let lastLevel, lastLevel < target, let lastRise,
              (0..<300).contains(now.timeIntervalSince(lastRise)),
              let rateStart, let rateLevel, rises >= 2, lastLevel - rateLevel >= 3 else { return nil }
        let elapsed = end.timeIntervalSince(rateStart)
        guard elapsed >= 300 else { return nil }
        let minutes = Double(target - lastLevel) * elapsed / Double(lastLevel - rateLevel) / 60
        return max(1, Int(minutes.rounded(.up)))
    }
}

struct ChargingLog: Codable, Equatable {
    private(set) var sessions: [ChargeSession] = []

    mutating func finish(_ part: BatteryPart) {
        if let index = sessions.lastIndex(where: { $0.part == part && !$0.finished }) {
            sessions[index].finished = true
        }
    }

    mutating func trim(at now: Date) {
        sessions.removeAll { $0.end > now || now.timeIntervalSince($0.start) > 86400 }
        if sessions.count > 300 { sessions.removeFirst(sessions.count - 300) }
    }

    mutating func record(_ report: BatteryReport, part: BatteryPart, beforeGap: BatteryReport?) {
        if let index = sessions.lastIndex(where: { $0.part == part && !$0.finished }) {
            let previous = sessions[index]
            let elapsed = report.date.timeIntervalSince(previous.end)
            guard elapsed > 0 else { return }
            let declined = (report.battery.level ?? 100) < (previous.lastLevel ?? 0)
            if beforeGap == nil && elapsed <= 300 && !declined {
                sessions[index].append(report)
                return
            }
            sessions[index].finished = true
        }
        // For example, the XM6 can report 0x7f throughout a stay in the
        // case. A measured increase across that gap is not a charge rate.
        if let beforeGap, let old = beforeGap.battery.level, let new = report.battery.level,
           new > old, (30...86400).contains(report.date.timeIntervalSince(beforeGap.date)) {
            sessions.append(ChargeSession(part: part, report: report, previous: beforeGap))
        }
        if report.battery.charging { sessions.append(ChargeSession(part: part, report: report)) }
    }
}
