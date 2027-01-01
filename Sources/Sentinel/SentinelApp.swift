import SwiftUI

@main
struct SentinelApp: App {
    @StateObject private var state = AppState()

    private var hasCriticalAlert: Bool {
        state.alerts.contains(where: { $0.severity == .critical })
    }

    private func finStatusImage(color: Color) -> Image {
        let renderer = ImageRenderer(content: FinShape().fill(color).frame(width: 16, height: 15))
        renderer.scale = 2
        if let nsImage = renderer.nsImage {
            return Image(nsImage: nsImage)
        }
        return Image(systemName: "exclamationmark.triangle.fill")
    }

    var body: some Scene {
        WindowGroup("STALKR") {
            MainWindowView()
                .environmentObject(state)
                .frame(minWidth: 820, minHeight: 520)
        }
        .defaultSize(width: 980, height: 620)
        .windowStyle(.hiddenTitleBar)
        .windowToolbarStyle(.unifiedCompact)

        MenuBarExtra {
            ContentView()
                .environmentObject(state)
                .frame(width: 340, height: 440)
        } label: {
            finStatusImage(color: hasCriticalAlert ? .red : .chip)
        }
        .menuBarExtraStyle(.window)
    }
}
