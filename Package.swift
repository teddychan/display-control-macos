// swift-tools-version: 6.1
import PackageDescription

let package = Package(
    name: "DisplayControl",
    defaultLocalization: "en",
    platforms: [.macOS("26")],
    dependencies: [
        // The pin form every Dragon app uses. Package.resolved is committed, so builds resolve
        // exactly this tag until the pin is bumped. CONFORMANCE §R10 fails a pin behind the
        // newest dragon-kit tag.
        .package(url: "https://github.com/teddychan/dragon-kit.git", from: "4.5.1"),
    ],
    targets: [
        .executableTarget(
            name: "DisplayControl",
            dependencies: [
                .product(name: "DragonKit", package: "dragon-kit"),
                .product(name: "DragonKitUpdates", package: "dragon-kit"),
            ],
            // The app's own Localizable.strings, resolved at runtime through AppResources.
            resources: [.process("Resources")],
            // The packaged app carries Sparkle.framework in Contents/Frameworks; without this
            // rpath dyld looks in Contents/MacOS and the app crashes at launch.
            linkerSettings: [
                .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@loader_path/../Frameworks"])
            ]
        ),
        .testTarget(
            name: "DisplayControlTests",
            dependencies: ["DisplayControl"]
        ),
    ]
)
