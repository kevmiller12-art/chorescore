// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "ChoreScoreSupabase",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "ChoreScoreSupabase", targets: ["ChoreScoreSupabase"])
    ],
    dependencies: [
        .package(path: "../ChoreScoreKit"),
        .package(url: "https://github.com/supabase/supabase-swift.git", from: "2.20.0")
    ],
    targets: [
        .target(name: "ChoreScoreSupabase", dependencies: [
            "ChoreScoreKit",
            .product(name: "Supabase", package: "supabase-swift")
        ])
    ]
)
