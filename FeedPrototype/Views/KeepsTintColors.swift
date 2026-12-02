import SwiftUI
import UIKit

/// Keeps tinted controls in their colors when UIKit would gray them out:
///
/// - while a sheet is presented over the view, UIKit dims the presenting content
///   (`tintAdjustmentMode = .dimmed`); an explicit `.normal` on a descendant overrides what it
///   inherits, so this sets it on every ancestor of the host up to (and including) the window;
/// - while the app is inactive (switching apps, Control Center, an unfocused Simulator), the
///   window's trait collection turns `activeAppearance` to `.inactive`, which grays glass buttons
///   and bar items; a trait override on the window pins it to `.active` for everything in it,
///   sheets included.
struct KeepsTintColors: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView { Marker() }
    func updateUIView(_ uiView: UIView, context: Context) {}

    private final class Marker: UIView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard let window else { return }
            var view = superview
            while let current = view, current !== window {
                current.tintAdjustmentMode = .normal
                view = current.superview
            }
            window.tintAdjustmentMode = .normal
            window.traitOverrides.activeAppearance = .active
        }
    }
}
