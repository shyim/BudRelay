import Foundation

// MDR v2, table 2 PERI_GET_PARAM. Sony sends *all* pairings, including old
// devices. Keep the pairing list in memory, separate from the live slots.
// https://github.com/mos9527/SonyHeadphonesClient/blob/6d6296ad48e02d58a9d1eb65a6f546a3a8069824/libmdr/include/mdr/Generated/ProtocolV2T2.hpp
struct SonySource: Equatable, Identifiable {
    let id: String
    let name: String
    let deviceClass: UInt8?
    let slot: UInt8
}

struct SonyMultipoint {
    private(set) var enabled: Bool?
    private(set) var sources: [SonySource]?
    private(set) var paired: [SonySource] = []
    private(set) var capacity: Int?
    private(set) var connectionLimit: Int?
    private(set) var activeID: String?
    private(set) var supportsSwitch = false
    private(set) var listType: UInt8?
    private var hasSetting = false

    var activeSource: SonySource? { sources?.first { $0.id == activeID } }
    var otherSource: SonySource? {
        guard let activeID, let other = sources?.first(where: { $0.id != activeID }),
              switchCommand(to: other.id) != nil else { return nil }
        return other
    }

    var available: Bool { enabled != nil || listType != nil }
    var listQuery: [UInt8]? {
        guard enabled != false, let listType else { return nil }
        return [0x36, listType]
    }

    // The general setting IDs are model dependent. Match the advertised
    // Boolean setting name before reading or writing the XM6's D2 setting.
    mutating func identifySetting(_ p: [UInt8]) -> Bool {
        let key = Array("MULTIPOINT_SETTING".utf8)
        hasSetting = p.starts(with: [0xd1, 0xd2, 0, 1, UInt8(key.count)] + key)
        if !hasSetting { enabled = nil }
        return hasSetting
    }

    mutating func updateSetting(_ p: [UInt8]) -> Bool {
        guard hasSetting, p.count == 4, p[0] == 0xd7 || p[0] == 0xd9,
              p[1] == 0xd2, p[2] == 0, p[3] <= 1 else { return false }
        enabled = p[3] == 0
        if enabled == false {
            sources = nil
            paired = []
            capacity = nil
            connectionLimit = nil
            activeID = nil
        }
        return true
    }

    func settingCommand(_ value: Bool) -> [UInt8]? {
        guard hasSetting, let enabled, enabled != value else { return nil }
        return [0xd8, 0xd2, 0, value ? 0 : 1]
    }

    mutating func configure(_ functions: Set<UInt8>) {
        let type: UInt8?
        if !functions.isDisjoint(with: [0x32, 0x33]) {
            type = 2
        } else {
            type = functions.contains(0x30) ? 0 : nil
        }
        if listType != type {
            sources = nil
            paired = []
            capacity = nil
            connectionLimit = nil
            activeID = nil
        }
        listType = type
        supportsSwitch = functions.contains(0x31)
    }

    // Status is a connection slot, not an index into the list. The last
    // byte identifies which slot has playback rights. Zero means no source.
    mutating func updateList(_ p: [UInt8]) -> Bool {
        guard let listType, enabled != false, p.count >= 4, p[0] == 0x37 || p[0] == 0x39,
              p[1] == listType else { return false }
        let header = listType == 2 ? 22 : 19
        var devices: [SonySource] = []
        var offset = 3
        for _ in 0..<p[2] {
            guard offset + header < p.count else { return false }
            let slot = p[offset + 17]
            let start = offset + header
            let end = start + Int(p[start - 1])
            guard end < p.count else { return false }
            guard slot <= 2 else { return false }
            if let address = BluetoothAddress.parse(p[offset..<offset + 17]),
               !devices.contains(where: { ($0.slot == slot && slot != 0) || $0.id.uppercased() == address.uppercased() }) {
                let name = String(decoding: p[start..<end], as: UTF8.self)
                    .components(separatedBy: .controlCharacters).joined().trimmingCharacters(in: .whitespacesAndNewlines)
                let majorClass = listType == 2 ? p[offset + 19] & 0x1f : nil
                let fallback = slot == 0 ? "Saved device \(devices.count + 1)" : "Device \(slot)"
                devices.append(SonySource(id: address, name: name.isEmpty ? fallback : name,
                                          deviceClass: majorClass, slot: slot))
            } else if slot != 0 { return false }
            offset = end
        }
        guard offset + 1 == p.count else { return false }
        paired = devices
        sources = devices.filter { $0.slot != 0 }.sorted { $0.slot < $1.slot }
        activeID = sources?.first { $0.slot == p[offset] }?.id
        return true
    }

