import Foundation

@MainActor
func testFeatureSweep() {
    var state = SonySettings()
    state.expectConnections(true)
    state.update([0x23, 9, 75, 0, 0, 0])
    state.update([0x23, 10, 55, 0, 20])
    precondition(state.batteries.left.level == nil && state.batteries.right.level == nil)
    state.update([0x13, 1, 1, 0])
    precondition(state.batteries.left.level == 75 && state.batteries.right.level == nil)
    var latch = LowBatteryAlerts()
    precondition(latch.update(state.batteries).isEmpty)
    state.update([0x25, 9, 74, 0, 0, 0])
    state.update([0x15, 1, 1, 1])
    precondition(state.batteries.right.level == nil && state.batteries.chargingCase.level == 55)
    state.update([0x23, 9, 74, 0, 0, 0])
    precondition(state.batteries.right.level == 0 && latch.update(state.batteries) == [.right])
    state.update([0x15, 1, 0, 1])
    precondition(state.batteries.left.level == nil)

    let now = Date(timeIntervalSince1970: 1_000_000)
    func sample(_ index: Int, left: UInt8, right: UInt8 = 255, play: Bool = true, new: Bool = false) -> BatterySample {
        BatterySample(date: now.addingTimeInterval(Double(index) * 120),
            values: Batteries(left: Battery(left), right: Battery(right)), listening: play,
            session: new ? now.addingTimeInterval(2000) : now)
    }
    var samples = (0...5).map { sample($0, left: UInt8(90 - $0), right: $0 > 1 ? UInt8(86 - $0) : 255) }
    samples += [sample(6, left: 85, play: false), sample(7, left: 60), sample(10, left: 58),
                sample(11, left: 57, new: true), sample(12, left: 56, new: true)]
    let stats = ListeningStats(samples, at: now.addingTimeInterval(1700))
    precondition(stats.seconds == 720 && stats.together == 360 && stats.sessions == 2)
    precondition(stats.sharedLeftDrop == 3 && stats.sharedRightDrop == 3)
    precondition(stats.left.drop == 6 && stats.left.rate == 30 && stats.right.rate == nil)
    precondition(ListeningStats(samples, at: now.addingTimeInterval(90_000)).seconds == 0)

    let token = UUID()
    let snapshot = BatteryWidgetMessage(sampled: now, levels: [37, nil, 100], charging: [false, false, true])
    let text = snapshot.encode(token)
    precondition(BatteryWidgetMessage.decode(text, token: token, now: now) == snapshot)
    precondition(BatteryWidgetMessage.decode(text, token: UUID(), now: now) == nil)
    precondition(BatteryWidgetMessage.decode(text, token: token, now: now.addingTimeInterval(500)) == nil)
    for invalid in ["", text + "|0", token.uuidString + "|1000000|0|-|255", String(repeating: "x", count: 128)] {
        precondition(BatteryWidgetMessage.decode(invalid, token: token, now: now) == nil)
    }

    let domain = "BudRelay.test.sweep." + UUID().uuidString
    let defaults = UserDefaults(suiteName: domain)!
    defer { defaults.removePersistentDomain(forName: domain) }
    let keys = GlobalShortcuts(defaults: defaults)
    keys.assign("A", to: .noise)
    keys.assign("", to: .transparency)
    keys.assign("not a key", to: .noise)
    let rebound = GlobalShortcuts(defaults: defaults)
    precondition(rebound.key(.noise) == "A" && rebound.key(.transparency) == "")
    rebound.setConnected(false, savedPair: true)
    precondition(rebound.bindings == [.reconnect: "R"])
    precondition(rebound.key(.useMac).isEmpty)
    rebound.assign("M", to: .useMac)
    precondition(rebound.bindings == [.reconnect: "R", .useMac: "M"])
    rebound.assign("", to: .useMac)
    rebound.setConnected(true)
    precondition(rebound.bindings.count == 7 && rebound.bindings[.noise] == "A")
    rebound.setConnected(false)
    rebound.assign("A", to: .equalizer)
    rebound.setEnabled(true)
    precondition(rebound.error != nil)
    rebound.reset()
    precondition(rebound.error == nil && rebound.key(.noise) == "N")
    precondition(Set(PlaybackShortcut.codes).count == PlaybackShortcut.keys.count)
    for packet: [UInt8] in [[0x67,0x19,1,1,0,0,20,0,0],[0x51,4,10,13,2,0,0,0x30,0],[0x53,4,0,0],[0x57,4,0x30,0]] {
        precondition(state.update(packet))
    }
    let sources = SonyMultipoint()
    var player = SonyPlayback()
    _ = player.configure([0xa1])
    player.update([0xa3, 1, 0, 2, 0])
    precondition(PlaybackShortcut.equalizer.action(playback: player, sources: sources, settings: state) == .preset(0))
    precondition(PlaybackShortcut.noise.action(playback: player, sources: sources, settings: state) == .mode(.noiseCancellation))
    precondition(PlaybackShortcut.transparency.action(playback: player, sources: sources, settings: state) == .mode(.transparency))

    let codec = LDACSession(defaults: defaults)
    codec.selectPair("first")
    precondition(codec.preference == CodecPreference())
    codec.setPreference(\.preferLDAC, true)
    codec.setPreference(\.automatic, true)
    codec.setPreference(\.nativeForCalls, true)
    codec.selectPair("second")
    precondition(codec.preference == CodecPreference())
    codec.selectPair("first")
    func eligible(priority: UInt8? = 0, pending: Bool = false, local: Bool = true,
                  driver: Bool = true, idle: Bool = true, duplex: Bool = true) -> Bool {
        codec.preference.permits(playback: player, priority: priority, pending: pending,
                                 local: local, driver: driver, clientsIdle: idle, duplexIdle: duplex)
    }
    precondition(eligible() && !eligible(priority: nil) && !eligible(priority: 1) && !eligible(pending: true))
    precondition(!eligible(local: false) && !eligible(driver: false) && !eligible(idle: false) && !eligible(duplex: false))
    player.update([0xa3, 1, 0, 1, 0])
    precondition(!eligible())
    player.update([0xa3, 1, 0, 2, 1])
    precondition(!eligible() && PlaybackShortcut.noise.action(playback: player, sources: sources, settings: state) == nil)
    let playerID = "org.example.Music"
    let meetingID = "org.example.Meeting"
    codec.setRule(playerID, to: .ldac)
    codec.setRule(meetingID, to: .native)
    codec.setCallReturn(true)
    let preferences = codec.preference
    let rules = codec.rules
    codec.selectPair("second")
    precondition(codec.rules == CodecRules())
    codec.selectPair("first")
    precondition(codec.rules == rules)
    precondition(!rules.shouldStart(.connection, preference: preferences, front: meetingID, sinceRelease: 30))
    precondition(rules.shouldStart(.connection, preference: preferences, front: nil, sinceRelease: 30))
    precondition(!rules.shouldStart(.connection, preference: preferences, front: playerID, sinceRelease: 10))
    precondition(rules.shouldStart(.app(playerID), preference: CodecPreference(), front: playerID, sinceRelease: 30))
    precondition(!rules.shouldStart(.app(playerID), preference: preferences, front: nil, sinceRelease: 30))
    precondition(!rules.shouldStart(.app(playerID), preference: preferences, front: meetingID, sinceRelease: 30))
    precondition(!rules.shouldStart(.app(playerID), preference: preferences, front: playerID, sinceRelease: 3))
    precondition(rules.shouldStart(.callEnded, preference: preferences, front: nil, sinceRelease: 6))
    precondition(!rules.shouldStart(.callEnded, preference: preferences, front: meetingID, sinceRelease: 6))
    precondition(!rules.shouldStart(.callEnded, preference: CodecPreference(), front: nil, sinceRelease: 6))
    codec.setCallReturn(false)
    precondition(!codec.rules.shouldStart(.callEnded, preference: preferences, front: nil, sinceRelease: 6))
    codec.setRule(playerID, to: nil)
    precondition(codec.rules.apps == [meetingID: .native])
    var end = CallEnd()
    for _ in 0..<4 { precondition(!end.sample(duplexIdle: true, inCall: false)) }
    precondition(!end.sample(duplexIdle: false, inCall: false))
    for _ in 0..<4 { precondition(!end.sample(duplexIdle: true, inCall: false)) }
    precondition(!end.sample(duplexIdle: true, inCall: true))
    for _ in 0..<4 { precondition(!end.sample(duplexIdle: true, inCall: false)) }
    precondition(end.sample(duplexIdle: true, inCall: false))
    var calls = CallActivity()
    precondition(!calls.sample([4]) && !calls.sample([5]) && calls.sample([4, 5]))
    precondition(!calls.sample(nil) && !calls.sample([4]))
    var status = LDACStatus(phase: .streaming)
    status.receive(#"{"Playback":{"TrendSample":{"payload_kbps":655.7,"media_submit_peak":{"secs":0,"nanos":36000000}}}}"#, now: now)
    precondition(status.liveSample(at: now)?.measured == 656 && status.liveSample(at: now)?.quality == "Delayed")
    precondition(status.liveSample(at: now.addingTimeInterval(5)) == nil)
    status.receive(#"{"Playback":{"TrendSample":{"payload_kbps":-123}}}"#, now: now)
    precondition(status.liveSample(at: now) == nil)
    status.receive(#"{"Playback":{"Reconnecting":{"reason":"interrupted"}}}"#)
    precondition(status.phase == .connecting && status.sample == nil)
}
