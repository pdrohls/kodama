// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Kodama",
    platforms: [.macOS(.v26)],
    targets: [
        .target(name: "KodamaCore"),
        .executableTarget(
            name: "Kodama",
            dependencies: ["KodamaCore"],
            swiftSettings: [.defaultIsolation(MainActor.self)]
        ),
        .testTarget(name: "KodamaCoreTests", dependencies: ["KodamaCore"]),
    ]
)
