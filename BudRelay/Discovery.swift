import Combine
import CoreBluetooth
import Foundation
import UserNotifications

struct FastPairDevice: Identifiable, Equatable {
    let id: UUID
    let name: String

    var icon: String {
        let lower = name.lowercased()
        if lower.contains("buds") || lower.contains("pods") || lower.contains("wf-") { return "airpods" }
        return lower.contains("speaker") ? "hifispeaker" : "headphones"
    }

    static let service = CBUUID(string: "FE2C")

    // Dual-mode Swift Pair advertisements can carry the display name separately
    // from the Fast Pair model ID. They can arrive on different scan callbacks.
    static func advertisedName(_ advertisement: [String: Any]) -> String? {
        if let local = advertisement[CBAdvertisementDataLocalNameKey] as? String, !local.isEmpty { return local }
        guard let data = advertisement[CBAdvertisementDataManufacturerDataKey] as? Data,
              data.starts(with: [0x06, 0x00, 0x03, 0x02, 0x80]), data.count > 8 else { return nil }
        let field = data.dropFirst(8).prefix(while: { $0 != 0 })
        guard !field.isEmpty else { return nil }
        return String(bytes: field, encoding: .utf8)
    }
}

struct ScanResults {
    private var names: [UUID: String] = [:]
    private var matches = Set<UUID>()

    mutating func observe(id: UUID, peripheralName: String?, advertisement: [String: Any]) -> FastPairDevice? {
        if let name = FastPairDevice.advertisedName(advertisement) { names[id] = name }
        let serviceData = advertisement[CBAdvertisementDataServiceDataKey] as? [CBUUID: Data]
        let services = advertisement[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID]
        if let data = serviceData?[FastPairDevice.service], data.count >= 3 {
            if names[id] == nil, let hint = DeviceProfile.advertisedName(data) {
                names[id] = peripheralName ?? hint
            }
            matches.insert(id)
        } else if services?.contains(FastPairDevice.service) == true {
            matches.insert(id)
        }
        guard matches.contains(id) else { return nil }
        let name = names[id] ?? peripheralName ?? "Fast Pair device"
        return FastPairDevice(id: id, name: name)
    }
}

final class FastPairManager: NSObject, ObservableObject, CBCentralManagerDelegate {
    static let scanOptions = [CBCentralManagerScanOptionAllowDuplicatesKey: true]
    @Published private(set) var discoveredDevices: [FastPairDevice] = []
    @Published private(set) var isScanning = false
    @Published private(set) var bluetoothState: CBManagerState = .unknown
    private var centralManager: CBCentralManager!
    private var timer: Timer?
    private var results = ScanResults()
    var onCaseOpen: (() -> Void)?
    var watchCaseFor: String? {
        didSet {
            guard oldValue != watchCaseFor, !isScanning else { return }
            watchCase()
        }
    }

    private func watchCase() {
        guard centralManager.state == .poweredOn else { return }
        if centralManager.isScanning { centralManager.stopScan() }
        if watchCaseFor != nil {
            centralManager.scanForPeripherals(withServices: [FastPairDevice.service], options: Self.scanOptions)
        }
    }

    override init() {
        super.init()
        centralManager = CBCentralManager(delegate: self, queue: .main)
    }

    func startScanning() {
        guard bluetoothState == .poweredOn, !isScanning else { return }
        results = ScanResults()
        discoveredDevices.removeAll()
        isScanning = true
        if centralManager.isScanning { centralManager.stopScan() }
        // Fast Pair providers advertise FE2C service data. A solicited-service
        // filter excludes them on macOS, so match the advertisements ourselves.
        centralManager.scanForPeripherals(withServices: nil, options: Self.scanOptions)
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: false) { [weak self] _ in
            self?.stopScanning()
        }
    }

    func stopScanning() {
        timer?.invalidate()
        timer = nil
        if centralManager.state == .poweredOn && centralManager.isScanning { centralManager.stopScan() }
        isScanning = false
        results = ScanResults()
        watchCase()
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        LocalBluetoothAddress.shared.update(powered: central.state == .poweredOn)
        bluetoothState = central.state
        if central.state == .poweredOn {
            startScanning()
        } else {
            stopScanning()
            discoveredDevices.removeAll()
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        if let name = watchCaseFor, (FastPairDevice.advertisedName(advertisementData) ?? peripheral.name) == name,
           let serviceData = advertisementData[CBAdvertisementDataServiceDataKey] as? [CBUUID: Data],
           let data = serviceData[FastPairDevice.service], let report = BatteryAdvertisement(data), report.show {
            onCaseOpen?()
        }
        guard isScanning, let device = results.observe(id: peripheral.identifier, peripheralName: peripheral.name,
                                                       advertisement: advertisementData) else { return }
        if let index = discoveredDevices.firstIndex(where: { $0.id == device.id }) {
            if discoveredDevices[index] != device { discoveredDevices[index] = device }
            return
        }
        discoveredDevices.append(device)
        guard UserDefaults.standard.object(forKey: "showNotifications") as? Bool ?? true else { return }
        let content = UNMutableNotificationContent()
        content.title = "Fast Pair Device Found"
        content.body = "\(device.name) is nearby"
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(
            identifier: device.id.uuidString, content: content, trigger: nil
        ))
    }
}
