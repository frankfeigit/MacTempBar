// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "MacTempBar",
    platforms: [
        .macOS(.v13),
    ],
    targets: [
        // C layer: all IOKit / private API calls live here.
        .target(
            name: "CSensors",
            publicHeadersPath: "include",
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("CoreFoundation"),
            ]
        ),
        // Swift library: decoding, classification, aggregation, sampling.
        .target(
            name: "SensorCore",
            dependencies: ["CSensors"],
            resources: [.process("Resources")]
        ),
        // CLI probe tool.
        .executableTarget(
            name: "sensorprobe",
            dependencies: ["SensorCore"]
        ),
        // Menu bar app.
        .executableTarget(
            name: "MacTempBar",
            dependencies: ["SensorCore"]
        ),
        .testTarget(
            name: "SensorCoreTests",
            dependencies: ["SensorCore"]
        ),
        .testTarget(
            name: "MacTempBarTests",
            dependencies: ["MacTempBar"]
        ),
    ]
)
