import Foundation

@MainActor
func testChargingReports() {
    let domain = "BudRelay.charging." + UUID().uuidString
    let defaults = UserDefaults(suiteName: domain)!
    defer { defaults.removePersistentDomain(forName: domain) }
    let pair = BluetoothOutput(id: 1, uid: "first", name: "WF-1000XM6")
    let other = BluetoothOutput(id: 2, uid: "second", name: pair.name)
    let start = Date(timeIntervalSince1970: 1_000_000)
    func at(_ seconds: Double) -> Date { start.addingTimeInterval(seconds) }
    let history = DeviceHistory(defaults: defaults, now: start)
    history.connected(pair, at: start)
    var state = SonySettings()
    state.expectConnections(true)
    func receive(_ packet: [UInt8], _ seconds: Double) {
        precondition(state.update(packet, at: at(seconds)))
        history.remember(state.batteryReports, for: pair)
    }
    func status() -> BatteryStatus {
        BatteryStatus(live: state.batteries, previous: history.reports(for: pair))
    }

    // Replay a left bud going into the open case. The remaining bud's
    // repeated replies must never turn the placeholder into a 0% reading.
    receive([0x23, 9, 78, 0, 77, 0, 100, 100], 0)
    precondition(history.reports(for: pair).isEmpty)
    receive([0x13, 1, 1, 1], 1)
    receive([0x25, 9, 74, 0, 77, 0, 100, 100], 2)
    receive([0x23, 10, 96, 0, 30], 3)
    receive([0x15, 1, 0, 1], 4)
    receive([0x25, 9, 0, 0, 77, 0, 100, 100], 5)
    receive([0x23, 9, 0, 0, 77, 0, 100, 100], 6)
    var alerts = LowBatteryAlerts()
    precondition(alerts.update(state.batteries).isEmpty)
    precondition(status().charging == nil && state.batteries.menuLevel == 77)
    let last = status().lastReadings(at: at(7))
    precondition(last.count == 1 && last[0].contains("Left last reported 74%"))
    precondition(last[0].contains(at(2).formatted(date: .omitted, time: .shortened)))
    precondition(status().previous[.left]?.date == at(2))
    precondition(status().previous[.right]?.date == at(6))
    precondition(status().previous[.chargingCase]?.date == at(3))
    receive([0x15, 1, 1, 1], 8)
    precondition(state.batteries.left.level == nil)
    receive([0x25, 9, 74, 0, 77, 0, 100, 100], 9)
    precondition(status().lastReadings(at: at(9)).isEmpty)

    // Simulated explicit charging, partial reports and expiry.
    receive([0x25, 9, 74, 1, 77, 0], 10)
    precondition(status().charging == "Left earbud charging")
    receive([0x15, 1, 0, 1], 11)
    precondition(!state.batteries.isCharging)
    precondition(status().description(at: at(11)).contains("Left was charging at 74%"))
    receive([0x23, 9, 76, 1, 77, 0], 12)
    receive([0x13, 1, 0, 1], 13)
    precondition(state.batteries.left.charging && state.leftConnected == false)
    receive([0x23, 10, 95, 1, 30], 14)
    precondition(status().charging == "Left earbud and case charging")
    receive([0x15, 1, 1, 1], 15)
    precondition(state.batteries.left.level == nil && status().charging == "Case charging")
    receive([0x25, 9, 76, 1, 77, 1], 16)
    precondition(status().charging == "Both earbuds and case charging")
    receive([0x25, 10, 255, 1, 30], 17)
    precondition(status().charging == "Both earbuds charging")
    precondition(status().lastReadings(at: at(18)).first?.contains("Case was charging at 95%") == true)
    receive([0x25, 9, 77, 0, 77, 1], 19)
    precondition(status().charging == "Right earbud charging")
    receive([0x23, 10, 96, 0, 30], 25)
    state.expireBatteries(at: at(319))
    precondition(status().charging == nil && state.batteries.chargingCase.level == 96)
    precondition(status().lastReadings(at: at(319)).count == 2)
    state.expireBatteries(at: at(325))
    precondition(state.batteries == Batteries() && status().lastReadings(at: at(325)).count == 3)
    precondition(status().lastReadings(at: at(86_430)).isEmpty)
    precondition(status().lastReadings(at: start).isEmpty)

    // Respect the same pair, retention, opt-in and clear rules as the charts.
    func restored() -> DeviceHistory { DeviceHistory(defaults: defaults, now: at(400)) }
    precondition(restored().reports(for: pair).isEmpty)
    precondition(history.reports(for: other).isEmpty)
    history.setKeepHistory(true)
    precondition(restored().reports(for: pair) == status().previous)
    let prior = status().previous
    history.connected(other, at: at(350))
    history.remember(prior, for: pair)
    precondition(history.reports(for: other).isEmpty)
    history.connected(pair, at: at(360))
    precondition(history.reports(for: pair)[.right]?.battery.charging == true)
    history.setKeepHistory(false)
    precondition(restored().reports(for: pair).isEmpty)
    history.setKeepHistory(true)
    history.clearSamples(at: at(370))
    history.remember(prior, for: pair)
    precondition(history.reports(for: pair).isEmpty && restored().reports(for: pair).isEmpty)
    var partial = prior
    partial[.chargingCase] = BatteryReport(Battery(97), at: at(380))
    history.remember(partial, for: pair)
    precondition(history.profile.hasReadings && restored().reports(for: pair).count == 1)
    precondition(restored().reports(for: pair)[.chargingCase]?.battery.level == 97)
}

