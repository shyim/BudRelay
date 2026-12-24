import Foundation
import IOBluetooth

// macOS associates the cached level with the paired device. Never match
// a battery by display name, which can be shared by several headsets.
enum GenericBluetoothAdapter: DeviceAdapter {
    static let service = BluetoothService.audioSink
    static func advertisedName(_ data: Data) -> String? { nil }

    struct Reading: Equatable {
        let battery: Battery?
        let signal: Int?

        init(single: Int?, combined: Int?, rssi: Int) {
            // IOBluetooth returns 0 for components it doesn't report.
            // Without a separate validity flag it cannot confirm an empty battery.
            let value = [single, combined].compactMap { $0 }.first { (1...100).contains($0) }
            battery = value.map { Battery(UInt8($0)) }
            signal = (-126 ... -1).contains(rssi) ? rssi : nil
        }
    }

    static func read(_ target: BluetoothOutput) -> Reading? {
        guard target.isGenericHeadset, let device = target.connectedDevice else { return nil }
        // Optional, undocumented IOBluetooth getters. Check availability on
        // every OS and keep native audio usable when either getter is absent.
        func percentage(_ key: String) -> Int? {
            guard device.responds(to: NSSelectorFromString(key)) else { return nil }
            return (device.value(forKey: key) as? NSNumber)?.intValue
        }
        let value = Reading(single: percentage("batteryPercentSingle"),
                            combined: percentage("batteryPercentCombined"), rssi: Int(device.rawRSSI()))
        return device.isConnected() ? value : nil
    }
}

// The view and background snapshot can request the same reading together.
// Serialize IOBluetooth calls and invalidate stale replies on disconnect.
final class HeadsetMonitor {
    typealias Reading = GenericBluetoothAdapter.Reading
    private let queue = DispatchQueue(label: "de.shyim.BudRelay.headset", qos: .utility)
    private var request: UUID?
    private var deadline: DispatchWorkItem?

    func cancel() {
        request = nil
        deadline?.cancel()
        deadline = nil
    }

    func refresh(_ target: BluetoothOutput, completion: @escaping (Reading?) -> Void) {
        guard target.isGenericHeadset, request == nil else { return }
        let id = UUID()
        request = id
        let finish: (Reading?) -> Void = { [weak self] value in
            guard let self, self.request == id else { return }
            self.cancel()
            guard target.isCurrent else { return }
            completion(value)
        }
        let timeout = DispatchWorkItem { finish(nil) }
        deadline = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: timeout)
        queue.async {
            let value = GenericBluetoothAdapter.read(target)
            DispatchQueue.main.async { finish(value) }
        }
    }
}
