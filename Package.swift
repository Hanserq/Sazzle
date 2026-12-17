// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Sazzle",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "Sazzle", targets: ["Sazzle"]),
        .executable(name: "sazzle-ai", targets: ["SazzleAI"]),
        .executable(name: "SazzleVerify", targets: ["SazzleVerify"])
    ],
    targets: [
        .target(
            name: "SazzleCore",
            path: "Sources/SazzleCore",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Carbon"),
                .linkedFramework("UniformTypeIdentifiers"),
                .linkedFramework("ImageIO"),
                .linkedFramework("CoreImage"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("CoreVideo"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("VideoToolbox"),
                .linkedFramework("PDFKit"),
                .linkedFramework("Vision"),
                .linkedFramework("CoreML"),
                .linkedFramework("NaturalLanguage"),
                .linkedFramework("Speech"),
                .linkedLibrary("compression"),
                .linkedFramework("CryptoKit"),
                .linkedFramework("WebKit")
            ]
        ),
        .executableTarget(
            name: "Sazzle",
            dependencies: ["SazzleCore"],
            path: "Sources/Sazzle",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .executableTarget(
            name: "SazzleAI",
            path: "Sources/SazzleAI",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .executableTarget(
            name: "SazzleVerify",
            dependencies: ["SazzleCore"],
            path: "Sources/SazzleVerify",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        )
    ]
)
