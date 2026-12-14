// swift-tools-version: 6.0
import PackageDescription

// A portable harness for the same core and XCTest files used by XcodeGen.
let package = Package(
    name: "PengAlarm",
    platforms: [.macOS(.v14), .iOS("26.0")],
    targets: [
        .target(name: "PengAlarm", path: "Sources/Core"),
        .testTarget(name: "PengAlarmTests", dependencies: ["PengAlarm"], path: "Tests"),
    ]
)
