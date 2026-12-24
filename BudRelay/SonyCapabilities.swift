import Foundation

// MDR table sets are incompatible even when command numbers overlap.
// Wire reference https://github.com/Omega-Destroyer/PairFree/blob/main/docs/sony/PROTOCOL.md
enum SonyProtocolVersion: Equatable {
    case legacy([UInt8])
    case mdr2(version: [UInt8], peripherals: Bool)

    init?(_ packet: [UInt8]) {
        guard packet.starts(with: [1, 0]) else { return nil }
        switch packet.count {
        case 4: self = .legacy(Array(packet.dropFirst(2)))
        case 8:
            guard packet[6] == 0, packet[7] <= 1 else { return nil }
            self = .mdr2(version: Array(packet[2...5]), peripherals: packet[7] == 0)
        default: return nil
        }
    }
}

struct SonyCapabilities: Equatable {
    let version: SonyProtocolVersion
    let reportedName: String?
    let model: SonyAdapter.Model?
    let functions: Set<UInt8>
    let peripherals: Bool

    var extended: Bool { model?.extendedControls == true }
    var headphones: Bool { model?.headphones == true || !functions.isDisjoint(with: [0x20, 0x28]) }
    var noise: Bool { functions.contains(0x6d) }
    var equalizer: Bool { functions.contains(0x57) }
    var telemetryOnly: Bool { !noise && !equalizer }

    init?(version: SonyProtocolVersion, name: String?, response: [UInt8]) {
        guard case .mdr2(_, let secondTable) = version,
              let revisions = SonyTable.revisions(in: response) else { return nil }
        self.version = version
        reportedName = name
        let model = name.flatMap(SonyAdapter.Model.init(reported:))
        self.model = model
        peripherals = secondTable && model?.extendedControls == true
        let advertised = Set(revisions.keys)
        // Never infer advanced commands from the display name. For shared
        // layouts require the same function revisions as the recorded XM6.
        var allowed = advertised.intersection([0x11, 0x12, 0x20, 0x21, 0x22, 0x28, 0x29, 0x2a])
        if model?.extendedControls == true {
            allowed = advertised.subtracting([0x6d, 0x57, 0xa1, 0xd2])
            if revisions[0xa1] == 0x14 { allowed.insert(0xa1) }
            if revisions[0xd2] == 0x22 { allowed.insert(0xd2) }
        }
        if model != nil {
            if revisions[0x6d] == 0x0b { allowed.insert(0x6d) }
            if revisions[0x57] == 0x13 { allowed.insert(0x57) }
        }
        if model?.headphones == true || (model == nil && allowed.isDisjoint(with: [0x21, 0x29])) {
            allowed.subtract([0x11, 0x21, 0x22, 0x29, 0x2a])
        } else {
            allowed.subtract([0x20, 0x28])
        }
        functions = allowed
    }

    // Notifications can arrive before any query. Never let an unsolicited
    // report populate a control for a layout we haven't negotiated.
    func accepts(_ packet: [UInt8], on table: SonyTable) -> Bool {
        guard packet.count >= 2 else { return false }
        if table == .peripherals { return peripherals }
        switch (packet[0], packet[1]) {
        case (5, 2): return true
        case (0x13, 1), (0x15, 1): return functions.contains(0x11)
        case (0x13, 2), (0x15, 2): return functions.contains(0x12)
        case (0x23, _), (0x25, _):
            return packet[1] <= 10 && functions.contains(0x20 + packet[1])
        case (0x67, 0x19), (0x69, 0x19): return noise
        case (0x51, 4), (0x57, 4), (0x59, 4): return equalizer
        case (0xd1, 0xd2), (0xd7, 0xd2), (0xd9, 0xd2): return functions.contains(0xd2)
        default: return extended
        }
    }

    func permitsWrite(_ command: [UInt8], on table: SonyTable) -> Bool {
        guard command.count >= 2 else { return false }
        if table == .peripherals { return peripherals }
        if command.starts(with: [0xd8, 0xd2]) { return functions.contains(0xd2) }
        if command.starts(with: [0xa4, 1]) { return functions.contains(0xa1) }
        if command.starts(with: [0xf8, 1]) { return functions.contains(0xf1) }
        if command.starts(with: [0x68, 0x19]) { return noise && command.count == 9 }
        if command.starts(with: [0x58, 4]) {
            return equalizer && (extended || (command.count == 4 && command[3] == 0))
        }
        return extended
    }
}

// Freeze the negotiated profile for the life of this channel. Missing or
// late model information cannot promote an unknown device to writable.
struct SonyHandshake {
    private(set) var version: SonyProtocolVersion?
    private(set) var name: String?
    private(set) var capabilities: SonyCapabilities?

    enum Step: Equatable {
        case requestIdentity, identified, ready(SonyCapabilities), unsupported, ignore
    }

    mutating func receive(_ packet: [UInt8]) -> Step {
        guard capabilities == nil else { return .ignore }
        if packet.starts(with: [1, 0]), version == nil {
            guard let reply = SonyProtocolVersion(packet), case .mdr2 = reply else { return .unsupported }
            version = reply
            return .requestIdentity
        }
        guard let version else { return .ignore }
        if packet.starts(with: [5, 1]), name == nil, (4...67).contains(packet.count),
           packet.count == Int(packet[2]) + 3,
           let value = String(bytes: packet.dropFirst(3), encoding: .utf8),
           !value.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) {
            name = value
            return .identified
        }
        guard packet.starts(with: [7, 0]) else { return .ignore }
        guard let result = SonyCapabilities(version: version, name: name, response: packet) else { return .unsupported }
        capabilities = result
        return .ready(result)
    }
}
