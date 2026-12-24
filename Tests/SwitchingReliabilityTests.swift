import Combine
import CoreBluetooth
import Foundation

func testSwitchPreferences(onPhone: SonyMultipoint, onMac: SonyMultipoint,
                           single: SonyMultipoint, local: String) {
    let domain = "BudRelay.switching." + UUID().uuidString
    let defaults = UserDefaults(suiteName: domain)!
    defer { defaults.removePersistentDomain(forName: domain) }
    let options = AutomaticSwitching(defaults: defaults)
    let mac = onMac.activeSource!
    let phone = onPhone.activeSource!
    let pair = DeviceHistory.identifier("pair")
    precondition(options.returnDelay == 5 && options.preferredSource == nil)
    options.setReturnDelay(0)
    precondition(options.returnDelay == 5)
    options.setReturnDelay(15)
    options.selectPair(pair)
    options.prefer(phone.playbackKey)
    options.selectPair("other")
    precondition(options.preferredSource == nil)
    let restored = AutomaticSwitching(defaults: defaults)
    restored.selectPair(pair)
    precondition(restored.preferredSource == phone.playbackKey && restored.returnDelay == 15)
    let saved = String(describing: defaults.persistentDomain(forName: domain))
    precondition(!saved.contains(phone.id) && !saved.contains(phone.name))
    restored.prefer(nil)
    restored.selectPair(nil)
    restored.selectPair(pair)
    precondition(restored.preferredSource == nil)

    var connection = PlaybackConnection()
    let initial = connection.joined(onMac, preferred: phone.playbackKey, localID: local)!
    precondition(initial.from == mac && initial.to == phone)
    // Repeated replies, a control reconnect and a manual reversal must not
    // reassert a preference. A real disconnect and rejoin get a new attempt.
    for state in [onMac, onPhone, SonyMultipoint(), onMac] {
        precondition(connection.joined(state, preferred: phone.playbackKey, localID: local) == nil)
    }
    precondition(connection.joined(single, preferred: phone.playbackKey, localID: local) == nil)
    let takeover = connection.joined(onPhone, preferred: mac.playbackKey, localID: local)!
    precondition(takeover.reverses(initial))
    for key in [nil, "missing", mac.playbackKey] {
        var session = PlaybackConnection()
        precondition(session.joined(onMac, preferred: key, localID: local) == nil)
    }
    var automation = PlaybackAutomation()
    automation.preferOnConnection(initial)
    precondition(!automation.sample([1], in: onMac, localID: local, now: 1))
    precondition(!automation.sample([], in: onMac, localID: local, now: 2))
    automation.preferOnConnection(initial)
    precondition(automation.sample([], in: onMac, localID: local, now: 3) && automation.checkingPreference)
    var pending = automation
    precondition(pending.confirm(in: onMac, clients: [1], now: 3.1) == nil)
    pending = automation
    precondition(pending.confirm(in: onPhone, clients: [], now: 3.1) == nil)
    precondition(automation.confirm(in: onMac, clients: [], now: 3.1) == initial)
    precondition(!automation.returning && !automation.checkingPreference)

    // A hold interrupts even a pending readback. End the hold with a
    // full new idle delay, without immediately returning on expiry.
    for seconds in AutomaticSwitching.delays {
        let delay = TimeInterval(seconds)
        automation.didTakeOver(takeover)
        precondition(!automation.sample([], in: onMac, localID: local, now: 0, delay: delay))
        precondition(!automation.sample([], in: onMac, localID: local, now: delay - 0.1, delay: delay))
        precondition(automation.sample([], in: onMac, localID: local, now: delay, delay: delay))
        precondition(!automation.sample([], in: onMac, localID: local, now: delay + 0.1, staying: true))
        precondition(automation.confirm(in: onMac, clients: [], now: delay + 0.2) == nil)
        precondition(!automation.sample([], in: onMac, localID: local, now: 900, delay: delay))
        precondition(automation.sample([], in: onMac, localID: local, now: 900 + delay, delay: delay))
        precondition(automation.confirm(in: onMac, clients: [], now: 901 + delay) == initial)
    }
    let end = Date().addingTimeInterval(900)
    options.stay(until: end)
    precondition(options.stayUntil == nil)
    options.setEnabled(true)
    options.stay(until: end)
    precondition(options.stayUntil == end && options.active)
    options.selectPair(pair)
    precondition(options.stayUntil == nil)
    options.stay(until: end)
    options.pause(until: end)
    precondition(options.stayUntil == nil && !options.active)
    options.resume()
    options.stay(until: Date().addingTimeInterval(0.03))
    RunLoop.main.run(until: Date().addingTimeInterval(0.08))
    precondition(options.stayUntil == nil && options.active)
}

