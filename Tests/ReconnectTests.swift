import Foundation
import IOBluetooth

func testControlRecovery() {
    var state = SonyRecovery()
    precondition(state.retryDelay(at: 0) == 0.6)
    state.receivedSettings(at: 1)
    precondition(state.retryDelay(at: 2) == 1.8)
    state.receivedSettings(at: 4)
    precondition(state.retryDelay(at: 10) == nil)
    state.receivedSettings(at: 15)
    state.receivedSettings(at: 32)
    precondition(state.retryDelay(at: 36) == 0.6)

    func pump(until condition: () -> Bool) {
        let limit = Date().addingTimeInterval(2)
        while !condition() && Date() < limit {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        precondition(condition())
    }

    // A controller lookup can wait for permission. Settings must remain
    // readable, and a late result cannot overwrite a newer radio's identity.
    let host = LocalBluetoothAddress()
    let lookup = DispatchSemaphore(value: 0)
    let waiting = DispatchSemaphore(value: 0)
    var returned = false
    host.update(powered: false) { preconditionFailure("Lookup before Bluetooth is ready") }
    host.update(powered: true) {
        precondition(!Thread.isMainThread)
        waiting.signal()
        precondition(lookup.wait(timeout: .now() + 3) == .success)
        DispatchQueue.main.async { returned = true }
        return "02-00-00-00-00-aa"
    }
    precondition(waiting.wait(timeout: .now() + 1) == .success && host.value == nil)
    host.update(powered: false)
    host.update(powered: true) { "02-00-00-00-00-bb" }
    pump { host.value == "02:00:00:00:00:BB" }
    lookup.signal()
    pump { returned }
    RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    precondition(host.value == "02:00:00:00:00:BB")
    host.update(powered: false)
    precondition(host.value == nil)

    // Reproduce an RFCOMM write that doesn't return. Its deadline and a
    // main-queue heartbeat must both run while the driver is still blocked.
    let blocked = DispatchSemaphore(value: 0)
    let started = DispatchSemaphore(value: 0)
    var failures = 0
    var pulse = false
    var sent = [UInt]()
    let writer = RFCOMMWriter(deadline: 0.12, submit: { bytes, token in
        precondition(!Thread.isMainThread && bytes.length > 0)
        if token == 1 {
            started.signal()
            precondition(blocked.wait(timeout: .now() + 3) == .success)
        }
        DispatchQueue.main.async { sent.append(token) }
        return kIOReturnSuccess
    }, onFailure: {
        precondition(Thread.isMainThread)
        failures += 1
    })
    precondition(!writer.send([]))
    precondition(writer.send([1]))
    precondition(started.wait(timeout: .now() + 1) == .success)
    precondition(writer.send([2]))
    precondition(writer.send(FastPairStream.stop, finishOnClose: true))
    DispatchQueue.main.async { pulse = true }
    pump { pulse && failures == 1 }
    precondition(sent.isEmpty && writer.timedOut && !writer.send([3]))
    writer.close()

    // A new channel must be able to write while the old one is still
    // blocked. Successful synchronous writes retire their own deadlines.
    var sequence = [UInt]()
    let good = RFCOMMWriter(deadline: 0.12, submit: { _, token in
        precondition(!Thread.isMainThread)
        DispatchQueue.main.async { sequence.append(token) }
        return kIOReturnSuccess
    }, onFailure: { failures += 1 })
    precondition(good.send([1, 2]) && good.send([3]))
    pump { sequence.count == 2 }
    RunLoop.main.run(until: Date().addingTimeInterval(0.18))
    precondition(sequence == [1, 2] && failures == 1 && good.send([4]))
    pump { sequence.count == 3 }
    good.close()
    blocked.signal()
    pump { sent.count >= 2 }
    precondition(sent == [1, 3])
    precondition(failures == 1)

    let failed = RFCOMMWriter(submit: { _, _ in kIOReturnNotOpen }, onFailure: { failures += 1 })
    precondition(failed.send([1]))
    pump { failures == 2 }
    precondition(!failed.timedOut)
    failed.close()
}
