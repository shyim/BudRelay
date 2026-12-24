import Foundation

// Only one ping may be in flight. A timer that was itself suspended (App
// Nap or sleep) cannot establish that the main queue was blocked.
struct UIHeartbeat {
    enum Action: Equatable { case ping(UInt), stalled(Date), wait }
    private var sequence: UInt = 0
    private var lastTick: TimeInterval?
    private var pending: (id: UInt, start: TimeInterval, date: Date)?
    private var reported = false

    mutating func tick(at now: TimeInterval, date: Date) -> Action {
        defer { lastTick = now }
        if let lastTick, now - lastTick > 2.5, !reported { pending = nil }
        guard let pending else {
            sequence &+= 1
            self.pending = (sequence, now, date)
            return .ping(sequence)
        }
        guard !reported, now - pending.start >= 4 else { return .wait }
        reported = true
        return .stalled(pending.date)
    }

    mutating func reply(_ id: UInt, at now: TimeInterval) -> (start: Date, seconds: Int)? {
        guard let pending, pending.id == id else { return nil }
        self.pending = nil
        guard reported else { return nil }
        reported = false
        return (pending.date, Int(now - pending.start))
    }

    mutating func reset() {
        pending = nil
        reported = false
        lastTick = nil
    }
}

// The timer and its state live on a private queue. Save one local timestamp
// during a stall so an interrupted launch can be diagnosed after relaunch.
final class ResponsivenessMonitor {
    static let marker = "unresponsiveSince"
    private let queue = DispatchQueue(label: "BudRelay.Responsiveness", qos: .utility)
    private let timer: DispatchSourceTimer
    private var heartbeat = UIHeartbeat()
    private var sleeping = false
    private weak var log: ConnectionHistory?
    private let defaults: UserDefaults

    init(log: ConnectionHistory, defaults: UserDefaults = .standard) {
        self.log = log
        self.defaults = defaults
        timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 1, repeating: 1, leeway: .milliseconds(200))
        timer.setEventHandler { [weak self] in self?.tick() }
        timer.resume()
    }

    func setSleeping(_ sleeping: Bool) {
        queue.async { [weak self] in
            guard let self else { return }
            self.sleeping = sleeping
            self.heartbeat.reset()
            self.defaults.removeObject(forKey: Self.marker)
        }
    }

    private func tick() {
        guard !sleeping else { return }
        switch heartbeat.tick(at: ProcessInfo.processInfo.systemUptime, date: Date()) {
        case .wait: break
        case .stalled(let start): defaults.set(start, forKey: Self.marker)
        case .ping(let id):
            DispatchQueue.main.async { [weak self] in
                let now = ProcessInfo.processInfo.systemUptime
                self?.queue.async { [weak self] in self?.reply(id, at: now) }
            }
        }
    }

    private func reply(_ id: UInt, at now: TimeInterval) {
        guard let incident = heartbeat.reply(id, at: now) else { return }
        defaults.removeObject(forKey: Self.marker)
        DispatchQueue.main.async { [weak log] in
            log?.recordStall(start: incident.start, seconds: incident.seconds)
        }
    }

    deinit { timer.cancel() }
}
