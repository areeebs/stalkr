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
        MenuBarExtra {
            ContentView()
                .environmentObject(state)
                .frame(width: 420, height: 560)
        } label: {
            finStatusImage(color: hasCriticalAlert ? .red : .chip)
        }
        .menuBarExtraStyle(.window)
    }
}
