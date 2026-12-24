import Combine
import Foundation

@MainActor
final class EarbudLocator: ObservableObject {
    enum Mode { case checking, native, audio, offline }

    @Published private(set) var mode = Mode.offline
    @Published private(set) var active: UInt8?
    @Published private(set) var playing: EarbudTarget?
    @Published private(set) var message: String?
    @Published private(set) var batteries: Batteries?

    private var output: BluetoothOutput?
    private var channel: FastPairSession?
    private var timeout: Task<Void, Never>?
    private var safetyStop: Task<Void, Never>?
    private let tone = LocatorTone()

    func open(_ output: BluetoothOutput?, stream: FastPairSession) {
        close()
        guard let output, output.connectedDevice != nil else { return }
        self.output = output
        mode = .checking
        channel = stream
        timeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { self?.useMacAudio() }
        }
        stream.startFinder(output, receive: { [weak self] in self?.receive($0) },
                           failure: { [weak self] in self?.useMacAudio() })
    }

    func close() {
        stop()
        timeout?.cancel()
        channel?.stopFinder()
        channel = nil
        active = nil
        batteries = nil
        output = nil
        message = nil
        mode = .offline
    }

    private func useMacAudio() {
        if playing != nil { message = "The earbuds didn’t confirm the ring. Try a sound from this Mac." }
        stop()
        timeout?.cancel()
        channel?.stopFinder()
        channel = nil
        mode = .audio
    }

    private func receive(_ event: FastPairStream.Event) {
        switch event {
        case .active(let mask):
            if mode == .checking {
                timeout?.cancel()
                mode = .native
            }
            active = mask
            if let playing, playing.rawValue & mask != playing.rawValue { stop() }
        case .battery(let values):
            batteries = values
        case .accepted(let mask):
            guard let playing else { return }
            if mask == playing.rawValue { timeout?.cancel() } else { stop() }
        case .rejected(let reason):
            guard playing != nil else { return }
            if reason == 0 { useMacAudio() }
            else {
                stop()
                message = "The earbuds declined the ring. Check that both earbuds are out of your ears."
            }
        case .status(let payload):
            _ = channel?.send([0xff, 1, 0, UInt8(2 + payload.count), 4, 1] + payload)
            if let playing, payload.first != playing.rawValue { stop() }
        }
    }

    // Called only by the confirmation button. Revalidate the live route, status
    // and sound method in case any of them changed while the alert was open.
    func confirm(_ target: EarbudTarget, on expected: BluetoothOutput, using method: Mode, sony: SonyControls) {
        guard playing == nil, output == expected, method == mode, mode == .native || mode == .audio,
              sony.canFind(expected), expected.isCurrent, expected.connectedDevice != nil, mode != .audio || expected.volume != 0,
              target.available(mask: active, batteries: sony.settings.batteries, bothRemoved: sony.bothRemoved),
              target.available(mask: active, batteries: batteries ?? sony.settings.batteries, bothRemoved: sony.bothRemoved)
        else { message = "The connection or earbud status changed. Check the earbuds and try again."; return }
        message = nil
        playing = target
        safetyStop = Task { [weak self] in
            try? await Task.sleep(for: .seconds(FastPairStream.seconds))
            if !Task.isCancelled { self?.stop() }
        }
        if mode == .native {
            timeout = Task { [weak self] in
                try? await Task.sleep(for: .seconds(1))
                if !Task.isCancelled { self?.useMacAudio() }
            }
            if channel?.send(FastPairStream.ring(target)) != true { useMacAudio() }
        } else if !tone.start(target, on: expected) {
            stop()
            message = "Couldn’t play a sound through these earbuds. Check Sound Settings."
        }
    }

    func stop() {
        guard playing != nil else { return }
        playing = nil
        safetyStop?.cancel()
        timeout?.cancel()
        tone.stop()
        if mode == .native { _ = channel?.send(FastPairStream.stop) }
    }
}
