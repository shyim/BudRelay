import SwiftUI
import CoreBluetooth
import CryptoKit
import UserNotifications

@main
struct BudRelayApp: App {
    @StateObject private var service = EarbudService.shared
    private var scanner: FastPairManager { service.scanner }
    private var audio: DeviceManager { service.audio }
    private var sony: SonyControls { service.sony }
    @StateObject private var navigation = Navigation()
    @AppStorage("showMenuExtra") private var showMenuExtra = true

    #if BUDRELAY_UPDATES
    @ObservedObject private var updates = Updates.shared
    #endif

    var body: some Scene {
        Window("Audio Devices", id: "audio") {
            ContentView()
                .environmentObject(scanner)
                .environmentObject(audio)
                .environmentObject(sony)
                .environmentObject(service.switching)
                .environmentObject(service.history)
                .environmentObject(service.connection)
                .environmentObject(navigation)
                #if BUDRELAY_LDAC
                .environmentObject(service.ldac)
                #endif
        }
        .defaultSize(width: 732, height: 452)
        .windowResizability(.contentMinSize)
        .commands {
            CommandMenu("Device") { deviceCommands }
            #if BUDRELAY_UPDATES
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…", action: updates.check).disabled(!updates.canCheck)
            }
            #endif
        }

        Window("Device Info", id: "info") {
            DeviceInfoView(audio: audio, scanner: scanner, sony: sony, history: service.history)
                .environmentObject(service.connection)
        }
        .defaultSize(width: 492, height: 540)
        .windowResizability(.contentMinSize)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)

        Window("Earbud Settings", id: "earbuds") {
            EarbudSettingsView(audio: audio, scanner: scanner, sony: sony, profiles: service.profiles)
        }
        .defaultSize(width: 558, height: 504)
        .windowResizability(.contentMinSize)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)

        Window("Customize Sound", id: "sound") {
            SoundEditor(audio: audio, scanner: scanner, sony: sony)
        }
        .windowResizability(.contentSize)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)

        Window("Find My Earbuds", id: "find") {
            FindEarbuds(audio: audio, scanner: scanner, sony: sony)
        }
        .windowResizability(.contentSize)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)

        Settings {
            SettingsView(switching: service.switching, shortcuts: service.shortcuts)
                .environmentObject(sony)
                .environmentObject(service.connection)
                .environmentObject(service.history)
                #if BUDRELAY_LDAC
                .environmentObject(service.ldac)
                #endif
        }

        MenuBarExtra(isInserted: $showMenuExtra) {
            SoundMenu(audio: audio, scanner: scanner, sony: sony, navigation: navigation)
                .environmentObject(scanner)
                .environmentObject(service.switching)
                .environmentObject(service.history)
                .environmentObject(service.connection)
                #if BUDRELAY_LDAC
                .environmentObject(service.ldac)
                #endif
        } label: {
            MenuIcon(audio: audio, batteries: service.menuBattery)
        }
        .menuBarExtraStyle(.window)
    }

    private var deviceCommands: some View {
        DeviceCommands(audio: audio, scanner: scanner, sony: sony, navigation: navigation, switching: service.switching)
            .environmentObject(service.connection)
            #if BUDRELAY_LDAC
            .environmentObject(service.ldac)
            #endif
    }
}

private struct MenuIcon: View {
    @ObservedObject var audio: DeviceManager
    let batteries: Batteries

    var body: some View {
        if audio.output?.canMonitor == true, !audio.ldacActive, let level = batteries.menuLevel {
            Image(nsImage: Self.statusImage(level, charging: batteries.isCharging, single: batteries.headphones != nil))
                .accessibilityLabel("BudRelay, \(batteries.description)")
                .help(batteries.description)
        } else {
            Label("BudRelay", systemImage: (batteries != Batteries() && batteries.headphones == nil) || audio.ldacActive ? "earbuds" : "headphones")
        }
    }

    // MenuBarExtra can drop a separate Text beside an image. Make one
    // template so macOS applies the right color on any menu bar background.
    static func statusImage(_ level: Int, charging: Bool, single: Bool) -> NSImage {
        let label = NSAttributedString(string: "\(level)%", attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium),
            .foregroundColor: NSColor.black
        ])
        let size = label.size()
        let width = ceil(size.width) + (charging ? 36 : 22)
        let image = NSImage(size: NSSize(width: width, height: 18), flipped: false) { rect in
            func symbol(_ name: String, x: CGFloat, size: CGFloat) {
                NSImage(systemSymbolName: name, accessibilityDescription: nil)?
                    .withSymbolConfiguration(.init(pointSize: size, weight: .medium))?
                    .draw(at: NSPoint(x: x, y: floor((rect.height - size) / 2)), from: .zero,
                          operation: .sourceOver, fraction: 1)
            }
            symbol(single ? "headphones" : "earbuds", x: 0, size: 15)
            label.draw(at: NSPoint(x: 22, y: floor((rect.height - size.height) / 2)))
            if charging { symbol("bolt.fill", x: rect.width - 12, size: 11) }
            return true
        }
        image.isTemplate = true
        return image
    }
}

