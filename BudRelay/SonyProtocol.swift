import Foundation

// Each table has its own command numbers. Both use one ACK sequence.
enum SonyTable: UInt8 {
    case audio = 0x0c
    case peripherals = 0x0e

    static func functions(in response: [UInt8]) -> Set<UInt8>? {
        revisions(in: response).map { Set($0.keys) }
    }

    static func revisions(in response: [UInt8]) -> [UInt8: UInt8]? {
        guard response.starts(with: [0x07, 0]), response.count >= 3,
              response.count == 3 + Int(response[2]) * 2 else { return nil }
        var result = [UInt8: UInt8]()
        for index in stride(from: 3, to: response.count, by: 2) {
            guard result.updateValue(response[index + 1], forKey: response[index]) == nil else { return nil }
        }
        return result
    }
}

// Sony MDR v2 over RFCOMM. Protocol reference and device reports:
// https://github.com/Omega-Destroyer/PairFree/blob/main/docs/sony/PROTOCOL.md
struct SonyFrame: Equatable {
    let type: UInt8
    let sequence: UInt8
    let payload: [UInt8]

    var encoded: [UInt8] {
        var bytes = [type, sequence]
        withUnsafeBytes(of: UInt32(payload.count).bigEndian) { bytes.append(contentsOf: $0) }
        bytes += payload
        bytes.append(bytes.reduce(0, &+))
        var frame: [UInt8] = [0x3e]
        for byte in bytes {
            if (0x3c...0x3e).contains(byte) {
                frame += [0x3d, byte ^ 0x10]
            } else {
                frame.append(byte)
            }
        }
        frame.append(0x3c)
        return frame
    }

    // RFCOMM may split an escape pair across reads or deliver several frames at once.
    struct Decoder {
        private var bytes: [UInt8] = []
        private var reading = false
        private var escaped = false

        mutating func consume(_ byte: UInt8) -> SonyFrame? {
            if byte == 0x3e {
                bytes.removeAll(keepingCapacity: true)
                reading = true
                escaped = false
            } else if reading {
                if escaped {
                    guard (0x2c...0x2e).contains(byte) else { reading = false; return nil }
                    bytes.append(byte ^ 0x10)
                    escaped = false
                } else if byte == 0x3d {
                    escaped = true
                } else if byte == 0x3c {
                    reading = false
                    guard bytes.count >= 7, bytes[1] <= 1,
                          bytes[2..<6].reduce(0, { $0 << 8 | Int($1) }) == bytes.count - 7,
                          bytes.dropLast().reduce(0, &+) == bytes.last else { return nil }
                    return SonyFrame(type: bytes[0], sequence: bytes[1], payload: Array(bytes.dropFirst(6).dropLast()))
                } else {
                    bytes.append(byte)
                }
                if bytes.count > 8192 { reading = false }
            }
            return nil
        }
    }
}

enum ANCMode: String, CaseIterable, Codable {
    case off = "Off"
    case noiseCancellation = "Noise Cancellation"
    case transparency = "Transparency"
}

struct EQPreset: Equatable, Identifiable {
    let id: UInt8
    let name: String

    static func parse(_ packet: [UInt8]) -> [EQPreset]? {
        guard packet.count >= 5, packet.starts(with: [0x51, 0x04]) else { return nil }
        let names: [UInt8: String] = [
            0: "Off", 0x30: "Heavy", 0x31: "Clear", 0x32: "Hard", 0x33: "Soft",
            0x20: "Gaming", 0xa0: "Custom", 0xa1: "User 1", 0xa2: "User 2"
        ]
        var result = [EQPreset]()
        var index = 5
        for _ in 0..<packet[4] {
            guard index + 2 <= packet.count else { return nil }
            let id = packet[index]
            let end = index + 2 + Int(packet[index + 1])
            guard end <= packet.count, !result.contains(where: { $0.id == id }) else { return nil }
            let label = String(decoding: packet[index + 2..<end], as: UTF8.self)
            let fallback = names[id] ?? String(format: "Preset %02X", id)
            result.append(EQPreset(id: id, name: label.isEmpty ? fallback : label))
            index = end
        }
        return result
    }
}

struct SonySettings {
    private var noise: [UInt8]?
    private var tenBandEQ = false
    private(set) var sound = SoundTuning()
    private(set) var presets: [EQPreset] = []
    private(set) var preset: UInt8?
    private(set) var headphoneBattery: BatteryReport?

