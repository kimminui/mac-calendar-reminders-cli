// swift-tools-version: 6.0
import Foundation
import PackageDescription

let infoPlist = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .appendingPathComponent("Resources/Info.plist").path

let package = Package(
    name: "mac-calendar-reminders-cli",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "macagenda", targets: ["MacAgenda"])],
    targets: [
        .target(name: "AgendaCore"),
        .target(name: "AgendaEventKit", dependencies: ["AgendaCore"]),
        .executableTarget(
            name: "MacAgenda",
            dependencies: ["AgendaCore", "AgendaEventKit"],
            linkerSettings: [
                .unsafeFlags([
                    "-Xlinker", "-sectcreate", "-Xlinker", "__TEXT",
                    "-Xlinker", "__info_plist", "-Xlinker", infoPlist,
                ])
            ]
        ),
        .testTarget(name: "MacAgendaTests", dependencies: ["AgendaCore", "MacAgenda"]),
        .testTarget(name: "AgendaCoreTests", dependencies: ["AgendaCore"]),
        .testTarget(name: "AgendaEventKitTests", dependencies: ["AgendaCore", "AgendaEventKit"]),
    ]
)
