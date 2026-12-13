// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ReTiCaBrowserCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "ReTiCaBrowserCore", targets: ["ReTiCaBrowserCore"]),
    ],
    dependencies: [
        // Same checkout ReTiCaMsgr uses.
        .package(path: "../../../pods/ReTiCA"),
        .package(url: "https://github.com/pointfreeco/swift-composable-architecture", from: "1.15.0"),
    ],
    targets: [
        .target(
            name: "ReTiCaBrowserCore",
            dependencies: [
                .product(name: "ReTiCA", package: "ReTiCA"),
                .product(name: "ReTiCATransport", package: "ReTiCA"),
                .product(name: "ReTiCAInterfaces", package: "ReTiCA"),
                .product(name: "ReTiCANode", package: "ReTiCA"),
                .product(name: "ReTiCAKeychain", package: "ReTiCA"),
                .product(name: "ComposableArchitecture", package: "swift-composable-architecture"),
            ]
        ),
        .testTarget(
            name: "ReTiCaBrowserCoreTests",
            dependencies: [
                "ReTiCaBrowserCore",
                .product(name: "ReTiCA", package: "ReTiCA"),
                .product(name: "ReTiCAInterfaces", package: "ReTiCA"),
                .product(name: "ReTiCATransport", package: "ReTiCA"),
                .product(name: "ReTiCANode", package: "ReTiCA"),
                .product(name: "ReTiCAKeychain", package: "ReTiCA"),
                .product(name: "ComposableArchitecture", package: "swift-composable-architecture"),
            ]
        ),
    ]
)
