// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Sheafmark",
    defaultLocalization: "en",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .library(
            name: "SheafmarkCore",
            targets: ["SheafmarkCore"]
        ),
        .executable(
            name: "SheafmarkApp",
            targets: ["SheafmarkApp"]
        )
    ],
    targets: [
        .target(
            name: "SheafmarkCore",
            path: "Sources/SheafmarkCore"
        ),
        .executableTarget(
            name: "SheafmarkApp",
            dependencies: ["SheafmarkCore"],
            path: "Sources/SheafmarkApp",
            exclude: [
                "Resources/Sheafmark.entitlements",
                "Resources/AppIcon.icns"
            ],
            resources: [
                .process("Resources/PrivacyInfo.xcprivacy"),
                .process("Resources/HelpHowToUse.md"),
                .process("Resources/LegalAndLicenses.md"),
                .process("Resources/PrivacyPolicy.md"),
                .process("Resources/ThirdPartyNotices.md")
            ]
        ),
        .testTarget(
            name: "SheafmarkCoreTests",
            dependencies: ["SheafmarkCore"],
            path: "Tests/SheafmarkCoreTests"
        )
    ]
)