    mutating func receiveHeadphones(_ battery: Battery?, at now: Date = Date()) {
        headphoneBattery = battery.flatMap { BatteryReport($0, at: now) }
    }

    private var levels: BatteryReports = [:]
    private var streamLevels: BatteryReports = [:]
    private var expectsConnections = false
    mutating func expectConnections(_ value: Bool) { expectsConnections = value }
    var batteryReports: BatteryReports {
        if let headphoneBattery { return [.headphones: headphoneBattery] }
        var snapshot = levels.merging(streamLevels) { _, incoming in incoming }
        if expectsConnections && leftConnected == nil { snapshot[.left] = nil }
        if expectsConnections && rightConnected == nil { snapshot[.right] = nil }
        return snapshot
    }
    var batteries: Batteries {
        let reports = batteryReports
        if let single = reports[.headphones] { return Batteries(headphones: single.battery) }
        return Batteries(left: reports[.left]?.battery ?? Battery(),
                         right: reports[.right]?.battery ?? Battery(),
                         chargingCase: reports[.chargingCase]?.battery ?? Battery())
    }

    mutating func expireBatteries(at now: Date) {
        if let report = headphoneBattery, !(0..<300).contains(now.timeIntervalSince(report.date)) {
            headphoneBattery = nil
        }
        levels = levels.filter { (0..<300).contains(now.timeIntervalSince($0.value.date)) }
        streamLevels = streamLevels.filter { (0..<300).contains(now.timeIntervalSince($0.value.date)) }
    }

    // Only called for the paired RFCOMM channel, never BLE advertisements.
    // A new valid report replaces the old one as a unit. A bolt with an
    // unknown percentage must not turn an old level into a current one.
    mutating func receiveFastPair(_ values: Batteries, at now: Date = Date()) {
        for part in BatteryPart.earbuds {
            let value = part.reading(in: values)
            let connected = part == .left ? leftConnected : part == .right ? rightConnected : true
            streamLevels[part] = nil
            guard connected != false || value.charging,
                  let report = BatteryReport(value, at: now) else { continue }
            levels[part] = nil
            streamLevels[part] = report
        }
    }

    private mutating func receiveSony(_ value: Battery, for part: BatteryPart, at now: Date) {
        let connected = part == .left ? leftConnected : part == .right ? rightConnected : true
        guard connected != false || value.charging else {
            levels[part] = nil
            return
        }
        levels[part] = BatteryReport(value, at: now)
        if levels[part] != nil { streamLevels[part] = nil }
    }
    private(set) var firmware: String?
    private(set) var leftConnected: Bool?
    private(set) var rightConnected: Bool?
    static let firmwareQuery: [UInt8] = [4, 2]
    static let connectionQuery: [UInt8] = [0x12, 1]
    private(set) var equalizerBands: [Int] = []

    var writablePresets: [EQPreset] {
        guard tenBandEQ, sound.eqAvailable, equalizerBands.count == 10 else { return [] }
        return presets.filter { (0xa0...0xa2).contains($0.id) }
    }

    var ambientLevel: Int? { noise.map { Int($0[6]) } }
    var voiceFocus: Bool? { noise.map { $0[5] == 1 } }

    mutating func sourceChanged() { sound.clearSource() }

    var mode: ANCMode? {
        guard let noise else { return nil }
        if noise[3] == 0 { return .off }
        return noise[4] == 0 ? .noiseCancellation : .transparency
    }

    // Production passes the negotiated subset, never the raw function table.
    static func queries(for functions: Set<UInt8>) -> [[UInt8]] {
        var requests = [[UInt8]]()
        if functions.contains(0x6d) { requests.append([0x66, 0x19]) }
        if functions.contains(0x57) { requests += [[0x50, 0x04], [0x56, 0x04]] }
        for (preferred, fallback): (UInt8, UInt8) in [(0x28, 0x20), (0x29, 0x21)] {
            if functions.contains(preferred) { requests.append([0x22, preferred - 0x20]) }
            else if functions.contains(fallback) { requests.append([0x22, fallback - 0x20]) }
        }
        if functions.contains(0x2a) {
            requests.append([0x22, 0x0a])
        } else if functions.contains(0x22) {
            requests.append([0x22, 0x02])
        }
        if functions.contains(0xd2) { requests.append([0xd0, 0xd2, 1]) }
        if functions.contains(0x11) { requests.append(connectionQuery) }
        if functions.contains(0x12) { requests.append(SoundTuning.codecQuery) }
        return requests
    }

