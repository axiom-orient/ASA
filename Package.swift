// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ASA",
    platforms: [
        .iOS(.v13),
        .macOS(.v14)
    ],
    products: [
        .library(name: "ASACoreKit", targets: ["ASACore"]),
        .library(name: "ASARuntimeKit", targets: ["ASARuntime"]),
        .library(name: "ASAApplicationKit", targets: ["ASAApplication"]),
        .library(name: "ASALocalAdapters", targets: ["ASALocalAdapters"]),
        .library(name: "ASA", targets: ["ASA"]),
        .executable(name: "asa", targets: ["ASACommand"])
    ],
    dependencies: [
        .package(url: "https://github.com/axiom-orient/providers-soa.git", exact: "0.2.0")
    ],
    targets: [
        .target(name: "ASACore"),
        .target(name: "ASARuntime", dependencies: ["ASACore"]),
        .target(name: "ASAApplication", dependencies: ["ASACore"]),
        .target(name: "ASASoaCLIKit", dependencies: [.product(name: "soaKit", package: "providers-soa")]),
        .target(name: "ASALocalAdapters", dependencies: ["ASACore"]),
        .target(name: "ASAAdapters", dependencies: ["ASACore", .product(name: "soaKit", package: "providers-soa"), "ASALocalAdapters"]),
        .target(name: "ASA", dependencies: ["ASACore", "ASARuntime", "ASAApplication", "ASALocalAdapters", "ASAAdapters", .product(name: "soaKit", package: "providers-soa")]),
        .executableTarget(name: "ASACommand", dependencies: ["ASACore", "ASARuntime", "ASAApplication", "ASALocalAdapters", "ASAAdapters", "ASASoaCLIKit", .product(name: "soaKit", package: "providers-soa")]),
        .testTarget(name: "ASATests", dependencies: ["ASA"]),
        .testTarget(name: "ASACoreTests", dependencies: ["ASACore"]),
        .testTarget(name: "ASARuntimeTests", dependencies: ["ASARuntime"]),
        .testTarget(name: "ASAApplicationTests", dependencies: ["ASAApplication", "ASACore", "ASARuntime"]),
        .testTarget(name: "ASAAdaptersTests", dependencies: ["ASAAdapters", "ASALocalAdapters", "ASACore", .product(name: "soaKit", package: "providers-soa")]),
        .testTarget(name: "ASASoaCLIKitTests", dependencies: ["ASASoaCLIKit"]),
        .testTarget(name: "ASACommandTests", dependencies: ["ASACommand", "ASASoaCLIKit", .product(name: "soaKit", package: "providers-soa")])
    ],
    swiftLanguageModes: [.v6]
)
