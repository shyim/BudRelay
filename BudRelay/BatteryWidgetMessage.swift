import Foundation

// Local, read-only bridge for the ad-hoc build. No app group or network
// access required. Other local processes may observe these notifications.
// Treat every reply as untrusted and never trigger a device action from it.
struct BatteryWidgetMessage: Equatable, Sendable {
    static let kind = "de.shyim.BudRelay.Battery"
    static let preference = "shareBatteryWithWidget"
    static let request = Notification.Name(kind + ".request")
    static let response = Notification.Name(kind + ".response")
    let sampled: Date
    let levels: [Int?]
    let charging: [Bool]

    func encode(_ token: UUID) -> String {
        let values = zip(levels, charging).map { value, charging in
            value.map { String($0 + (charging ? 128 : 0)) } ?? (charging ? "+" : "-")
        }
        return ([token.uuidString, String(Int(sampled.timeIntervalSince1970))] + values).joined(separator: "|")
    }

    static func decode(_ object: Any?, token: UUID, now: Date = Date()) -> Self? {
        guard let text = object as? String, text.utf8.count <= 72 else { return nil }
        let parts = text.split(separator: "|", omittingEmptySubsequences: false)
        guard parts.count == 3 || parts.count == 5, parts[0] == token.uuidString, let timestamp = Int(parts[1]) else { return nil }
        let date = Date(timeIntervalSince1970: Double(timestamp))
        guard (0...360).contains(now.timeIntervalSince(date)) else { return nil }
        var levels = [Int?]()
        var charging = [Bool]()
        for part in parts.dropFirst(2) {
            if part == "-" { levels.append(nil); charging.append(false); continue }
            if part == "+" { levels.append(nil); charging.append(true); continue }
            guard let value = UInt8(part), value & 127 <= 100 else { return nil }
            levels.append(Int(value & 127))
            charging.append(value & 128 != 0)
        }
        return Self(sampled: date, levels: levels, charging: charging)
    }
}

@MainActor
final class BatteryWidgetServer {
    private var observer: NSObjectProtocol?
    private var lastRequest = Date.distantPast
    var reading: BatteryWidgetMessage?

    func setEnabled(_ enabled: Bool) {
        let center = DistributedNotificationCenter.default()
        if let observer { center.removeObserver(observer); self.observer = nil }
        if !enabled { reading = nil; return }
        observer = center.addObserver(forName: BatteryWidgetMessage.request, object: nil, queue: .main) { [weak self] note in
            guard let text = note.object as? String, text.utf8.count == 36, let token = UUID(uuidString: text) else { return }
            MainActor.assumeIsolated {
                guard let self, let reading = self.reading,
                      Date().timeIntervalSince(self.lastRequest) >= 0.1 else { return }
                self.lastRequest = Date()
                DistributedNotificationCenter.default().postNotificationName(BatteryWidgetMessage.response,
                    object: reading.encode(token), userInfo: nil, deliverImmediately: true)
            }
        }
    }
}

@MainActor
final class BatteryWidgetRequest {
    private let token = UUID()
    private var observer: NSObjectProtocol?
    private var completion: ((BatteryWidgetMessage?) -> Void)?

    func fetch(_ completion: @escaping (BatteryWidgetMessage?) -> Void) {
        self.completion = completion
        let center = DistributedNotificationCenter.default()
        observer = center.addObserver(forName: BatteryWidgetMessage.response, object: nil, queue: .main) { [weak self] note in
            guard let text = note.object as? String else { return }
            MainActor.assumeIsolated {
                guard let self, let result = BatteryWidgetMessage.decode(text, token: self.token) else { return }
                self.finish(result)
            }
        }
        center.postNotificationName(BatteryWidgetMessage.request, object: token.uuidString, userInfo: nil, deliverImmediately: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.finish(nil) }
    }

    private func finish(_ reading: BatteryWidgetMessage?) {
        if let observer { DistributedNotificationCenter.default().removeObserver(observer); self.observer = nil }
        let done = completion
        completion = nil
        done?(reading)
    }
}
