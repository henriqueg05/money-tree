// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MoneyTree",
    platforms: [.macOS(.v14), .iOS(.v17)],
    targets: [
        // What the app and the bank helper say to each other. Foundation only.
        .target(name: "BankShared"),
        // The bank helper's logic. It never sees the vault.
        .target(name: "BankKit", dependencies: ["BankShared"]),
        .executableTarget(name: "BankHelper", dependencies: ["BankKit", "BankShared"]),
        // Everything that is not interface. The iPhone app will reuse this unchanged.
        .target(name: "MoneyCore", dependencies: ["BankShared"]),
        // The look and the shared pieces. Knows nothing about accounts or the vault.
        .target(name: "MoneyUI"),
        .executableTarget(name: "MoneyTree", dependencies: ["MoneyCore", "MoneyUI", "BankShared"]),
    ],
    swiftLanguageModes: [.v5]
)
