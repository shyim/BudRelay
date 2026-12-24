import Foundation

@MainActor
func testGenericBluetooth() {
    let uid = "02-00-00-00-00-AB:output"
    let generic = DeviceProfile(services: [.audioSink])
    let target = BluetoothOutput(id: 4, uid: uid, name: "Headphones", profile: generic)
    let other = BluetoothOutput(id: 5, uid: "02-00-00-00-00-AC:output", name: target.name, profile: generic)
    precondition(target.canMonitor && target.isGenericHeadset && !target.hasSonyService)
    precondition(!BluetoothOutput(id: 1, uid: uid, name: target.name).canMonitor)
    precondition(!BluetoothOutput(id: 2, uid: BluetoothOutput.ldacUID, name: target.name, profile: generic).isGenericHeadset)
    for service in [BluetoothService.sonyMDR2, .fastPair] {
        let richer = generic.adding(DeviceProfile(services: [service]))
        precondition(richer.canMonitor && !richer.genericHeadset && richer.adding(generic) == richer)
    }
    let remembered = NativeAudioReturn.remembered(key: DeviceHistory.identifier(uid),
                                                  addresses: ["02-00-00-00-00-AC", "02-00-00-00-00-AB"])
    precondition(remembered?.target.uid == uid)
    precondition(remembered?.action(current: 3, fallback: 3, published: other) == .reconnect)
    precondition(remembered?.action(current: 3, fallback: 3, published: target) == .select)
    precondition(remembered?.action(current: 5, fallback: 3, published: target) == .respectSelection)
    precondition(remembered?.action(current: 4, fallback: 3, published: target) == .restored)

    typealias Reading = GenericBluetoothAdapter.Reading
    let reading = Reading(single: 90, combined: 78, rssi: -42)
    precondition(reading.battery == Battery(90) && reading.signal == -42)
    precondition(Reading(single: 0, combined: 70, rssi: 127).battery == Battery(70))
    precondition(Reading(single: nil, combined: 100, rssi: -127).signal == nil)
    for unknown in [nil, -1, 0, 101, 255] {
        let invalid = Reading(single: unknown, combined: 0, rssi: 0)
        precondition(invalid.battery == nil && invalid.signal == nil)
    }

    let now = Date(timeIntervalSince1970: 10_000)
    var settings = SonySettings()
    settings.receiveHeadphones(reading.battery, at: now)
    let reports = settings.batteryReports
    let live = settings.batteries
    precondition(reports.count == 1 && reports[.headphones]?.date == now)
    precondition(live == Batteries(headphones: Battery(90)) && live.menuLevel == 90 && !live.isCharging)
    precondition(BatteryPart.earbuds.allSatisfy { $0.reading(in: live).level == nil })
    precondition(BatteryStatus(live: live).charging == nil)
    settings.expireBatteries(at: now.addingTimeInterval(300))
    precondition(settings.batteries == Batteries() && settings.batteryReports.isEmpty)
    let last = BatteryStatus(live: settings.batteries, previous: reports)
    precondition(last.lastReadings(at: now).first?.contains("Headphones last reported 90%") == true)
    precondition(last.lastReadings(at: now.addingTimeInterval(86401)).isEmpty)
    settings.receiveHeadphones(reading.battery, at: now)
    settings.receiveHeadphones(nil, at: now)
    precondition(settings.batteries.menuLevel == nil)
    var alerts = LowBatteryAlerts()
    let low = Batteries(headphones: Battery(20))
    precondition(alerts.update(low, buds: 0, chargingCase: 40).isEmpty)
    precondition(alerts.update(low) == [.headphones])
    precondition(alerts.update(Batteries()).isEmpty && alerts.update(low).isEmpty)
    precondition(alerts.update(live).isEmpty && alerts.update(low) == [.headphones])

    let suite = "BudRelay.tests." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let history = DeviceHistory(defaults: defaults, now: now)
    history.connected(target, at: now)
    history.setKeepHistory(true)
    history.remember(reports, for: target)
    history.record(live, listening: false, at: now)
    let later = now.addingTimeInterval(120)
    history.record(live, listening: false, at: later)
    let saved = DeviceHistory(defaults: defaults, now: later)
    precondition(saved.profile.singleBattery && saved.profile.samples.map(\.values) == [live, live])
    precondition(saved.reports(for: target) == reports && saved.reports(for: other).isEmpty)
    precondition(saved.profile.remainingMinutes(at: later) == nil)
    var upgraded = target
    upgraded.profile = generic.adding(DeviceProfile(services: [.fastPair]))
    saved.connected(upgraded, at: later)
    saved.remember([.left: BatteryReport(Battery(83), at: later)!], for: upgraded)
    precondition(!saved.profile.singleBattery && saved.reports(for: upgraded)[.headphones] == nil)
    saved.connected(target, at: later)
    saved.setKeepHistory(false)
    let cleared = DeviceHistory(defaults: defaults, now: later)
    precondition(cleared.profile.singleBattery && !cleared.profile.hasReadings)
    let prior = Data(#"{"left":{"level":43,"charging":false},"right":{"level":54,"charging":false},"chargingCase":{"charging":false}}"#.utf8)
    let previous = try? JSONDecoder().decode(Batteries.self, from: prior)
    precondition(previous?.headphones == nil && previous?.menuLevel == 43)

    let token = UUID()
    let message = BatteryWidgetMessage(sampled: now, levels: [90], charging: [false])
    let encoded = message.encode(token)
    precondition(BatteryWidgetMessage.decode(encoded, token: token, now: now) == message)
    precondition(BatteryWidgetMessage.decode(encoded + "|80", token: token, now: now) == nil)
    precondition(BatteryWidgetMessage.decode(encoded, token: token, now: now.addingTimeInterval(361)) == nil)
    print("Generic Bluetooth battery, signal, service precedence, alerts, history, widget and reconnect passed")
}
