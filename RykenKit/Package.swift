// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "RykenKit",
    defaultLocalization: "zh-Hans",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "RykenProtocol", targets: ["RykenProtocol"]),
        .library(name: "RykenDevice", targets: ["RykenDevice"]),
        .library(name: "RykenData", targets: ["RykenData"]),
        .library(name: "RykenFiles", targets: ["RykenFiles"]),
        .library(name: "RykenAnalyzer", targets: ["RykenAnalyzer"]),
        .library(name: "RykenCapture", targets: ["RykenCapture"]),
        .library(name: "RykenChart", targets: ["RykenChart"]),
        .library(name: "RykenFirmware", targets: ["RykenFirmware"]),
        .executable(name: "rkprobe", targets: ["rkprobe"]),
    ],
    targets: [
        .target(name: "RykenProtocol"),
        .target(
            name: "RykenDevice",
            dependencies: ["RykenProtocol"],
            resources: [.process("Resources")],
            linkerSettings: [.linkedFramework("IOKit"), .linkedFramework("CoreFoundation")]
        ),
        .target(name: "RykenData", dependencies: ["RykenProtocol"]),
        .target(name: "RykenFiles", dependencies: ["RykenData", "RykenProtocol"], resources: [.process("Resources")]),
        .target(name: "RykenAnalyzer", resources: [.process("Resources")]),
        .target(name: "RykenCapture", dependencies: ["RykenData", "RykenDevice", "RykenProtocol"]),
        .target(name: "RykenChart", dependencies: ["RykenData"], resources: [.process("Resources")]),
        .target(name: "RykenFirmware", dependencies: ["RykenDevice"], resources: [.process("Resources")],
                linkerSettings: [.linkedFramework("DiskArbitration"), .linkedFramework("IOKit")]),
        .executableTarget(name: "rkprobe", dependencies: ["RykenDevice", "RykenProtocol"]),
        .testTarget(name: "RykenProtocolTests", dependencies: ["RykenProtocol"]),
        .testTarget(name: "RykenDeviceTests", dependencies: ["RykenDevice"]),
        .testTarget(name: "RykenDataTests", dependencies: ["RykenData", "RykenProtocol"]),
        .testTarget(name: "RykenAnalyzerTests", dependencies: ["RykenAnalyzer"]),
        .testTarget(name: "RykenCaptureTests", dependencies: ["RykenCapture", "RykenData", "RykenDevice", "RykenProtocol"]),
        .testTarget(name: "RykenChartTests", dependencies: ["RykenChart", "RykenData"]),
        .testTarget(name: "RykenFirmwareTests", dependencies: ["RykenFirmware"]),
        .testTarget(name: "RykenFilesTests", dependencies: ["RykenFiles", "RykenData", "RykenProtocol"]),
    ]
)
