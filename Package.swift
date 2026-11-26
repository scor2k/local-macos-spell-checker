// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SpellFix",
    platforms: [.macOS("26.0")],
    targets: [
        .executableTarget(
            name: "SpellFix",
            path: "Sources/SpellFix",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
