import Foundation
import OneWireCore

@main
struct OneWireProbeMain {
    static func main() {
        print("OneWireProbe ready (libusb \(OneWireCoreInfo.libusbVersion))")
    }
}
