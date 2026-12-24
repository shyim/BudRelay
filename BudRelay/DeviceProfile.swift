import Foundation
import IOBluetooth

enum BluetoothAddress {
    static func parse(_ bytes: ArraySlice<UInt8>) -> String? {
        guard bytes.count == 17 else { return nil }
        for (i, byte) in bytes.enumerated() {
            if i % 3 == 2 {
                guard byte == 0x3a else { return nil }
            } else {
                guard (48...57).contains(byte) || (65...70).contains(byte) || (97...102).contains(byte) else { return nil }
            }
        }
        return String(decoding: bytes, as: UTF8.self)
    }
}

// Cached SDP records only. An advertised BLE name or model ID is a display
// hint, never permission to open a control channel.
enum BluetoothService {
    case fastPair, sonyMDR2, audioSink

    private var uuid: IOBluetoothSDPUUID {
        let bytes: [UInt8]
        switch self {
        case .audioSink:
            return IOBluetoothSDPUUID(uuid16: 0x110b)
        case .fastPair:
            bytes = [0xdf, 0x21, 0xfe, 0x2c, 0x25, 0x15, 0x4f, 0xdb, 0x88, 0x86, 0xf1, 0x2c, 0x4d, 0x67, 0x92, 0x7c]
        case .sonyMDR2:
            bytes = [0x95, 0x6c, 0x7b, 0x26, 0xd4, 0x9a, 0x4b, 0xa8, 0xb0, 0x3f, 0xb1, 0x7d, 0x39, 0x3c, 0xb6, 0xe2]
        }
        return IOBluetoothSDPUUID(data: Data(bytes))
    }

    func available(on device: IOBluetoothDevice) -> Bool {
        if self == .audioSink { return device.isConnected() && device.getServiceRecord(for: uuid) != nil }
        return channel(on: device) != nil
    }

    func channel(on device: IOBluetoothDevice) -> BluetoothRFCOMMChannelID? {
        var id: BluetoothRFCOMMChannelID = 0
        guard device.isConnected(), device.getServiceRecord(for: uuid)?.getRFCOMMChannelID(&id) == kIOReturnSuccess,
              id != 0 else { return nil }
        return id
    }
}

protocol DeviceAdapter {
    static var service: BluetoothService { get }
    static func advertisedName(_ data: Data) -> String?
}

enum SonyAdapter: DeviceAdapter {
    static let service = BluetoothService.sonyMDR2
    static func advertisedName(_ data: Data) -> String? {
        data.starts(with: [0x00, 0x37, 0xe5]) ? Model.wfXM6.rawValue : nil
    }

    // Only the model returned over the paired MDR channel selects a layout.
    enum Model: String {
        case wfXM6 = "WF-1000XM6", wfXM5 = "WF-1000XM5"
        case whXM6 = "WH-1000XM6", whXM5 = "WH-1000XM5"
        case linkBuds = "LINKBUDS", linkBudsS = "LINKBUDS S"
        case linkBudsFit = "LINKBUDS FIT", linkBudsOpen = "LINKBUDS OPEN"

        init?(reported: String) {
            let name = reported.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            switch name {
            case "WF-L900": self = .linkBuds
            case "WF-LS900N": self = .linkBudsS
            case "WF-LS910N": self = .linkBudsFit
            case "WF-L910": self = .linkBudsOpen
            default: self.init(rawValue: name)
            }
        }

        var headphones: Bool { self == .whXM5 || self == .whXM6 }
        var extendedControls: Bool { self == .wfXM6 }
        var allowsLDAC: Bool { self == .wfXM6 }
    }
}

struct DeviceProfile: Equatable {
    static let adapters: [any DeviceAdapter.Type] = [SonyAdapter.self, GenericBluetoothAdapter.self]
    let services: Set<BluetoothService>
    var fastPair: Bool { services.contains(.fastPair) }
    var sony: Bool { services.contains(SonyAdapter.service) }
    var genericHeadset: Bool { services.contains(.audioSink) && !sony && !fastPair }
    var canMonitor: Bool { fastPair || Self.adapters.contains { services.contains($0.service) } }

    // SDP records may arrive separately while the same route settles.
    // A late, partial response must never demote a richer profile.
    func adding(_ discovered: Self) -> Self {
        Self(services: services.union(discovered.services))
    }

    static func detect(on device: IOBluetoothDevice) -> Self {
        let services = [.fastPair] + adapters.map { $0.service }
        return Self(services: Set(services.filter { $0.available(on: device) }))
    }

    static func advertisedName(_ data: Data) -> String? {
        adapters.lazy.compactMap { $0.advertisedName(data) }.first
    }
}
