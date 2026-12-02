# Display

Telegram-iOS's `Display` framework (`submodules/Display`) and the modules it depends on, vendored as one
SwiftPM package so the app runs on the real thing: `ASDisplayNode`, `ContainedViewLayoutTransition`,
`CAAnimationUtils`, `ListView`, `NavigationController`, `ViewController`, `SimpleLayer`, `TextNode`, …
Telegram-iOS is GPL-2.0; this package and the app are derivative works.

The sources are **copies, not edits**: `scripts/vendor-display.sh [path-to-Telegram-iOS]` wipes and
re-copies everything from a checkout (default `~/Documents/GitHub/Telegram-iOS-shallow`) and writes the
commit and branch to `VENDORED` (it copies the checkout's working tree, so check it is clean first). The current
copy is Telegram-iOS master `fb0e62b` (2026-10-22). Until 2026-11-07 it was the user's fork, branch
`contextual-chat-open` (`VENDORED` said f1dd7a2, the copy was the branch head e4c57066 with the contextual chat-open
transition in `NavigationTransitionCoordinator` / `Navigation/NavigationContainer`); master doesn't have that code
and the app never used it (its navigation and contextual transitions are its own UIView port). Master's
`submodules/Display/BUILD` has the same dependencies as before (only a test target was added; `Tests/` is not
copied), and the sources build in SwiftPM unchanged. Of master's new navigation, the app's own navigation
container runs on the public motion pieces (`NavigationTransitionSpring`, `NavigationSpringCurve`,
`NavigationAnimationClock`, `NavigationKeyframes`) and keeps app-side copies of the internal ones
(`NavigationInteractivePopTracker`, the progress driver); `NavigationController`/`NavigationContainer`,
`NavigationBarTransitionLayer` and `NavigationExpansion` are in the package but not used (the app's `CLAUDE.md`,
"Navigation", says why), nor is the iPhone Duo API (`ReservedArea`, `SheetPlacement`, `FloatingPanels`, `sideStrip`). Anything the app needs beyond upstream lives in the app (the node screens' backing views, for
instance), so a re-vendor never loses local changes.

## Targets

| Target | Telegram source | Notes |
| --- | --- | --- |
| `AsyncDisplayKit` | `submodules/AsyncDisplayKit/Source` | Telegram's slimmed fork, Objective-C++ (`MINIMAL_ASDK=1` as in its BUILD, C++17). Public headers in `PublicHeaders/AsyncDisplayKit` (umbrella `AsyncDisplayKit.h`), private headers next to the `.mm` files. |
| `ObjCRuntimeUtils` | `submodules/ObjCRuntimeUtils/Source/ObjCRuntimeUtils` | `.m` at the target root, headers in `include/ObjCRuntimeUtils`. |
| `UIKitRuntimeUtils` | `submodules/UIKitRuntimeUtils/Source/UIKitRuntimeUtils` | Same layout; links WebKit. The iOS 26 spring (`make26SpringAnimationImpl`) and the other private-API helpers. |
| `AppBundle` | `submodules/AppBundle` | `getAppBundle()`. |
| `SwiftSignalKit` | `submodules/SSignalKit/SwiftSignalKit/Source` | |
| `Markdown` | `submodules/Markdown/Source` | |
| `Display` | `submodules/Display/Source` | Depends on all of the above. |

## Differences from Telegram's Bazel build

- No `-Werror` / `-warnings-as-errors`: the sources compile with Xcode 27's warnings left as warnings.
- `ObjCRuntimeUtils` and `UIKitRuntimeUtils` import their own headers with quotes (same folder upstream),
  so their targets add `include/<Module>` to the header search path.
- Swift language mode 5 for the whole package (Telegram's). The app is Swift 6: Display's classes are
  nonisolated, so `@MainActor` app code calls them freely; only its mutable globals would need care.
- `MetalEngine` (`Packages/MetalEngine`) depends on this package for `SimpleLayer` instead of a shim.

## Private API

Display uses private UIKit/CoreAnimation API wherever Telegram does (`_solveForInput:`, `cornerRadii`,
`UIAnimationDragCoefficient`, status bar and keyboard internals, …). Telegram ships it; so does this
prototype on TestFlight.
