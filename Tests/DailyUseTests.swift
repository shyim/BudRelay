import Foundation

func testDailyUse() {
    let domain = "BudRelay.daily." + UUID().uuidString
    let defaults = UserDefaults(suiteName: domain)!
    defer { defaults.removePersistentDomain(forName: domain) }

    // A saved pairing never authorizes recovery on its own.
    let first = "02-03-04-05-06-07:output"
    let other = "02-03-04-05-06-08:output"
    let key = DeviceHistory.identifier(first)
    var preference = PreferredPair(defaults: defaults)
    precondition(!preference.matches(first) && !preference.suspended)
    preference.choose(key)
    preference = PreferredPair(defaults: defaults)
    precondition(preference.matches(first) && !preference.matches(other))
    var route = RouteRecovery()
    precondition(!route.watchPreferred(nil, builtIn: true, matches: true, suspended: false))
    precondition(!route.watchPreferred(11, builtIn: false, matches: true, suspended: false))
    precondition(!route.watchPreferred(11, builtIn: true, matches: false, suspended: false))
    precondition(route.watchPreferred(11, builtIn: true, matches: true, suspended: false))
    precondition(!route.watchPreferred(9, builtIn: true, matches: true, suspended: false))
    precondition(route.state == .fallback(11))
    route.lost(current: 12, builtIn: false, stillAvailable: false)
    precondition(!route.armed)
    preference.pause(true)
    preference = PreferredPair(defaults: defaults)
    precondition(!route.watchPreferred(11, builtIn: true, matches: true, suspended: preference.suspended))
    preference.choose(key)
    precondition(!preference.suspended)
    preference.choose(nil)
    precondition(PreferredPair(defaults: defaults).key == nil)

    var watch = MultipointWatch(defaults: defaults)
    precondition(!watch.observe(false, pair: key, automatic: false).restore)
    precondition(!watch.observe(true, pair: key, automatic: false).restore)
    watch = MultipointWatch(defaults: defaults)
    precondition(watch.observe(false, pair: key, automatic: false).event == .multipointOff)
    precondition(watch.observe(false, pair: key, automatic: false).event == nil)
    precondition(watch.observe(false, pair: key, automatic: false).restore)
    precondition(watch.observe(true, pair: key, automatic: false).event == .multipointOn)
    watch.requested(false, pair: key)
    precondition(!watch.observe(false, pair: key, automatic: true).restore)
    precondition(watch.observe(false, pair: "other", automatic: true).restore)
    let address = "02:03:04:05:06:07"
    for (code, event) in [(2, ConnectionEvent.heldCall), (3, .sourceService), (4, .sourceAssistant), (9, .sourceRejected)] {
        let packet: [UInt8] = [0x3d, 1, UInt8(code)] + address.utf8
        precondition(SonyMultipoint.switchFailure(packet, target: address) == event)
        precondition(event.help != nil)
    }
    for event in [ConnectionEvent.noLink, .noAudio, .selectionFailed, .unpaired, .controlFailed,
                  .multipointOff, .multipointFailed, .sourceTimeout, .unknownActivity, .heldRemote, .heldMic] {
        precondition(event.help?.0.isEmpty == false)
    }

    let active = RouteActivity(input: false, output: true)
    precondition(RouteActivity.blocker(active, inCall: false, protectOutput: false) == nil)
    precondition(RouteActivity.blocker(active, inCall: true, protectOutput: false) == .heldCall)
    precondition(RouteActivity.blocker(active, inCall: false, protectOutput: true) == .heldAudio)
    precondition(RouteActivity.blocker(nil, inCall: false, protectOutput: true) == .unknownActivity)
    for output in [false, true] {
        let meeting = RouteActivity(input: true, output: output)
        precondition(RouteActivity.blocker(meeting, inCall: false, protectOutput: false) == .heldMic)
    }
    var playback = SonyPlayback()
    _ = playback.configure([0xa1])
    precondition(RouteActivity.switchBlocker(playback, protectingMedia: true) == .unknownActivity)
    playback.update([0xa3, 1, 0, 1, 0])
    precondition(RouteActivity.switchBlocker(playback, protectingMedia: true) == .heldRemote)
    playback.update([0xa3, 1, 0, 2, 0])
    precondition(RouteActivity.switchBlocker(playback, protectingMedia: true) == nil)
    playback.update([0xa3, 1, 0, 1, 1])
    precondition(RouteActivity.switchBlocker(playback, protectingMedia: false) == .heldCall)

    var prefs = BatteryPreferences(defaults)
    precondition(prefs.buds == 20 && prefs.chargingCase == 20 && !prefs.showMenu && prefs.difference == 0)
    defaults.set(30, forKey: "earbudWarningLevel")
    defaults.set(10, forKey: "caseWarningLevel")
    defaults.set(9, forKey: "unevenDrainPoints")
    defaults.set(true, forKey: "menuBattery")
    prefs = BatteryPreferences(defaults)
    precondition(prefs.buds == 30 && prefs.chargingCase == 10 && prefs.showMenu && prefs.difference == 0)
    defaults.set(false, forKey: "showMenuExtra")
    defaults.set(false, forKey: "lowBatteryAlerts")
    precondition(!BatteryPreferences(defaults).monitor)
    var values = Batteries(left: Battery(26), right: Battery(38), chargingCase: Battery(11))
    var warnings = LowBatteryAlerts()
    precondition(values.menuLevel == 26 && !values.isCharging)
    precondition(warnings.update(values, buds: 30, chargingCase: 10) == [.left])
    values.left = Battery()
    values.chargingCase = Battery(8, charging: true)
    precondition(values.menuLevel == 38 && values.isCharging)
    precondition(warnings.update(values, buds: 30, chargingCase: 10).isEmpty)
    values.right = Battery()
    values.chargingCase = Battery(8)
    precondition(values.menuLevel == nil)
    precondition(warnings.update(values, buds: 30, chargingCase: 0).isEmpty)
    precondition(warnings.update(values, buds: 30, chargingCase: 10) == [.chargingCase])
    values.left = Battery(24)
    precondition(warnings.update(values, buds: 30, chargingCase: 10).isEmpty)

    let start = Date(timeIntervalSince1970: 100_000)
    func reading(_ minute: Int, _ l: UInt8, _ r: UInt8, playing: Bool = true, charging: Bool = false) -> BatterySample {
        BatterySample(date: start.addingTimeInterval(Double(minute * 60)),
            values: Batteries(left: Battery(l, charging: charging), right: Battery(r)), listening: playing, session: start)
    }
    var drain = UnevenDrain()
    // Different starting levels alone are normal.
    for i in 0...12 {
        precondition(drain.update(reading(i, 70 - UInt8(i), 95 - UInt8(i)), threshold: 5) == nil)
    }
    precondition(drain.update(reading(13, 53, 83), threshold: 5) == nil)
    precondition(drain.update(reading(13, 53, 83), threshold: 5) == nil)
    precondition(drain.update(reading(14, 52, 82), threshold: 5) == .init(faster: .left, points: 5))
    precondition(drain.update(reading(16, 48, 82), threshold: 5) == nil)
    for invalid in [reading(9, 78, 90, playing: false), reading(9, 78, 90, charging: true),
                    reading(9, 255, 90), reading(9, 81, 90), reading(15, 78, 90)] {
        var watch = UnevenDrain()
        for sample in [reading(0, 80, 100), reading(4, 79, 96), reading(8, 78, 91), invalid,
                       reading(16, 75, 81), reading(17, 74, 79)] {
            precondition(watch.update(sample, threshold: 5) == nil)
        }
    }
    var right = UnevenDrain()
    for i in 0...10 { precondition(right.update(reading(i, 90, 95 - UInt8(i)), threshold: 5) == nil) }
    precondition(right.update(reading(11, 89, 84), threshold: 5)?.faster == .right)
}
