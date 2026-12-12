// swift-tools-version: 6.0
import Foundation
import PackageDescription

let infoPlist = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .appendingPathComponent("Resources/Info.plist").path

let package = Package(
    name: "mac-calendar-reminders-cli",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "macagenda", targets: ["MacAgenda"])],
    dependencies: [
        .package(url: "https://github.com/apple/swift-argument-parser.git", from: "1.5.0")
    ],
    targets: [
        .target(name: "AgendaCore"),
        .target(name: "AgendaEventKit", dependencies: ["AgendaCore"]),
        .executableTarget(
            name: "MacAgenda",
            dependencies: [
                "AgendaCore", "AgendaEventKit",
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
            ],
            linkerSettings: [
                .unsafeFlags([
                    "-Xlinker", "-sectcreate", "-Xlinker", "__TEXT",
                    "-Xlinker", "__info_plist", "-Xlinker", infoPlist,
                ])
            ]
        ),
        .testTarget(name: "AgendaCoreTests", dependencies: ["AgendaCore"]),
        .testTarget(name: "AgendaEventKitTests", dependencies: ["AgendaCore", "AgendaEventKit"]),
    ]
)
