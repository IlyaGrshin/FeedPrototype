// swift-tools-version: 5.9
import PackageDescription

// A price chart node for Display/AsyncDisplayKit: OHLC candles drawn as a line or as candlesticks, the
// candles growing out of the line and back, period changes morphing the line and rescaling the axis, and
// a finger scrubbing through the candles. Swift 5 mode, like Display: an `ASDisplayNode` subclass here
// overrides the node's hooks, which an `@MainActor` Swift 6 subclass can't.
//
// Telegram's own charts (`GraphCore`/`GraphUI`'s `ChartNode`) have no candlesticks and keep their renderers
// internal, so they can't be extended from outside the module; this is a small chart in their spirit
// (Core Animation layers, a display link driving the transitions) built for one asset card.
let package = Package(
    name: "PriceChart",
    platforms: [.iOS("26.0")],
    products: [.library(name: "PriceChart", targets: ["PriceChart"])],
    dependencies: [.package(path: "../Display")],
    targets: [
        .target(
            name: "PriceChart",
            dependencies: [
                .product(name: "Display", package: "Display"),
                .product(name: "AsyncDisplayKit", package: "Display"),
            ]
        )
    ],
    swiftLanguageVersions: [.v5]
)
