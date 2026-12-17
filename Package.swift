// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "fm-object-clip",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "FMClipCore", targets: ["FMClipCore"]),
        .executable(name: "fmclip", targets: ["fmclip"]),
        .executable(name: "FMObjectClip", targets: ["FMObjectClip"]),
    ],
    dependencies: [
        // The in-app updater. scripts/make-app.sh copies Sparkle.framework into the app bundle.
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.10.1"),
    ],
    targets: [
        .target(name: "FMClipCore"),
        .executableTarget(name: "fmclip", dependencies: ["FMClipCore"]),
        .executableTarget(name: "FMObjectClip", dependencies: [
            "FMClipCore",
            .product(name: "Sparkle", package: "Sparkle"),
        ]),
        // The tests read Fixtures/ by path (#filePath), so it is not a resource.
        .testTarget(name: "FMClipCoreTests", dependencies: ["FMClipCore", "FMObjectClip", "fmclip"], exclude: ["Fixtures"]),
    ]
)
