// swift-tools-version: 5.9
import PackageDescription

// Telegram's News feed (the "News" tab: "For you" / "Added", Compact / Expanded) built the way Telegram builds its
// lists: a Display `ListView` of `ListViewItem`s whose nodes lay out `TextNode`s with explicit frames. Swift 5 mode,
// like Display itself and Telegram's submodules: `ListViewItemNode`'s hooks are meant to be overridden, which an
// `@MainActor` Swift 6 subclass can't do.
let package = Package(
    name: "NewsFeed",
    platforms: [.iOS("26.0")],
    products: [.library(name: "NewsFeed", targets: ["NewsFeed"])],
    dependencies: [.package(path: "../Display"), .package(path: "../PriceChart")],
    targets: [
        .target(
            name: "NewsFeed",
            dependencies: [
                .product(name: "Display", package: "Display"),
                .product(name: "AsyncDisplayKit", package: "Display"),
                .product(name: "SwiftSignalKit", package: "Display"),
                .product(name: "PriceChart", package: "PriceChart"),
            ]
        )
    ],
    swiftLanguageVersions: [.v5]
)
