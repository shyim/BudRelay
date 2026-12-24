#if BUDRELAY_UPDATES
import Combine
import Sparkle
import SwiftUI

// Only builds with a configured HTTPS feed and signing key link Sparkle.
@MainActor
final class Updates: NSObject, ObservableObject, SPUUpdaterDelegate {
    static let shared = Updates()
    @Published private(set) var canCheck = false
    @Published private(set) var checks = false
    @Published private(set) var downloads = false
    private lazy var controller = SPUStandardUpdaterController(
        startingUpdater: false, updaterDelegate: self, userDriverDelegate: nil)

    private override init() {
        super.init()
        // Exercise the real sandboxed executable and linked framework in CI.
        // Stop before automatic checks, Bluetooth setup or any UI.
        if CommandLine.arguments.dropFirst() == ["--verify-sparkle"] {
            guard let url = controller.updater.feedURL, url.scheme == "https",
                  url.absoluteString == Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String else {
                exit(1)
            }
            print(url.absoluteString)
            exit(0)
        }
        controller.startUpdater()
        let updater = controller.updater
        updater.publisher(for: \.canCheckForUpdates).assign(to: &$canCheck)
        updater.publisher(for: \.automaticallyChecksForUpdates).assign(to: &$checks)
        updater.publisher(for: \.automaticallyDownloadsUpdates).assign(to: &$downloads)
    }

    func check() { controller.checkForUpdates(nil) }
    func enableChecks(_ value: Bool) { controller.updater.automaticallyChecksForUpdates = value }
    func enableDownloads(_ value: Bool) { controller.updater.automaticallyDownloadsUpdates = value }

    func updaterShouldRelaunchApplication(_ updater: SPUUpdater) -> Bool {
        let service = EarbudService.shared
        return !service.audio.ldacActive && !service.connection.busy && !service.sony.pending
    }
}

struct UpdateSettings: View {
    @ObservedObject var updates = Updates.shared
    var body: some View {
        Section("Software Updates") {
            Toggle("Check automatically", isOn: Binding(get: { updates.checks }, set: updates.enableChecks))
            Toggle("Download and install updates on quit", isOn: Binding(
                get: { updates.checks && updates.downloads }, set: updates.enableDownloads))
                .disabled(!updates.checks)
            Button("Check for Updates…", action: updates.check).disabled(!updates.canCheck)
        }
    }
}
#endif