    mutating func updateCapacity(_ p: [UInt8]) -> Bool {
        guard enabled != false, let listType, p.count == 5, p.starts(with: [0x31, listType]),
              p[2] >= p[3], (1...2).contains(p[3]) else { return false }
        capacity = Int(p[2])
        connectionLimit = Int(p[3])
        return true
    }

    enum Connection: UInt8 { case disconnect = 0, connect = 1 }

    func connectionCommand(_ operation: Connection, id: String, local: String?) -> [UInt8]? {
        guard let local, let listType, let sources, enabled != false, let connectionLimit,
              sources.contains(where: { $0.id.uppercased() == local.uppercased() }),
              let target = paired.first(where: { $0.id == id }),
              target.id.uppercased() != local.uppercased() else { return nil }
        switch operation {
        case .connect: guard target.slot == 0, sources.count < connectionLimit else { return nil }
        case .disconnect: guard target.slot != 0 else { return nil }
        }
        return [0x3c, listType, operation.rawValue] + target.id.utf8
    }

    func confirmed(_ operation: Connection, id: String) -> Bool {
        guard let device = paired.first(where: { $0.id == id }) else { return false }
        return (device.slot != 0) == (operation == .connect)
    }

    enum MacAction: Equatable { case ready, unavailable, unsupported, select(String) }

    func macAction(local: String?) -> MacAction {
        if enabled == false { return .ready }
        guard enabled == true, let local, let sources,
              let mac = sources.first(where: { $0.id.uppercased() == local.uppercased() }) else {
            return .unavailable
        }
        if sources.count == 1 || activeID == mac.id { return .ready }
        guard switchCommand(to: mac.id) != nil else { return .unsupported }
        return .select(mac.id)
    }

    func switchCommand(to id: String) -> [UInt8]? {
        guard supportsSwitch, enabled != false, let sources, sources.count == 2,
              id != activeID, let target = sources.first(where: { $0.id == id }) else { return nil }
        return [0x3c, 1] + target.id.utf8
    }

    static func switchFailure(_ p: [UInt8], target: String) -> ConnectionEvent? {
        guard p.count == 20, p.starts(with: [0x3d, 1]), BluetoothAddress.parse(p.suffix(17)) == target else { return nil }
        switch p[2] {
        case 0: return nil // Still confirm the playback slot with a list read.
        case 2: return .heldCall
        case 3: return .sourceService
        case 4: return .sourceAssistant
        default: return .sourceRejected
        }
    }
}

// Remember the last confirmed enabled state across control-channel resets.
// Explicitly turning it off in BudRelay opts this pair out of reminders.
struct MultipointWatch {
    let defaults: UserDefaults
    private var lastOff: String?

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    mutating func requested(_ enabled: Bool, pair: String) {
        defaults.set(enabled, forKey: "wantsMultipoint." + pair)
        if !enabled { lastOff = nil }
    }

    mutating func observe(_ enabled: Bool, pair: String, automatic: Bool) -> (restore: Bool, event: ConnectionEvent?) {
        let key = "wantsMultipoint." + pair
        let wanted = defaults.object(forKey: key) as? Bool
        if enabled {
            let restored = lastOff == pair
            lastOff = nil
            if wanted != true { defaults.set(true, forKey: key) }
            return (false, restored ? .multipointOn : nil)
        }
        guard wanted ?? automatic else { return (false, nil) }
        let first = lastOff != pair
        lastOff = pair
        return (true, first ? .multipointOff : nil)
    }
}
