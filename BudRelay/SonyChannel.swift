import Foundation
import IOBluetooth

// One channel per active output. Only contact an already connected, paired device.
final class SonyChannel: RFCOMMTransport {
    var onMessage: ((SonyTable, [UInt8]) -> Void)?
    var onFailure: ((String) -> Void)?
    private var decoder = SonyFrame.Decoder()
    private var outgoing: [(table: SonyTable, payload: [UInt8])] = []
    private var sequence: UInt8 = 0
    private var lastReceived: UInt8?
    private var timeout: Timer?
    private var attempts = 0

    func open(_ device: IOBluetoothDevice) {
        guard let id = BluetoothService.sonyMDR2.channel(on: device) else {
            failed("Sony controls are unavailable. Reconnect your earbuds in Bluetooth settings.")
            return
        }
        guard start(device, id: id) else {
            failed("Couldn’t open Sony controls. Close Sound Connect and retry.")
            return
        }
        timeout = Timer.scheduledTimer(withTimeInterval: 6, repeats: false) { [weak self] _ in
            self?.failed("Timed out opening Sony controls. Close Sound Connect and retry.")
        }
    }

    override func close() {
        timeout?.invalidate()
        timeout = nil
        outgoing.removeAll()
        super.close()
    }

    override func failed(_ message: String) {
        close()
        onFailure?(message)
    }

    override func opened() {
        timeout?.invalidate()
        outgoing.insert((.audio, [0, 0]), at: 0)
        transmit()
    }

    func request(_ payload: [UInt8], on table: SonyTable = .audio) {
        guard channel != nil else { return }
        outgoing.append((table, payload))
        if writer != nil && outgoing.count == 1 { transmit() }
    }

    private func transmit() {
        guard let request = outgoing.first else { return }
        guard attempts < 3 else { failed("No response from the earbuds."); return }
        attempts += 1
        timeout = Timer.scheduledTimer(withTimeInterval: 0.9, repeats: false) { [weak self] _ in
            self?.transmit()
        }
        write(SonyFrame(type: request.table.rawValue, sequence: sequence, payload: request.payload))
    }

    private func write(_ frame: SonyFrame) {
        if writer?.send(frame.encoded) != true { failed("Couldn’t send a command to the earbuds.") }
    }

    override func received(_ data: [UInt8]) {
        for byte in data {
            guard channel != nil else { return }
            if let frame = decoder.consume(byte) { receive(frame) }
        }
    }

    private func receive(_ frame: SonyFrame) {
        if frame.type == 1 {
            guard frame.sequence != sequence, !outgoing.isEmpty else { return }
            timeout?.invalidate()
            sequence = frame.sequence
            attempts = 0
            outgoing.removeFirst()
            transmit()
        } else if let table = SonyTable(rawValue: frame.type) {
            write(SonyFrame(type: 1, sequence: 1 - frame.sequence, payload: []))
            guard channel != nil, lastReceived != frame.sequence else { return }
            lastReceived = frame.sequence
            onMessage?(table, frame.payload)
        }
    }
}
