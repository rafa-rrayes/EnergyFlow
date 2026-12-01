// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "EnergyFlow",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "EnergyFlow", targets: ["EnergyFlow"])
    ],
    targets: [
        .executableTarget(
            name: "EnergyFlow",
            path: "Sources/EnergyFlow",
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("ServiceManagement")
            ]
        )
    ]
)