final class Navigation: ObservableObject {
    @Published var browsing = false

    @MainActor
    func showDevices(_ browse: Bool, using openWindow: OpenWindowAction) {
        browsing = browse
        openWindow(id: "audio")
        NSApp.activate()
    }

    static func bluetoothSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings")!)
    }

    static func soundSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension")!)
    }

    static func bluetoothPrivacy() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth")!)
    }
}

struct ContentView: View {
    @EnvironmentObject private var scanner: FastPairManager
    @EnvironmentObject private var audio: DeviceManager
    @EnvironmentObject private var sony: SonyControls
    @EnvironmentObject private var navigation: Navigation
    @Environment(\.openWindow) private var openWindow
    @State private var minimized = false

    private var showsAudio: Bool { (audio.output != nil || audio.ldacActive) && !navigation.browsing }

    var body: some View {
        Group {
            if showsAudio {
                if let output = audio.output {
                    AudioView(output: output)
                } else {
                    #if BUDRELAY_LDAC
                    LDACConnecting(audio: audio, sony: sony)
                        .frame(maxWidth: 290)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    #endif
                }
            } else {
                DeviceBrowser()
            }
        }
        #if BUDRELAY_LDAC
        .safeAreaInset(edge: .bottom, spacing: 0) { LDACFailure() }
        #endif
        .frame(minWidth: 364, maxWidth: .infinity, minHeight: 346, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
        .navigationTitle(showsAudio ? "Audio Controls" : "Audio Devices")
        .toolbar {
            if showsAudio {
                if audio.output?.canMonitor == true {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Device Info", systemImage: "info.circle") { openWindow(id: "info") }
                            .help("Device Info (⌘5)")
                    }
                }
                if sony.canFind(audio.output) {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Find My Earbuds", systemImage: "dot.radiowaves.left.and.right") {
                            openWindow(id: "find")
                        }
                        .help("Find My Earbuds")
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("Devices", systemImage: "headphones") { navigation.browsing = true }
                        .labelStyle(.titleAndIcon)
                        .help("Show Audio Devices")
                }
            } else {
                ToolbarItem(placement: .primaryAction) { ScanButton(scanner: scanner) }
            }
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    if sony.extendedControls && !audio.ldacActive {
                        Button("Earbud Settings…") { openWindow(id: "earbuds") }
                        Divider()
                    }
                    Button("Bluetooth Settings…", action: Navigation.bluetoothSettings)
                    Button("Sound Settings…", action: Navigation.soundSettings)
                } label: {
                    Label("More Settings", systemImage: "ellipsis")
                }
                .menuIndicator(.hidden)
                .help("Earbud, Bluetooth and Sound Settings")
            }
        }
        .onChange(of: audio.output) { navigation.browsing = false }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didMiniaturizeNotification)) { _ in minimized = true }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didDeminiaturizeNotification)) { _ in minimized = false }
        .sonyControls(sony, for: .window, output: showsAudio && !minimized ? audio.output : nil,
                      bluetooth: scanner.bluetoothState)
    }
}

extension View {
    func sonyControls(_ sony: SonyControls, for surface: SonyControls.Surface,
                      output: BluetoothOutput?, bluetooth: CBManagerState) -> some View {
        let target = bluetooth == .poweredOn && output?.canMonitor == true ? output : nil
        return self
            .task(id: target) { sony.observe(target, from: surface) }
            .onDisappear { sony.observe(nil, from: surface) }
    }
}

struct ScanButton: View {
    @ObservedObject var scanner: FastPairManager

    var body: some View {
        Button(scanner.isScanning ? "Stop Scan" : "Scan", systemImage: scanner.isScanning ? "stop.fill" : "antenna.radiowaves.left.and.right") {
            if scanner.isScanning { scanner.stopScanning() } else { scanner.startScanning() }
        }
        .disabled(scanner.bluetoothState != .poweredOn)
        .labelStyle(.titleAndIcon)
        .help(scanner.isScanning ? "Stop scanning for devices" : "Scan for nearby Fast Pair devices")
    }
}

struct DeviceBrowser: View {
    @EnvironmentObject private var connection: EarbudConnection
    @EnvironmentObject private var history: DeviceHistory
    @EnvironmentObject private var scanner: FastPairManager
    @EnvironmentObject private var audio: DeviceManager
    @EnvironmentObject private var navigation: Navigation

