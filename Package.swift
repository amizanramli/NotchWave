// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "NotchWave",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .executable(name: "NotchWave", targets: ["NotchWave"])
    ],
    targets: [
        .executableTarget(
            name: "NotchWave",
            path: "Sources/NotchWave",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("AudioToolbox"),
                .linkedFramework("Accelerate"),
                .linkedFramework("QuartzCore"),
                .linkedFramework("ServiceManagement")
            ]
        )
    ]
)
