import SwiftUI

@main
struct PixPressApp: App {
    var body: some Scene {
        WindowGroup("PixPress") {
            CodecStatusView()
                .frame(minWidth: 720, minHeight: 460)
                .preferredColorScheme(.dark)
        }
        .windowStyle(.hiddenTitleBar)
        .windowToolbarStyle(.unifiedCompact)
    }
}
