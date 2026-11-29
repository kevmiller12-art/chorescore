// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "ChoreScoreKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "ChoreScoreKit", targets: ["ChoreScoreKit"])
    ],
    targets: [
        .target(name: "ChoreScoreKit"),
        .testTarget(name: "ChoreScoreKitTests", dependencies: ["ChoreScoreKit"])
    ]
)