    @discardableResult
    mutating func update(_ packet: [UInt8], at now: Date = Date()) -> Bool {
        guard packet.count >= 2 else { return false }
        switch (packet[0], packet[1]) {
        case (0x05, 2):
            guard packet.count >= 4, packet.count <= 35, Int(packet[2]) == packet.count - 3,
                  packet.dropFirst(3).allSatisfy({ (32...126).contains($0) }),
                  let version = String(bytes: packet.dropFirst(3), encoding: .ascii),
                  version.contains(where: \.isNumber) else { return false }
            firmware = version
        case (0x13, 1), (0x15, 1):
            guard packet.count == 4, packet[2] <= 1, packet[3] <= 1 else { return false }
            // Never carry readings across a link transition. Before the
            // initial link reply, retain only explicit charging for an absent bud.
            for (part, wasConnected, connected) in [(BatteryPart.left, leftConnected, packet[2] == 1),
                                                    (.right, rightConnected, packet[3] == 1)] {
                if (wasConnected == false && connected) || (wasConnected != false && !connected),
                   let report = streamLevels[part] {
                    // A Fast Pair update can precede Sony's link notification.
                    if connected || !report.battery.charging || !(0...2).contains(now.timeIntervalSince(report.date)) {
                        streamLevels[part] = nil
                    }
                }
                if let wasConnected {
                    if wasConnected != connected { levels[part] = nil }
                } else if !connected && levels[part]?.battery.charging != true {
                    levels[part] = nil
                }
            }
            leftConnected = packet[2] == 1
            rightConnected = packet[3] == 1
        case (0x67, 0x19), (0x69, 0x19):
            guard packet.count == 9, packet[3] <= 1, packet[4] <= 1, packet[5] <= 1,
                  packet[6] <= 20, packet[7] <= 1, packet[8] <= 2 else { return false }
            noise = packet
        case (0x51, 0x04):
            guard let options = EQPreset.parse(packet) else { return false }
            tenBandEQ = packet[2] == 10 && packet[3] == 13
            presets = options
        case (0x57, 0x04), (0x59, 0x04):
            guard packet.count >= 4, packet.count == 4 + Int(packet[3]) else { return false }
            preset = packet[2]
            // The XM6 reports ten bands in steps 0...12, centered at 6.
            let values = packet.dropFirst(4)
            equalizerBands = values.count == 10 && values.allSatisfy { $0 <= 12 }
                ? values.map { Int($0) - 6 } : []
        case (0x23, 0), (0x25, 0), (0x23, 8), (0x25, 8):
            guard packet.count == (packet[1] == 0 ? 4 : 5), packet[3] <= 1 else { return false }
            headphoneBattery = BatteryReport(Battery(packet[2], charging: packet[3] == 1), at: now)
        case (0x23, 1), (0x25, 1), (0x23, 0x09), (0x25, 0x09):
            guard packet.count == 6 || (packet[1] == 9 && packet.count == 8),
                  packet[3] <= 1, packet[5] <= 1 else { return false }
            // With a single earbud the XM6 sends 0,0 for the missing
            // side. Accept a fresh charging report, never the placeholder.
            receiveSony(Battery(packet[2], charging: packet[3] == 1), for: .left, at: now)
            receiveSony(Battery(packet[4], charging: packet[5] == 1), for: .right, at: now)
        case (0x23, 0x0a), (0x25, 0x0a), (0x23, 0x02), (0x25, 0x02):
            // The case reports its own level. Type 0A appends a low-battery threshold.
            guard packet.count == (packet[1] == 0x0a ? 5 : 4) else { return false }
            receiveSony(Battery(packet[2], charging: packet[3] == 1), for: .chargingCase, at: now)
        default: return sound.update(packet)
        }
        return true
    }

    func command(for mode: ANCMode) -> [UInt8]? {
        // Preserve voice focus, ambient level and automatic adjustment preferences.
        guard var command = noise else { return nil }
        command[0] = 0x68
        command[2] = 1
        command[3] = mode == .off ? 0 : 1
        if mode != .off { command[4] = mode == .transparency ? 1 : 0 }
        return command
    }

    func command(forPreset id: UInt8) -> [UInt8]? {
        guard preset != nil, presets.contains(where: { $0.id == id }) else { return nil }
        // Zero bands selects a preset without writing over a saved user curve.
        return [0x58, 0x04, id, 0]
    }
}
