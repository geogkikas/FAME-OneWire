import SwiftUI
import OneWireCore

@main
struct OneWireViewerApp: App {
    var body: some Scene {
        WindowGroup {
            Text("OneWireViewer for macOS (libusb \(OneWireCoreInfo.libusbVersion))")
                .padding()
        }
    }
}
