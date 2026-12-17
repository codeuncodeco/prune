// swift-tools-version: 5.10
import PackageDescription

// The Rust engine is built first by scripts/build.sh (or `cargo build --release` in engine/).
let engine = Context.packageDirectory + "/../engine/target/release/libprune_engine.a"

let package = Package(
    name: "Prune",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "CPrune"),
        .target(
            name: "PruneKit",
            dependencies: ["CPrune"],
            linkerSettings: [.unsafeFlags([engine])]
        ),
        .executableTarget(name: "Prune", dependencies: ["PruneKit"]),
        .executableTarget(name: "prune-cli", dependencies: ["PruneKit"]),
        .executableTarget(name: "PruneChecks", dependencies: ["PruneKit"]),
    ]
)
