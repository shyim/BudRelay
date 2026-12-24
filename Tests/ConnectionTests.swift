import CoreAudio
import Foundation

@MainActor
func testEarbudConnection() {
    var policy = RouteRecovery()
    func allowed(_ id: AudioDeviceID? = 7, automatic: Bool = true, bluetooth: Bool = true,
                 ldac: Bool = false, sleeping: Bool = false, busy: Bool = false) -> Bool {
        policy.permits(id, automatic: automatic, bluetooth: bluetooth, ldac: ldac,
                       sleeping: sleeping, busy: busy)
    }
    // A saved device on launch is a manual option only.
    policy.lost(current: 7, builtIn: true, stillAvailable: false)
    precondition(!policy.armed && !allowed() && allowed(automatic: false))
    policy.selected()
    policy.lost(current: nil, builtIn: false, stillAvailable: false)
    precondition(policy.state == .waiting && !allowed(nil) && !allowed())
    policy.lost(current: 7, builtIn: true, stillAvailable: false)
    precondition(allowed() && !allowed(8))
    precondition(!allowed(bluetooth: false) && !allowed(ldac: true) && !allowed(sleeping: true) && !allowed(busy: true))
    precondition(!allowed(automatic: false, busy: true) && !allowed(automatic: false, ldac: true))
    // The exact pair reappeared after an involuntary fallback.
    policy.lost(current: 7, builtIn: true, stillAvailable: true)
    precondition(allowed())
    policy.lost(current: 8, builtIn: true, stillAvailable: false)
    precondition(!policy.armed && !allowed(8))
    policy.selected()
    policy.lost(current: 7, builtIn: true, stillAvailable: true)
    precondition(!policy.armed) // User chose speakers while the earbuds were available.
    policy.selected()
    policy.lost(current: 9, builtIn: false, stillAvailable: false)
    precondition(!policy.armed && !allowed(9))
    policy.selected()
    policy.cancel()
    precondition(!policy.armed)

    // Sleep on the XM6. Core Audio clears the default on wake, then shows
    // speakers with the old headset still in the device list. The first
    // output can be recovered, but an intervening selection always wins.
    policy.selected()
    policy.woke(at: 10)
    policy.lost(current: nil, builtIn: false, stillAvailable: false, now: 10.5)
    precondition(!allowed() && policy.armed)
    var lateWake = policy
    lateWake.lost(current: 7, builtIn: true, stillAvailable: true, now: 19)
    precondition(!lateWake.armed)
    var external = policy
    external.lost(current: 8, builtIn: false, stillAvailable: false, now: 11)
    precondition(!external.armed)
    policy.lost(current: 7, builtIn: true, stillAvailable: true, now: 11)
    precondition(allowed() && !allowed(sleeping: true) && !allowed(bluetooth: false))
    policy.lost(current: 8, builtIn: true, stillAvailable: false, now: 12)
    precondition(!policy.armed)
    policy.woke(at: 15)
    precondition(!policy.armed)

    // Replay case closure and reopening with a new Core Audio ID. A stale
    // control channel must not be mistaken for losing the audio route.
    policy.selected()
    var buds = SonySettings()
    buds.expectConnections(true)
    for (left, right, event): (UInt8, UInt8, ConnectionEvent) in
        [(1, 1, .both), (0, 1, .right), (0, 0, .neither)] {
        precondition(buds.update([0x15, 1, left, right]))
        precondition(ConnectionEvent.buds(left: buds.leftConnected, right: buds.rightConnected) == event)
        precondition(policy.state == .selected && !allowed())
    }
    policy.lost(current: nil, builtIn: false, stillAvailable: false)
    policy.lost(current: 7, builtIn: true, stillAvailable: false)
    precondition(allowed() && !allowed(busy: true))
    policy.lost(current: 7, builtIn: true, stillAvailable: true)
    precondition(allowed())
    policy.selected()
    var controls = SonyRecovery()
    precondition(controls.retryDelay(at: 30) == 0.6 && controls.retryDelay(at: 31) == 1.8)
    precondition(controls.retryDelay(at: 35) == nil && policy.state == .selected)
    precondition(buds.update([0x13, 1, 1, 1]))
    controls.receivedSettings(at: 36)
    precondition(ConnectionEvent.buds(left: buds.leftConnected, right: buds.rightConnected) == .both)
    precondition(controls.retryDelay(at: 57) == 0.6 && !allowed())

    let uid = "02-AB-00-00-CD-01:output"
    let key = DeviceHistory.identifier(uid)
    let address = "02:ab:00:00:cd:01"
    let wrong = ["02-AB-00-00-CD-02", "invalid"]
    precondition(NativeAudioReturn.remembered(key: nil, addresses: [address]) == nil)
    precondition(NativeAudioReturn.remembered(key: key, addresses: wrong) == nil)
    let pair = NativeAudioReturn.remembered(key: key, addresses: wrong + [address])
    precondition(pair?.target.uid == uid && pair?.address == address && pair?.target.id == 0)
    let other = BluetoothOutput(id: 7, uid: wrong[0] + ":output", name: "WF-1000XM6")
    precondition(pair?.action(current: 7, fallback: 7, published: other) == .reconnect)
    precondition(pair?.action(current: 8, fallback: 7, published: nil) == .respectSelection)

    var retry = NativeAudioReturn.Retry()
    for tick in 0..<4 { precondition(retry.step(tick: tick, pending: false, linked: false) == .wait) }
    precondition(retry.step(tick: 4, pending: false, linked: false) == .request)
    for tick in 5...50 { precondition(retry.step(tick: tick, pending: true, linked: false) == .wait) }
    for tick in 51...62 { precondition(retry.step(tick: tick, pending: false, linked: false) == .wait) }
    precondition(retry.step(tick: 63, pending: false, linked: false) == .retry)
    for tick in 64...85 { precondition(retry.step(tick: tick, pending: false, linked: true) == .wait) }
    precondition(retry.step(tick: 86, pending: false, linked: false) == .failed)
    var late = NativeAudioReturn.Retry()
    precondition(late.step(tick: 4, pending: false, linked: false) == .request)
    precondition(late.step(tick: 85, pending: false, linked: false) == .wait)
    precondition(late.step(tick: 97, pending: false, linked: false) == .failed)
    precondition(NativeAudioReturn.Result.changed.message == nil)
    precondition(NativeAudioReturn.Result.canceled.message == nil)
    precondition(NativeAudioReturn.Result.unavailable.message != NativeAudioReturn.Result.missingAudio.message)
    precondition(NativeAudioReturn.Result.selectionFailed.message != NativeAudioReturn.Result.launchFailed.message)
    var settings = SonySettings()
    func status(selected: Bool = true, available: Bool = false, ldac: Bool = false, restoring: Bool = false,
                powered: Bool = true, matching: Bool = true, retrying: Bool = false, failed: Bool = false) -> ConnectionStatus {
        ConnectionStatus(selected: selected, available: available, ldac: ldac, restoring: restoring, powered: powered,
                         matching: matching, retrying: retrying, failed: failed, settings: settings)
    }
    precondition(status().controls == "Connecting…" && status().left == "Unknown")
    precondition(settings.update([0x67, 0x19, 1, 1, 0, 0, 20, 0, 0]))
    precondition(settings.update([0x13, 2, 2]) && settings.update([0x13, 1, 1, 0]))
    precondition(status().audio == "Selected · AAC" && status().controls == "Ready")
    precondition(status().left == "Connected" && status().right == "Disconnected")
    precondition(status(failed: true).audio == "Selected" && status(failed: true).controls == "Unavailable")
    precondition(status(retrying: true).controls == "Reconnecting…")
    precondition(status(selected: false, available: true).audio == "Available, not selected")
    precondition(status(selected: false, restoring: true).audio == "Reconnecting…")
    precondition(status(ldac: true).controls == "Paused for LDAC")
    for snapshot in [status(retrying: true), status(selected: false), status(ldac: true), status(restoring: true),
                     status(powered: false), status(matching: false), status(failed: true)] {
        precondition(snapshot.left == "Unknown" && snapshot.right == "Unknown")
    }
    precondition(ConnectionEvent.buds(left: nil, right: false) == nil)
    precondition(ConnectionEvent.buds(left: true, right: true) == .both)
    precondition(ConnectionEvent.buds(left: false, right: false) == .neither)
    precondition(ConnectionEvent.buds(left: false, right: true) == .right)
    precondition(ConnectionEvent.buds(left: true, right: false) == .left)

    let domain = "BudRelay.recovery.tests." + UUID().uuidString
    let defaults = UserDefaults(suiteName: domain)!
    defer { defaults.removePersistentDomain(forName: domain) }
    let start = Date(timeIntervalSince1970: 1000000)
    let log = ConnectionHistory(defaults: defaults, now: start)
    log.record(.sleeping, at: start)
    log.record(.sleeping, at: start.addingTimeInterval(1))
    log.record(.waking, at: start.addingTimeInterval(1))
    log.record(.controlReady, at: start.addingTimeInterval(1))
    precondition(log.entries.count == 3 && Set(log.entries.map(\.id)).count == 3)
    for i in 2...100 {
        log.record(i.isMultiple(of: 2) ? .controlRetry : .controlReady, at: start.addingTimeInterval(Double(i)))
    }
    let recent = ConnectionHistory(defaults: defaults, now: start.addingTimeInterval(100))
    precondition(recent.entries.count == 80 && recent.entries.first?.event == .controlRetry)
    let data = defaults.data(forKey: "connectionEvents.v1")!
    let rows = try! JSONSerialization.jsonObject(with: data) as! [[String: Any]]
    precondition(rows.count == 80 && rows.allSatisfy { Set($0.keys) == ["event", "date"] })
    recent.trim(now: start.addingTimeInterval(86499))
    precondition(recent.entries.count == 1)
    recent.trim(now: start.addingTimeInterval(86500))
    precondition(recent.entries.isEmpty && defaults.data(forKey: "connectionEvents.v1") == nil)
    recent.record(.manual, at: start)
    recent.clear()
    precondition(ConnectionHistory(defaults: defaults, now: start).entries.isEmpty)
}
