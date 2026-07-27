// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "Lilly",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Lilly", targets: ["Lilly"])
    ],
    targets: [
        .systemLibrary(name: "CSQLite"),
        .executableTarget(
            name: "Lilly",
            dependencies: ["CSQLite"],
            linkerSettings: [
                .linkedFramework("CoreServices"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("UserNotifications")
            ]
        ),
        .testTarget(name: "LillyTests", dependencies: ["Lilly"])
    ]
)

