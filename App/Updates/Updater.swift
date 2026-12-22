import Sparkle
import SwiftUI

/// Automatic updates (Sparkle). The feed is the appcast.xml attached to the latest GitHub release (SUFeedURL).
@MainActor
final class Updater: ObservableObject {
    static let shared = Updater()

    private let controller: SPUStandardUpdaterController
    @Published private(set) var canCheck = false

    private init() {
        // The unit tests run inside the app: they must not reach the network or show update windows.
        let testing = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        controller = SPUStandardUpdaterController(startingUpdater: !testing, updaterDelegate: nil, userDriverDelegate: nil)
        controller.updater.publisher(for: \.canCheckForUpdates).assign(to: &$canCheck)
    }

    func check() { controller.updater.checkForUpdates() }

    var checksAutomatically: Bool {
        get { controller.updater.automaticallyChecksForUpdates }
        set { objectWillChange.send(); controller.updater.automaticallyChecksForUpdates = newValue }
    }

    var installsAutomatically: Bool {
        get { controller.updater.automaticallyDownloadsUpdates }
        set { objectWillChange.send(); controller.updater.automaticallyDownloadsUpdates = newValue }
    }
}

struct CheckForUpdatesButton: View {
    @ObservedObject private var updater = Updater.shared
    var body: some View {
        Button("Check for Updates…") { updater.check() }.disabled(!updater.canCheck)
    }
}

struct UpdateSettingsView: View {
    @ObservedObject private var updater = Updater.shared
    var body: some View {
        Form {
            Section {
                Toggle("Check for updates automatically", isOn: $updater.checksAutomatically)
                Toggle("Download and install updates automatically", isOn: $updater.installsAutomatically)
                    .disabled(!updater.checksAutomatically)
                CheckForUpdatesButton()
            } footer: {
                Text("Updates come from the PixPress releases on GitHub.").foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