@MainActor
func testLDACRecovery(destination: NativeAudioReturn, driver: BluetoothOutput) {
    func trend(_ second: Int, ms: Int = 100) -> String {
        #"{"Playback":{"TrendSample":{"second":\#(second),"payload_kbps":655.7,"media_submit_peak":{"secs":0,"nanos":\#(ms * 1000000)}}}}"#
    }
    let now = Date()
    var status = LDACStatus(phase: .streaming)
    for second in [1, 2, 2, 4, 5] {
        status.receive(trend(second), now: now)
        precondition(!status.persistentStall(at: now))
    }
    status.receive(trend(6), now: now)
    precondition(status.persistentStall(at: now) && !status.persistentStall(at: now.addingTimeInterval(5)))
    status.receive(trend(7, ms: 99), now: now)
    precondition(status.consecutiveStalls == 0)
    status.receive(trend(8), now: now)
    status.receive(trend(9), now: now.addingTimeInterval(7))
    precondition(status.consecutiveStalls == 1)
    status.receive(#"{"Playback":"Suspended"}"#)
    precondition(status.consecutiveStalls == 0 && status.sample == nil)

    let domain = "BudRelay.recovery." + UUID().uuidString
    let defaults = UserDefaults(suiteName: domain)!
    defer { defaults.removePersistentDomain(forName: domain) }
    let old = #"{"preferLDAC":true,"automatic":true,"nativeForCalls":false}"#
    defaults.set(Data(old.utf8), forKey: "codec.first")
    var route = LDACRoute.selected
    var recording = false
    var returns = 0
    let session = LDACSession(defaults: defaults, connectionTimeout: .milliseconds(500),
        route: { route }, microphoneIdle: { !recording }, restore: { requested in
            precondition(requested.target == destination.target)
            returns += 1
            return true
        })
    session.selectPair("first")
    precondition(session.preference.automatic && session.preference.preferLDAC && !session.preference.fallbackOnStalls)
    final class Inputs {
        @Published var output: BluetoothOutput?
        @Published var bluetooth: CBManagerState = .poweredOn
        @Published var playback = SonyPlayback()
    }
    let inputs = Inputs()
    session.monitor(output: inputs.$output, bluetooth: inputs.$bluetooth, playback: inputs.$playback)
    let configured = #"{"Playback":{"Configured":{"target_kbps":660}}}"#
    let progress = #"{"Playback":{"Progress":{}}}"#
    let waiting = #"{"Playback":{"WaitingForAudio":"Hal"}}"#
    let stalls = [configured, progress, trend(0), trend(1), trend(2)]
    func launch(_ events: [String], exit: Bool = false) {
        let worker = Process()
        worker.executableURL = URL(fileURLWithPath: "/bin/sh")
        let commands = events.map { "echo '\($0)'" } + [exit ? "exit 1" : "read -r line"]
        worker.arguments = ["-c", commands.joined(separator: "\n")]
        session.launch(worker, destination: destination)
    }
    func wait(_ condition: () -> Bool) {
        let until = Date().addingTimeInterval(3)
        while !condition() && Date() < until { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        precondition(condition(), "Unexpected recovery status \(session.status.phase)")
    }
    func expectRecovery(_ count: Int, _ reason: String) {
        wait { !session.running }
        guard case .failed(let message) = session.status.phase else { preconditionFailure("Missing feedback") }
        precondition(returns == count && message.contains(reason))
        session.dismissFailure()
    }
    launch(stalls)
    wait { session.status.persistentStall(at: Date()) }
    precondition(returns == 0 && session.running)
    session.stop()
    wait { !session.running }
    session.setPreference(\.fallbackOnStalls, true)
    session.selectPair("second")
    precondition(!session.preference.fallbackOnStalls)
    session.selectPair("first")
    precondition(session.preference.fallbackOnStalls)
    recording = true
    launch(stalls)
    wait { session.status.persistentStall(at: Date()) }
    precondition(returns == 0 && session.running)
    session.stop()
    wait { !session.running }
    recording = false
    launch(stalls + [trend(3)])
    expectRecovery(1, "repeated")
    launch([configured, progress], exit: true)
    expectRecovery(2, "unexpectedly")
    launch([#"{"Error":"btpipe Output unavailable"}"#])
    expectRecovery(3, "virtual output")
    launch([configured, progress, #"{"Playback":{"Reconnecting":{}}}"#])
    expectRecovery(4, "timed out")
    launch([waiting])
    wait { session.status.phase == .waiting }
    inputs.output = driver
    route = .missing
    inputs.output = nil
    route = .selected
    inputs.output = driver
    RunLoop.main.run(until: Date().addingTimeInterval(0.6))
    precondition(session.status.phase == .waiting && returns == 4)
    route = .missing
    inputs.output = nil
    expectRecovery(5, "disappeared")
    for selection in [LDACRoute.speakers, .other] {
        route = .selected
        launch([waiting])
        wait { session.status.phase == .waiting }
        inputs.output = driver
        route = selection
        inputs.output = nil
        wait { !session.running }
        precondition(session.status.phase == .stopped && returns == 5)
    }
    // Missing from the first capture-ready event, so there was never a
    // published route for the Core Audio change listener to lose.
    route = .missing
    launch([waiting])
    expectRecovery(6, "disappeared")
    launch([waiting])
    wait { session.status.phase == .waiting }
    inputs.bluetooth = .poweredOff
    wait { !session.running }
    precondition(returns == 6 && session.status.phase == .stopped)
    print("Switching preferences, hold timer, wake and case recovery, LDAC stalls, driver loss and worker recovery passed")
}
