import Foundation
import IOBluetooth

enum EarbudTarget: UInt8, CaseIterable, Identifiable {
    case left = 2, both = 3, right = 1
    var id: Self { self }
    var label: String {
        switch self {
        case .left: "Left"
        case .right: "Right"
        case .both: "Both"
        }
    }

    func available(mask: UInt8?, batteries: Batteries, bothRemoved: Bool?) -> Bool {
        guard bothRemoved != false, mask.map({ $0 & rawValue == rawValue }) ?? true else { return false }
        if self != .right && batteries.left.charging { return false }
        if self != .left && batteries.right.charging { return false }
        return true
    }
}

// Google Fast Pair Message Stream over RFCOMM. Discard unrelated messages.
// https://developers.google.com/nearby/fast-pair/specifications/extensions/deviceaction
struct FastPairStream {
    static let query: [UInt8] = [3, 5, 0, 0]
    static let stop: [UInt8] = [4, 1, 0, 1, 0]
    static let seconds: UInt8 = 5
    static func ring(_ target: EarbudTarget) -> [UInt8] { [4, 1, 0, 2, target.rawValue, seconds] }

    enum Event: Equatable {
        case active(UInt8)
        case battery(Batteries)
        case accepted(UInt8)
        case rejected(UInt8)
        case status([UInt8])
    }
    private var buffer = [UInt8]()

    // Length is big-endian. A single read can contain partial or multiple frames.
    mutating func consume(_ data: [UInt8]) -> [Event]? {
        buffer += data
        var events: [Event] = []
        var offset = 0
        while buffer.count - offset >= 4 {
            let n = Int(buffer[offset + 2]) * 256 + Int(buffer[offset + 3])
            guard n <= 4096 else { return nil }
            guard buffer.count - offset >= 4 + n else { break }
            let payload = Array(buffer[offset + 4 ..< offset + 4 + n])
            switch (buffer[offset], buffer[offset + 1]) {
            case (3, 6) where n == 1 && payload[0] <= 3:
                events.append(.active(payload[0]))
            case (3, 3):
                if let batteries = Batteries.fastPair(payload) { events.append(.battery(batteries)) }
            case (0xff, 1) where (3...4).contains(n) && payload.starts(with: [4, 1]):
                events.append(.accepted(payload[2]))
            case (0xff, 2) where n >= 3 && payload[1] == 4 && payload[2] == 1:
                events.append(.rejected(payload[0]))
            case (4, 1) where (1...2).contains(n) && payload[0] <= 3:
                events.append(.status(payload))
            default: break
            }
            offset += n + 4
        }
        buffer.removeFirst(offset)
        return events
    }
}

final class FastPairChannel: RFCOMMTransport {
    var onEvent: ((FastPairStream.Event) -> Void)?
    var onFailure: (() -> Void)?
    private var decoder = FastPairStream()

    func open(_ device: IOBluetoothDevice) {
        guard let id = BluetoothService.fastPair.channel(on: device),
              start(device, id: id) else { onFailure?(); return }
    }

    func send(_ message: [UInt8]) -> Bool {
        // A finder close can immediately follow a stop. Keep that one
        // submission ahead of teardown, but cancel any unsent ring.
        writer?.send(message, finishOnClose: message == FastPairStream.stop) == true
    }

    override func opened() {
        if !send(FastPairStream.query) { onFailure?() }
    }

    override func failed(_ message: String) { onFailure?() }

    override func received(_ data: [UInt8]) {
        guard let events = decoder.consume(data) else { onFailure?(); return }
        for event in events where channel != nil { onEvent?(event) }
    }
}

// The finder and battery monitor share the device's one Message Stream.
// Only a live finder can send device actions. Battery monitoring is read-only.
final class FastPairSession {
    var onWriteTimeout: (() -> Void)?
    private var channel: FastPairChannel?
    private var output: BluetoothOutput?
    private var batteries: ((Batteries) -> Void)?
    private var finder: ((FastPairStream.Event) -> Void)?
    private var failed: (() -> Void)?
    private var opening: Timer?

    func monitor(_ target: BluetoothOutput, receive: @escaping (Batteries) -> Void) {
        select(target)
        batteries = receive
        if channel == nil { open(target) }
    }

    func stopMonitoring() {
        batteries = nil
        if finder == nil { close() }
    }

    func startFinder(_ target: BluetoothOutput, receive: @escaping (FastPairStream.Event) -> Void,
                     failure: @escaping () -> Void) {
        select(target)
        finder = receive
        failed = failure
        if let channel {
            // A newly opened channel already requests active components.
            if channel.writer != nil && !channel.send(FastPairStream.query) { fail() }
        } else {
            open(target)
        }
    }

    func stopFinder() {
        finder = nil
        failed = nil
        if batteries == nil { close() }
    }

    func send(_ data: [UInt8]) -> Bool {
        finder != nil && channel?.send(data) == true
    }

    private func select(_ target: BluetoothOutput) {
        if output != target {
            fail()
            output = target
        }
    }

    private func open(_ target: BluetoothOutput) {
        guard target.profile.fastPair, target.isCurrent, let device = target.connectedDevice else { fail(); return }
        let stream = FastPairChannel()
        stream.onWriteTimeout = onWriteTimeout
        channel = stream
        stream.onEvent = { [weak self, weak stream] event in
            guard let self, let stream, self.channel === stream,
                  self.output == target, target.isCurrent else { return }
            if case .battery(let values) = event { self.batteries?(values) }
            self.finder?(event)
        }
        stream.onFailure = { [weak self, weak stream] in
            guard let self, let stream, self.channel === stream else { return }
            self.fail()
        }
        opening = Timer.scheduledTimer(withTimeInterval: 6, repeats: false) { [weak self, weak stream] _ in
            guard let self, let stream, self.channel === stream, stream.writer == nil else { return }
            self.fail()
        }
        stream.open(device)
    }

    private func fail() {
        let notify = failed
        let clear = batteries
        close()
        clear?(Batteries())
        notify?()
    }

    private func close() {
        opening?.invalidate()
        opening = nil
        batteries = nil
        finder = nil
        failed = nil
        output = nil
        channel?.close()
        channel = nil
    }
}
