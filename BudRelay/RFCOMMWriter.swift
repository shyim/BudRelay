import Foundation
import IOBluetooth

// IOBluetooth's writeAsync can post the blocking stream write to the main
// queue, even when called from a worker. Keep the synchronous write itself
// on a private serial queue so the UI and its deadline stay responsive.
final class RFCOMMWriter {
    typealias Submit = (NSMutableData, UInt) -> IOReturn

    private let queue = DispatchQueue(label: "BudRelay.RFCOMM.write", qos: .userInitiated)
    private let submit: Submit
    private let deadline: TimeInterval
    private let onFailure: () -> Void
    private var pending: [UInt: (work: DispatchWorkItem, finishOnClose: Bool)] = [:]
    private var sequence: UInt = 0
    private var closed = false
    private(set) var timedOut = false

    convenience init(channel: IOBluetoothRFCOMMChannel, onFailure: @escaping () -> Void) {
        self.init(submit: { bytes, _ in
            dispatchPrecondition(condition: .notOnQueue(.main))
            guard channel.isOpen() else { return kIOReturnNotOpen }
            return channel.writeSync(bytes.mutableBytes, length: UInt16(bytes.length))
        }, onFailure: onFailure)
    }

    init(deadline: TimeInterval = 0.8, submit: @escaping Submit, onFailure: @escaping () -> Void) {
        self.deadline = deadline
        self.submit = submit
        self.onFailure = onFailure
    }

    @discardableResult
    func send(_ data: [UInt8], finishOnClose: Bool = false) -> Bool {
        guard !closed, !data.isEmpty, data.count <= UInt16.max else { return false }
        sequence += 1
        let token = sequence
        let bytes = NSMutableData(data: Data(data))
        let work = DispatchWorkItem { [weak self, submit] in
            let result = submit(bytes, token)
            DispatchQueue.main.async { [weak self] in self?.complete(token, status: result) }
        }
        pending[token] = (work, finishOnClose)
        queue.async(execute: work)
        DispatchQueue.main.asyncAfter(deadline: .now() + deadline) { [weak self] in
            self?.complete(token, status: kIOReturnTimeout)
        }
        return true
    }

    // The first of the deadline and the worker result wins.
    private func complete(_ token: UInt, status: IOReturn) {
        guard !closed, pending[token] != nil else { return }
        if status != kIOReturnSuccess {
            timedOut = status == kIOReturnTimeout
            invalidate()
            onFailure()
            return
        }
        pending[token] = nil
    }

    private func invalidate() {
        closed = true
        for item in pending.values where !item.finishOnClose { item.work.cancel() }
    }

    func close(_ channel: IOBluetoothRFCOMMChannel? = nil, delegate: AnyObject? = nil) {
        invalidate()
        pending.removeAll()
        // Normally drain a queued finder Stop before closing. On timeout
        // the worker still owns its buffer and may need close to unblock it.
        let closer = timedOut ? DispatchQueue.global(qos: .userInitiated) : queue
        closer.async {
            channel?.setDelegate(nil)
            channel?.close()
            // The system channel does not retain its delegate.
            withExtendedLifetime(delegate) {}
        }
    }
}

// IOBluetooth delivers callbacks from several queues. Keep protocol state on
// the main queue and discard late events from a retired channel.
class RFCOMMTransport: NSObject, IOBluetoothRFCOMMChannelDelegate {
    private(set) var channel: IOBluetoothRFCOMMChannel?
    private(set) var writer: RFCOMMWriter?
    var onWriteTimeout: (() -> Void)?

    func start(_ device: IOBluetoothDevice, id: BluetoothRFCOMMChannelID) -> Bool {
        device.openRFCOMMChannelAsync(&channel, withChannelID: id, delegate: self) == kIOReturnSuccess && channel != nil
    }

    func close() {
        let old = channel
        channel = nil
        if let writer {
            writer.close(old, delegate: self)
            self.writer = nil
        } else if let old {
            DispatchQueue.global(qos: .userInitiated).async {
                old.setDelegate(nil)
                old.close()
                withExtendedLifetime(self) {}
            }
        }
    }

    func opened() {}
    func failed(_ message: String) {}
    func received(_ data: [UInt8]) {}

    func rfcommChannelOpenComplete(_ sender: IOBluetoothRFCOMMChannel!, status error: IOReturn) {
        // Leave the open callback before starting a handshake. The output
        // stream may still be waiting for its own open event.
        DispatchQueue.main.async { [weak self] in
            guard let self, let sender, sender === self.channel, self.writer == nil else { return }
            guard error == kIOReturnSuccess else {
                self.failed("Sony controls are busy. Close Sound Connect and retry.")
                return
            }
            self.writer = RFCOMMWriter(channel: sender) { [weak self] in
                if self?.writer?.timedOut == true { self?.onWriteTimeout?() }
                self?.failed("The earbud controls stopped responding.")
            }
            self.opened()
        }
    }

    func rfcommChannelClosed(_ sender: IOBluetoothRFCOMMChannel!) {
        DispatchQueue.main.async { [weak self] in
            guard let self, sender === self.channel else { return }
            self.failed("The earbud control connection closed.")
        }
    }

    func rfcommChannelData(_ sender: IOBluetoothRFCOMMChannel!, data ptr: UnsafeMutableRawPointer!, length: Int) {
        let data = Array(UnsafeRawBufferPointer(start: ptr, count: length))
        DispatchQueue.main.async { [weak self] in
            guard let self, sender === self.channel else { return }
            self.received(data)
        }
    }
}
