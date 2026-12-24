import Foundation

@MainActor
func testReliability() {
    let date = Date(timeIntervalSince1970: 1_700_000_000)
    var beat = UIHeartbeat()
    guard case .ping(let initial) = beat.tick(at: 0, date: date) else { preconditionFailure() }
    for i in 1...3 { precondition(beat.tick(at: Double(i), date: date) == .wait) }
    precondition(beat.tick(at: 4, date: date) == .stalled(date))
    precondition(beat.tick(at: 5, date: date) == .wait)
    precondition(beat.reply(initial + 1, at: 5) == nil)
    let incident = beat.reply(initial, at: 6.3)!
    precondition(incident.seconds == 6 && incident.start == date)
    guard case .ping(let beforeNap) = beat.tick(at: 7, date: date),
          case .ping(let afterNap) = beat.tick(at: 75, date: date) else { preconditionFailure() }
    precondition(beforeNap != afterNap && beat.reply(beforeNap, at: 75) == nil)
    beat.reset()
    precondition(beat.reply(afterNap, at: 80) == nil)
    guard case .ping(let fresh) = beat.tick(at: 1000, date: date) else { preconditionFailure() }
    precondition(beat.reply(fresh, at: 1000.1) == nil)

    let domain = "BudRelay.reliability." + UUID().uuidString
    let defaults = UserDefaults(suiteName: domain)!
    defer { defaults.removePersistentDomain(forName: domain) }
    defaults.set(date, forKey: ResponsivenessMonitor.marker)
    let history = ConnectionHistory(defaults: defaults, now: date.addingTimeInterval(100))
    precondition(history.entries.map(\.event) == [.interrupted])
    precondition(defaults.object(forKey: ResponsivenessMonitor.marker) == nil)
    let now = date.addingTimeInterval(120)
    history.record(.writeTimeout, at: now)
    history.recordStall(start: date.addingTimeInterval(114), seconds: incident.seconds, now: now)
    let restored = ConnectionHistory(defaults: defaults, now: now)
    precondition(restored.entries.map(\.event) == [.writeTimeout, .stalled, .interrupted])
    precondition(restored.entries[1].title.contains("6 s") && restored.entries.allSatisfy { $0.event.help != nil })
    restored.clear()
    defaults.set(date, forKey: ResponsivenessMonitor.marker)
    precondition(ConnectionHistory(defaults: defaults, now: date.addingTimeInterval(86400)).entries.isEmpty)

    var activity = MacPlaybackActivity()
    precondition(!activity.sample(outputIdle: true) && activity.sample(outputIdle: true))
    precondition(!activity.sample(outputIdle: nil) && !activity.sample(outputIdle: true))
    precondition(!activity.sample(outputIdle: false))

    // Alternate case loss, late radio, wake, manual output changes and
    // duplicate route events. Only a verified fallback may be recovered.
    var policy = RouteRecovery()
    for i in 0..<1000 {
        let now = Double(i * 20)
        let speaker = UInt32(10 + i)
        policy.selected()
        if i.isMultiple(of: 2) { policy.woke(at: now) }
        policy.lost(current: nil, builtIn: false, stillAvailable: false, now: now + 0.2)
        policy.lost(current: speaker, builtIn: true, stillAvailable: false, now: now + 1)
        policy.lost(current: speaker, builtIn: true, stillAvailable: true, now: now + 3)
        for flag in 0...4 {
            let allowed = policy.permits(speaker, automatic: true, bluetooth: flag != 1,
                                         ldac: flag == 2, sleeping: flag == 3, busy: flag == 4)
            precondition(allowed == (flag == 0))
        }
        policy.lost(current: speaker + 1, builtIn: i.isMultiple(of: 3), stillAvailable: false, now: now + 4)
        policy.lost(current: speaker, builtIn: true, stillAvailable: true, now: now + 5)
        precondition(!policy.armed)
    }
    print("Heartbeat, stall history, local audio activity and 1,000 route recovery cycles passed")
    testDrainTrend(defaults: defaults)
}

@MainActor
private func testDrainTrend(defaults: UserDefaults) {
    let calendar = Calendar.current
    let today = calendar.startOfDay(for: Date())
    let start = today.addingTimeInterval(3600)
    func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: start)! }
    let output = BluetoothOutput(id: 1, uid: "test-pair", name: "WF-1000XM6")
    let other = BluetoothOutput(id: 2, uid: "other-pair", name: "WF-1000XM6")
    let history = DeviceHistory(defaults: defaults, now: day(-32))
    func record(_ date: Date, left: UInt8 = 90, right: UInt8 = 90, charging: Bool = false,
                listening: Bool = true) {
        history.record(Batteries(left: Battery(left, charging: charging), right: Battery(right)),
                       listening: listening, at: date)
    }
    func session(_ date: Date, step: Int) {
        history.connected(output, at: date)
        for i in 0...6 {
            record(date.addingTimeInterval(Double(i) * 300), left: UInt8(90 - i * step), right: UInt8(90 - i))
        }
    }
    session(day(-32), step: 1)
    precondition(history.profile.drainTrend == nil && !history.keepHistory)
    history.setDrainTrend(true)
    session(day(-31), step: 1)
    session(day(-7), step: 2)
    session(day(-6), step: 1)
    session(start, step: 2)
    let after = start.addingTimeInterval(3600)
    // Skip gaps, single-bud use, charging, pauses, rising levels and reconnects.
    record(after)
    record(after.addingTimeInterval(5), left: 255)
    record(after.addingTimeInterval(10), charging: true)
    record(after.addingTimeInterval(12), listening: false)
    record(after.addingTimeInterval(15))
    record(after.addingTimeInterval(20), left: 95)
    history.connected(output, at: after.addingTimeInterval(22))
    record(after.addingTimeInterval(25))
    let loaded = DeviceHistory(defaults: defaults, now: after.addingTimeInterval(30))
    let trend = loaded.profile.drainTrend!
    let comparison = trend.comparison(at: after)
    precondition(trend.days.count == 3 && loaded.profile.samples.isEmpty)
    precondition(comparison.earlier.seconds == 1800 && comparison.earlier.rates?.left == 24)
    precondition(comparison.recent.seconds == 3600 && comparison.recent.rates?.left == 18)
    precondition(comparison.recent.rates?.right == 12)
    loaded.connected(other, at: after)
    precondition(loaded.profile.drainTrend == nil)
    loaded.connected(output, at: after)
    loaded.clearSamples(at: after)
    precondition(loaded.profile.drainTrend?.days.isEmpty == true && !loaded.profile.hasReadings)
    loaded.setDrainTrend(false)
    precondition(DeviceHistory(defaults: defaults, now: after).profile.drainTrend == nil)
    print("30-day battery comparisons, day boundaries, retention and per-pair opt-in passed")
}
