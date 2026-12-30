// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "OneWireViewer",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "OneWireCore", targets: ["OneWireCore"]),
        .executable(name: "OneWireProbe", targets: ["OneWireProbe"]),
        .executable(name: "OneWireViewer", targets: ["OneWireViewerApp"]),
    ],
    targets: [
        .systemLibrary(
            name: "CLibUSB",
            path: "Sources/CLibUSB",
            pkgConfig: "libusb-1.0",
            providers: [
                .brew(["libusb"])
            ]
        ),
        .target(
            name: "OneWireCore",
            dependencies: ["CLibUSB"],
            path: "Sources/OneWireCore"
        ),
        .executableTarget(
            name: "OneWireProbe",
            dependencies: ["OneWireCore"],
            path: "Sources/OneWireProbe"
        ),
        .executableTarget(
            name: "OneWireViewerApp",
            dependencies: ["OneWireCore"],
            path: "Sources/OneWireViewerApp",
            resources: [
                .process("Resources")
            ]
        ),
        .testTarget(
            name: "OneWireCoreTests",
            dependencies: ["OneWireCore"],
            path: "Tests/OneWireCoreTests"
        ),
    ]
)
