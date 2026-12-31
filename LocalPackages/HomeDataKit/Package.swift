// swift-tools-version: 5.10
import PackageDescription

// HomeDataCore is SPEC.md as code: models, ids, device events and the wake rules. It has
// no Apple-only imports, so it builds and tests anywhere Swift runs.
//
// HomeDataNostr does the NIP-44/NIP-59 work through rust-nostr's Swift SDK, the
// same library (and minor version) tollbooth-dpyc verifies with. That SDK ships as
// an Apple-only binary, so the target exists only when building on an Apple OS.
var products: [Product] = [
    .library(name: "HomeDataCore", targets: ["HomeDataCore"]),
]
var dependencies: [Package.Dependency] = [
    .package(url: "https://github.com/apple/swift-crypto.git", "3.0.0"..<"5.0.0"),
]
var targets: [Target] = [
    .target(
        name: "HomeDataCore",
        dependencies: [.product(name: "Crypto", package: "swift-crypto")]
    ),
    .testTarget(name: "HomeDataCoreTests", dependencies: ["HomeDataCore"]),
]

#if canImport(Darwin)
products.append(.library(name: "HomeDataNostr", targets: ["HomeDataNostr"]))
dependencies.append(.package(url: "https://github.com/rust-nostr/nostr-sdk-swift.git", exact: "0.45.2"))
targets += [
    .target(
        name: "HomeDataNostr",
        dependencies: ["HomeDataCore", .product(name: "NostrSDK", package: "nostr-sdk-swift")]
    ),
    .testTarget(name: "HomeDataNostrTests", dependencies: ["HomeDataNostr"]),
]
#endif

let package = Package(
    name: "HomeDataKit",
    // Mac Catalyst 26.5 is the floor rust-nostr 0.45.2's Catalyst slice is built for.
    platforms: [.macOS(.v14), .iOS(.v17), .macCatalyst("26.5")],
    products: products,
    dependencies: dependencies,
    targets: targets
)
