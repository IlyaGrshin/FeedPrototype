// swift-tools-version: 5.9
import PackageDescription

// Vendored from InteractiveDiamond2. The upstream test target is omitted: its Tests folder isn't included.
let package = Package(
    name: "GramDiamond",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "GramDiamond", targets: ["GramDiamond"])],
    targets: [
        .target(name: "GramDiamond", resources: [.process("Diamond.metal")])
    ]
)