    var body: some View {
        let saved = connection.destination != nil && !audio.ldacActive && audio.output?.canMonitor != true
        let nearby = scanner.discoveredDevices.filter {
            $0.name != audio.output?.displayName && !(saved && $0.name == connection.destination?.target.name)
        }
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if let output = audio.output {
                    HStack(spacing: 14) {
                        if output.isLDAC || (!history.reports(for: output).isEmpty && !history.profile.singleBattery) {
                            EarbudPair(size: 29)
                        } else {
                            Image(systemName: "headphones").font(.largeTitle)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text(history.title(for: output)).font(.title3.bold()).lineLimit(1)
                            Text(output.isLDAC ? "Active output · LDAC" : "Active output").foregroundStyle(Color.signal)
                        }
                        Spacer()
                        Button("Controls") { navigation.browsing = false }
                            .buttonStyle(.borderedProminent)
                    }
                    .padding(16)
                    .background(.quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 18))
                }
                if saved {
                    RememberedEarbuds()
                        .padding(16)
                        .background(.quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 18))
                }
                if nearby.isEmpty {
                    discoveryState
                } else {
                    HStack {
                        Text("Nearby Devices").font(.title2.bold())
                        if scanner.isScanning { ProgressView().controlSize(.small) }
                    }
                    ForEach(nearby) { device in
                        HStack(spacing: 16) {
                            Image(systemName: device.icon).font(.title2).accessibilityHidden(true)
                            Text(device.name).font(.headline)
                            Spacer()
                            Button("Pair in Settings…", action: Navigation.bluetoothSettings)
                                .accessibilityLabel("Pair \(device.name) in Bluetooth Settings")
                        }
                        Divider()
                    }
                }
            }
            .frame(maxWidth: 560)
            .padding(24)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private var discoveryState: some View {
        let state = scanner.bluetoothState
        let waiting = state == .unknown || state == .resetting || scanner.isScanning
        return VStack(spacing: 12) {
            if audio.output == nil && connection.destination == nil {
                EarbudPair(size: 72).padding(.bottom, 4)
            }
            HStack(spacing: 8) {
                if waiting { ProgressView().controlSize(.small) }
                Text(title).font(.title2.bold())
            }
            Text(hint).foregroundStyle(Color.detail).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: 340)
            HStack {
                if state == .unauthorized {
                    Button("Allow Bluetooth Access…", action: Navigation.bluetoothPrivacy)
                } else {
                    Button("Bluetooth Settings…", action: Navigation.bluetoothSettings)
                    if audio.output == nil { Button("Sound Settings…", action: Navigation.soundSettings) }
                }
            }
            .padding(.top, 4)
        }
        .padding(.vertical, audio.output == nil ? 18 : 4)
        .frame(maxWidth: .infinity)
    }

    private var title: String {
        switch scanner.bluetoothState {
        case .poweredOn:
            if scanner.isScanning { return "Looking for Nearby Devices…" }
            return audio.output == nil && connection.destination == nil ? "No Nearby Devices" : "No Other Devices Found"
        case .poweredOff: return "Bluetooth Is Off"
        case .unauthorized: return "Bluetooth Access Needed"
        case .unsupported: return "Bluetooth Unavailable"
        default: return "Checking Bluetooth…"
        }
    }

    private var hint: String {
        switch scanner.bluetoothState {
        case .poweredOn:
            if scanner.isScanning { return "Put your headphones in pairing mode and keep them near your Mac." }
            if audio.output != nil || connection.destination != nil { return "Put another device in pairing mode, then choose Scan." }
            return "Put your headphones in pairing mode, then choose Scan. Already connected? Select them as your sound output."
        case .poweredOff: return "Turn on Bluetooth in System Settings to find headphones."
        case .unauthorized: return "Allow BudRelay to use Bluetooth in Privacy & Security to find and control headphones."
        case .unsupported: return "This Mac can’t scan for Bluetooth devices."
        default: return "Your Mac is getting Bluetooth ready."
        }
    }
}

// MARK: - Crypto Extensions
extension Data {
    func aesEncrypt(key: SymmetricKey) throws -> Data {
        let sealedBox = try AES.GCM.seal(self, using: key)
        return sealedBox.combined ?? Data()
    }

    func aesDecrypt(key: SymmetricKey) throws -> Data {
        let sealedBox = try AES.GCM.SealedBox(combined: self)
        return try AES.GCM.open(sealedBox, using: key)
    }
}

// MARK: - Fast Pair Crypto Helper
class FastPairCrypto {
    static func deriveSharedSecret(privateKey: P256.KeyAgreement.PrivateKey, publicKey: P256.KeyAgreement.PublicKey) throws -> SharedSecret {
        return try privateKey.sharedSecretFromKeyAgreement(with: publicKey)
    }

    static func generateKeyPair() -> P256.KeyAgreement.PrivateKey {
        return P256.KeyAgreement.PrivateKey()
    }

    static func performHandshake(with devicePublicKey: Data) throws -> (SymmetricKey, Data) {
        let privateKey = generateKeyPair()
        let publicKey = privateKey.publicKey

        let deviceKey = try P256.KeyAgreement.PublicKey(rawRepresentation: devicePublicKey)
        let sharedSecret = try deriveSharedSecret(privateKey: privateKey, publicKey: deviceKey)

        let symmetricKey = sharedSecret.hkdfDerivedSymmetricKey(
            using: SHA256.self,
            salt: Data(),
            sharedInfo: Data(),
            outputByteCount: 32
        )

        return (symmetricKey, publicKey.rawRepresentation)
    }
}
