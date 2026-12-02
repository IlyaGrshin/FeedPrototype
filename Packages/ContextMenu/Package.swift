// swift-tools-version: 5.9
import PackageDescription

// Telegram-iOS's context menu, reduced to the menu opened from a reference button (`ContextMenu`), with the
// modules it builds on vendored unchanged from the Telegram-iOS commit named in VENDORED: ComponentFlow,
// ComponentDisplayAdapters, MeshTransform (+ its Objective-C API header), GlassBackgroundComponent and
// LensTransition (+ the Objective-C bridge that drives UIKit's liquid morph, the one the system `UIMenu` uses
// out of a glass button). Swift 5 mode, like Display and Telegram's submodules. GPL-2.0, like Telegram-iOS.
let package = Package(
    name: "ContextMenu",
    platforms: [.iOS("26.0")],
    products: [
        .library(name: "ContextMenu", targets: ["ContextMenu"]),
        .library(name: "ComponentFlow", targets: ["ComponentFlow"]),
        .library(name: "GlassBackgroundComponent", targets: ["GlassBackgroundComponent"]),
    ],
    dependencies: [.package(path: "../Display")],
    targets: [
        // submodules/ComponentFlow
        .target(
            name: "ComponentFlow",
            dependencies: [
                .product(name: "Display", package: "Display"),
                .product(name: "UIKitRuntimeUtils", package: "Display"),
            ]
        ),
        // submodules/Components/ComponentDisplayAdapters
        .target(
            name: "ComponentDisplayAdapters",
            dependencies: [
                .product(name: "Display", package: "Display"),
                "ComponentFlow",
            ]
        ),
        // submodules/TelegramUI/Components/MeshTransform/MeshTransformApi (Objective-C)
        .target(
            name: "MeshTransformApi",
            path: "Sources/MeshTransformApi",
            sources: ["Sources"],
            publicHeadersPath: "PublicHeaders"
        ),
        // submodules/TelegramUI/Components/MeshTransform
        .target(
            name: "MeshTransform",
            dependencies: ["MeshTransformApi"]
        ),
        // submodules/TelegramUI/Components/GlassBackgroundComponent
        .target(
            name: "GlassBackgroundComponent",
            dependencies: [
                .product(name: "Display", package: "Display"),
                .product(name: "UIKitRuntimeUtils", package: "Display"),
                .product(name: "AppBundle", package: "Display"),
                "ComponentFlow",
                "ComponentDisplayAdapters",
                "MeshTransform",
            ]
        ),
        // submodules/TelegramUI/Components/LensTransition, Bridge/ (Objective-C, `LensTransitionRuntime`)
        .target(
            name: "LensTransitionRuntime",
            path: "Sources/LensTransitionRuntime",
            exclude: ["Sources/Identifiers.inc"],
            sources: ["Sources"],
            publicHeadersPath: "PublicHeaders",
            linkerSettings: [.linkedFramework("UIKit")]
        ),
        // submodules/TelegramUI/Components/LensTransition
        .target(
            name: "LensTransition",
            dependencies: [
                "LensTransitionRuntime",
                .product(name: "Display", package: "Display"),
                "ComponentFlow",
                "GlassBackgroundComponent",
            ]
        ),
        // submodules/ContextUI + submodules/TelegramUI/Components/ContextControllerImpl, stripped to the
        // `.reference` path (see the header of each file).
        .target(
            name: "ContextMenu",
            dependencies: [
                .product(name: "Display", package: "Display"),
                .product(name: "AsyncDisplayKit", package: "Display"),
                .product(name: "SwiftSignalKit", package: "Display"),
                .product(name: "UIKitRuntimeUtils", package: "Display"),
                "ComponentFlow",
                "ComponentDisplayAdapters",
                "GlassBackgroundComponent",
                "LensTransition",
            ]
        ),
    ],
    swiftLanguageVersions: [.v5]
)
