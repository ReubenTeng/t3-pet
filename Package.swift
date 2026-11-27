// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "T3Pet",
    platforms: [.macOS(.v15)],
    products: [.library(name: "T3PetCore", targets: ["T3PetCore"])],
    targets: [
        .target(name: "T3PetCore"),
        .executableTarget(name: "T3Pet", dependencies: ["T3PetCore"],
                          resources: [.copy("Resources/Pets"), .copy("Resources/FriendEffects.png")]),
        .testTarget(name: "T3PetCoreTests", dependencies: ["T3PetCore", "T3Pet"], resources: [.copy("Fixtures")]),
    ]
)