@MainActor
func testChargeMonitoring() {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    func at(_ seconds: Double) -> Date { now.addingTimeInterval(seconds) }
    func report(_ level: UInt8, _ seconds: Double, _ charging: Bool = true) -> BatteryReport {
        BatteryReport(Battery(level, charging: charging), at: at(seconds))!
    }
    let unknown = Battery(fastPair: 0xff)
    precondition(unknown.charging && unknown.level == nil && unknown.description.contains("charging"))
    precondition(Battery(fastPair: 0x7f) == Battery())
    for byte in UInt8(101)...126 {
        precondition(Battery(fastPair: byte) == Battery() && Battery(fastPair: byte | 128) == Battery())
    }
    let token = UUID()
    let snapshot = BatteryWidgetMessage(sampled: now, levels: [nil, 33, nil], charging: [true, true, false])
    precondition(BatteryWidgetMessage.decode(snapshot.encode(token), token: token, now: now) == snapshot)
    var stream = FastPairStream()
    precondition(stream.consume([3, 3, 0, 3, 255]) == [])
    let empty = Batteries(left: unknown, right: Battery(73), chargingCase: Battery(96))
    precondition(stream.consume([73, 96]) == [.battery(empty)])
    precondition(!EarbudTarget.left.available(mask: nil, batteries: empty, bothRemoved: true))
    var settings = SonySettings()
    settings.expectConnections(true)
    settings.receiveFastPair(empty, at: now)
    precondition(!settings.batteries.left.charging)
    settings.update([0x13, 1, 1, 1], at: at(0.2))
    precondition(settings.batteries == empty)
    settings.update([0x15, 1, 0, 1], at: at(0.5))
    settings.update([0x25, 9, 0, 0, 73, 0], at: at(0.6))
    precondition(settings.batteries == empty)
    // Live XM6 trace with the left earbud seated and then taken out.
    settings.receiveFastPair(Batteries.fastPair([127, 73, 96])!, at: at(1))
    precondition(settings.batteries.left == Battery() && settings.batteries.right.level == 73)
    settings.receiveFastPair(Batteries.fastPair([70, 73, 96])!, at: at(20))
    precondition(settings.batteries.left == Battery())
    settings.update([0x15, 1, 1, 1], at: at(20.1))
    settings.receiveFastPair(Batteries.fastPair([70, 73, 97])!, at: at(20.2))
    precondition(settings.batteries.left.level == 70 && settings.batteries.chargingCase.level == 97)
    settings.receiveFastPair(Batteries.fastPair([0xc8, 73, 97])!, at: at(21))
    precondition(settings.batteries.left == Battery(72, charging: true))
    settings.update([0x23, 9, 73, 0, 73, 0], at: at(22))
    precondition(settings.batteries.left == Battery(73))
    settings.expireBatteries(at: at(321))
    precondition(settings.batteries.chargingCase == Battery() && settings.batteries.left.level == 73)
    settings.expireBatteries(at: at(322))
    precondition(settings.batteries == Batteries())

    let domain = "BudRelay.chargeAlerts." + UUID().uuidString
    let defaults = UserDefaults(suiteName: domain)!
    defer { defaults.removePersistentDomain(forName: domain) }
    defaults.set(false, forKey: "lowBatteryAlerts")
    precondition(!BatteryPreferences(defaults).monitor)
    defaults.set(85, forKey: "earbudChargeTarget")
    precondition(BatteryPreferences(defaults).chargeTarget == 0)
    for target in BatteryPreferences.targets {
        defaults.set(target, forKey: "earbudChargeTarget")
        let preferences = BatteryPreferences(defaults)
        precondition(preferences.monitor && preferences.chargeTarget == target)
        let level = UInt8(target)
        var alerts = ChargeTargetAlert()
        func pair(_ a: UInt8, _ b: UInt8, _ t: Double) -> Bool {
            alerts.update([.left: report(a, t, false), .right: report(b, t, false)], target: target, at: at(t))
        }
        precondition(!pair(level, level, 0))
        precondition(!pair(60, 62, 1))
        precondition(!alerts.update([:], target: target, at: at(1500)))
        precondition(!alerts.update([.left: report(level, 2), .right: report(level, 1500)], target: target, at: at(1500)))
        precondition(!alerts.update([.left: report(level, 1501), .right: BatteryReport(unknown, at: at(1501))!],
                                    target: target, at: at(1501)))
        precondition(!pair(level, level - 1, 1600))
        precondition(pair(level, level, 1700))
        precondition(!pair(level, level, 1800))
        precondition(!pair(level, level - 1, 1850) && !pair(level, level, 1900))
        precondition(!pair(level - 3, level, 2000) && pair(level, level, 2100))
        precondition(!pair(70, 72, 2300) && !pair(level, level, 90_000))
    }

    let output = BluetoothOutput(id: 1, uid: "charge-test", name: "WF-1000XM6")
    let history = DeviceHistory(defaults: defaults, now: now)
    history.connected(output, at: now)
    func sessions(_ part: BatteryPart) -> [ChargeSession] {
        history.profile.charging?.sessions.filter { $0.part == part } ?? []
    }
    history.remember([.left: report(52, 0, false)], for: output)
    history.remember([.left: BatteryReport(unknown, at: at(2))!], for: output)
    let status = BatteryStatus(live: empty, previous: history.reports(for: output))
    precondition(status.lastReadings(at: at(3)).first?.contains("52%") == true)
    precondition(sessions(.left).count == 1 && sessions(.left)[0].firstLevel == nil)
    history.remember([.left: report(55, 5), .right: report(74, 5)], for: output)
    history.remember([.left: report(58, 155), .right: report(74, 5)], for: output)
    precondition(sessions(.left)[0].minutes(to: 80, at: at(155)) == nil)
    history.remember([.left: report(60, 305), .right: report(74, 5)], for: output)
    let session = sessions(.left)[0]
    precondition(session.gained == 5 && session.minutes(to: 80, at: at(305)) == 20)
    precondition(session.minutes(to: 100, at: at(305)) == 40)
    precondition(session.minutes(to: 60, at: at(305)) == nil)
    precondition(session.minutes(to: 80, at: at(700)) == nil)
    var interrupted = session
    interrupted.append(BatteryReport(unknown, at: at(320))!)
    interrupted.append(report(64, 405))
    precondition(interrupted.minutes(to: 80, at: at(405)) == nil)
    interrupted.append(report(66, 555))
    interrupted.append(report(67, 705))
    precondition(interrupted.minutes(to: 80, at: at(705)) == 22)
    var stalled = session
    stalled.append(report(60, 525))
    precondition(stalled.minutes(to: 80, at: at(605)) == nil)
    precondition(sessions(.right).count == 1 && sessions(.right)[0].end == at(5))
    history.remember([.left: report(61, 320, false)], for: output, disconnected: [.right])
    precondition(sessions(.left)[0].finished && sessions(.left)[0].gained == 6)
    precondition(sessions(.left)[0].minutes(to: 80, at: at(320)) == nil)
    history.remember([.right: report(81, 800, false)], for: output)
    precondition(sessions(.right).count == 2 && sessions(.right)[1].betweenReadings)
    precondition(sessions(.right)[1].gained == 7 && sessions(.right)[1].minutes(to: 100, at: at(800)) == nil)
    history.remember([.chargingCase: report(40, 810)], for: output)
    history.remember([.chargingCase: report(41, 1111)], for: output)
    history.remember([.chargingCase: report(39, 1112)], for: output)
    precondition(sessions(.chargingCase).count == 3)
    history.connected(output, at: at(1200))
    history.remember([.left: report(80, 1201, false)], for: output)
    precondition(sessions(.left).last?.betweenReadings == true && sessions(.left).last?.gained == 19)
    precondition(DeviceHistory(defaults: defaults, now: at(1300)).profile.charging == nil)
    history.setKeepHistory(true)
    precondition(DeviceHistory(defaults: defaults, now: at(1300)).profile.charging == history.profile.charging)
    var copy = history.profile
    copy.trim(at: at(90_000))
    precondition(!copy.hasReadings)
    history.clearSamples(at: at(1300))
    precondition(!history.profile.hasReadings && !DeviceHistory(defaults: defaults, now: at(1301)).profile.hasReadings)
}
