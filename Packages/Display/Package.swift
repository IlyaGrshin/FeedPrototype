// swift-tools-version: 5.9
import PackageDescription

// Telegram-iOS's Display framework (submodules/Display) with the modules it depends on, vendored by
// scripts/vendor-display.sh from the commit named in VENDORED. GPL-2.0, like the rest of Telegram-iOS.
// See README.md for the layout and for what differs from Telegram's Bazel build.
let package = Package(
    name: "Display",
    platforms: [.iOS(.v17)],
    products: [
        .library(name: "Display", targets: ["Display"]),
        .library(name: "AsyncDisplayKit", targets: ["AsyncDisplayKit"]),
        .library(name: "SwiftSignalKit", targets: ["SwiftSignalKit"]),
        .library(name: "UIKitRuntimeUtils", targets: ["UIKitRuntimeUtils"]),
        .library(name: "ObjCRuntimeUtils", targets: ["ObjCRuntimeUtils"]),
        .library(name: "AppBundle", targets: ["AppBundle"]),
        .library(name: "Markdown", targets: ["Markdown"]),
    ],
    targets: [
        // Telegram's slimmed AsyncDisplayKit fork (Objective-C++, MINIMAL_ASDK as in its BUILD file).
        .target(
            name: "AsyncDisplayKit",
            publicHeadersPath: "PublicHeaders",
            cSettings: [
                .define("MINIMAL_ASDK", to: "1"),
                .headerSearchPath("."),
            ],
            cxxSettings: [
                .define("MINIMAL_ASDK", to: "1"),
                .headerSearchPath("."),
            ],
            linkerSettings: [
                .linkedFramework("UIKit"),
                .linkedFramework("QuartzCore"),
                .linkedFramework("CoreMedia"),
                .linkedFramework("CoreText"),
                .linkedFramework("CoreGraphics"),
            ]
        ),
        // Their sources import their own headers with quotes (same folder in Telegram's layout), hence the
        // header search path into include/.
        .target(
            name: "ObjCRuntimeUtils",
            cSettings: [.headerSearchPath("include/ObjCRuntimeUtils")]
        ),
        .target(name: "AppBundle"),
        .target(
            name: "UIKitRuntimeUtils",
            dependencies: ["AsyncDisplayKit", "ObjCRuntimeUtils"],
            cSettings: [.headerSearchPath("include/UIKitRuntimeUtils")],
            linkerSettings: [.linkedFramework("WebKit")]
        ),
        .target(name: "SwiftSignalKit"),
        .target(name: "Markdown"),
        .target(
            name: "Display",
            dependencies: [
                "AsyncDisplayKit",
                "ObjCRuntimeUtils",
                "UIKitRuntimeUtils",
                "AppBundle",
                "SwiftSignalKit",
                "Markdown",
            ]
        ),
    ],
    swiftLanguageVersions: [.v5],
    cxxLanguageStandard: .cxx17
)
