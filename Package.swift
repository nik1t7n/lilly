// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "Lilly",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Lilly", targets: ["Lilly"])
    ],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.10.0")
    ],
    targets: [
        .systemLibrary(name: "CSQLite"),
        .executableTarget(
            name: "Lilly",
            dependencies: [
                "CSQLite",
                .product(name: "Sparkle", package: "Sparkle")
            ],
            linkerSettings: [
                .linkedFramework("CoreServices"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("UserNotifications")
            ]
        ),
        .testTarget(name: "LillyTests", dependencies: ["Lilly"])
    ]
)
