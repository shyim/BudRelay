import SwiftUI
import CoreBluetooth

struct FindEarbuds: View {
    @ObservedObject var audio: DeviceManager
    @ObservedObject var scanner: FastPairManager
    @ObservedObject var sony: SonyControls
    @StateObject private var locator = EarbudLocator()
    @State private var selection = EarbudTarget.both
    @State private var confirm = false
    @State private var method = EarbudLocator.Mode.offline

    private var output: BluetoothOutput? {
        scanner.bluetoothState == .poweredOn && sony.canFind(audio.output) ? audio.output : nil
    }
    private var batteries: Batteries { locator.batteries ?? sony.settings.batteries }
    private func canPlay(_ target: EarbudTarget) -> Bool {
        target.available(mask: locator.active, batteries: batteries, bothRemoved: sony.bothRemoved) &&
        target.available(mask: locator.active, batteries: sony.settings.batteries, bothRemoved: sony.bothRemoved)
    }

    var body: some View {
        VStack(spacing: 16) {
            EarbudPair(batteries: batteries, showCharge: output != nil, size: 76)
            if let output, locator.mode != .offline {
                Text(output.name).font(.title2.bold())
                Picker("Play sound on", selection: $selection) {
                    ForEach(EarbudTarget.allCases) { target in
                        Text(target.label).tag(target).disabled(!canPlay(target))
                    }
                }
                .labelsHidden().pickerStyle(.segmented)
                .disabled(locator.playing != nil || locator.mode == .checking)
                Text(hint)
                    .foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                if locator.playing != nil {
                    Button("Stop Sound", systemImage: "stop.fill", action: locator.stop)
                        .buttonStyle(.borderedProminent).tint(.red)
                        .keyboardShortcut(.cancelAction)
                } else {
                    Button("Play Sound…", systemImage: "speaker.wave.2.fill") {
                        method = locator.mode
                        confirm = true
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!canPlay(selection) || locator.mode == .checking || (locator.mode == .audio && audio.volume == 0))
                    .alert("Are both earbuds out of your ears?", isPresented: $confirm) {
                        Button("Cancel", role: .cancel) {}
                        Button("Play Sound", role: .destructive) {
                            locator.confirm(selection, on: output, using: method, sony: sony)
                        }
                    } message: {
                        Text("Remove both earbuds before continuing. The sound can be loud and may play in both earbuds. It stops after five seconds.")
                    }
                }
            } else {
                Text("Connect compatible earbuds and select it as your Mac’s sound output.")
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                Button("Sound Settings…", action: Navigation.soundSettings)
            }
        }
        .controlSize(.large)
        .padding(24)
        .frame(width: 356)
        .fixedSize(horizontal: false, vertical: true)
        .sonyControls(sony, for: .finder, output: audio.output, bluetooth: scanner.bluetoothState)
        .task(id: output) {
            confirm = false
            locator.open(output, stream: sony.fastPair)
        }
        .onChange(of: canPlay(selection)) {
            if !canPlay(selection) {
                confirm = false
                locator.stop()
                if let available = EarbudTarget.allCases.first(where: canPlay) { selection = available }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in locator.close() }
        .onDisappear { confirm = false; locator.close() }
    }

    private var hint: String {
        if locator.mode == .checking { return "Checking which earbuds are available…" }
        if sony.bothRemoved == false { return "Remove both earbuds before playing a sound." }
        if !canPlay(selection) { return "These earbuds are charging or unavailable." }
        if let message = locator.message { return message }
        if locator.playing != nil { return "Playing a sound for five seconds…" }
        if locator.mode == .audio {
            if audio.volume == 0 { return "This Mac’s volume is at zero. Raise it slightly to play a sound." }
            return "Plays a short tone from this Mac at the current volume. Keep both earbuds out of your ears."
        }
        switch locator.active {
        case 1: return "Only the right earbud is active."
        case 2: return "Only the left earbud is active."
        default: return "Both earbuds are active. Remove them before ringing."
        }
    }
}
