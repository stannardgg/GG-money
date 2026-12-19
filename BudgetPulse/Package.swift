// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "BudgetPulse",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "BudgetPulse", targets: ["BudgetPulse"])
    ],
    targets: [
        .executableTarget(
            name: "BudgetPulse",
            path: "Sources/BudgetPulse",
            resources: [
                .copy("Resources/AppIcon.jpg")
            ],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("CoreData"),
                .linkedFramework("Charts"),
                .linkedFramework("Security"),
                .linkedFramework("Network"),
                .linkedFramework("Carbon"),
                .linkedLibrary("sqlite3")
            ]
        )
    ],
    swiftLanguageModes: [.v5]
)
