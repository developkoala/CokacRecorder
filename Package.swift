// swift-tools-version: 6.0
import PackageDescription

// QuickRecordCore: platform-independent logic (state machine, policies, storage).
//   Builds and tests on macOS and Linux.
// QuickRecord: the macOS menu bar app (AppKit, ScreenCaptureKit, Carbon hotkeys).
//   Only added when the package is evaluated on macOS.

var products: [Product] = [
    .library(name: "QuickRecordCore", targets: ["QuickRecordCore"]),
]

var targets: [Target] = [
    .target(
        name: "QuickRecordCore",
        path: "Sources/QuickRecordCore"
    ),
    .testTarget(
        name: "QuickRecordCoreTests",
        dependencies: ["QuickRecordCore"],
        path: "Tests/QuickRecordCoreTests"
    ),
]

#if os(macOS)
// The app is called CokacRecorder; its source target keeps the name QuickRecord.
products.append(.executable(name: "CokacRecorder", targets: ["QuickRecord"]))
targets.append(
    .executableTarget(
        name: "QuickRecord",
        dependencies: ["QuickRecordCore"],
        path: "Sources/QuickRecord",
        exclude: ["Resources/Info.plist", "Resources/QuickRecord.entitlements", "Resources/AppIcon", "Resources/Localized"],
        swiftSettings: [.swiftLanguageMode(.v5)]
    )
)
#endif

let package = Package(
    name: "QuickRecord",
    defaultLocalization: "en",
    platforms: [.macOS(.v15)],
    products: products,
    targets: targets
)
