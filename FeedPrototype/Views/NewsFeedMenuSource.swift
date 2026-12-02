import UIKit

/// Finds the bar's glass capsule around the sparkles button (the leading capsule of the bar on screen) or the
/// layout toggle (the trailing one), for a menu to morph out of. SwiftUI keeps toolbar items out of UIKit's
/// accessibility identifiers, so the buttons can't be found by one; each is the only item on its side of the bar.
@MainActor
enum NewsFeedMenuSource {
    enum Edge {
        case leading
        case trailing
    }

    static func find(edge: Edge = .trailing) -> UIView? {
        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .filter { !$0.isHidden }
        for window in windows.reversed() {
            guard let bar = visibleViews(in: window, where: { $0 is UINavigationBar }).last else { continue }
            let platters = visibleViews(in: bar, where: { NSStringFromClass(type(of: $0)).contains("GlassInteractionView") })
            let platter: UIView?
            switch edge {
            case .trailing:
                platter = platters.max(by: { $0.convert($0.bounds, to: nil).maxX < $1.convert($1.bounds, to: nil).maxX })
            case .leading:
                platter = platters.min(by: { $0.convert($0.bounds, to: nil).minX < $1.convert($1.bounds, to: nil).minX })
            }
            if let platter {
                return platter
            }
        }
        return nil
    }

    /// Matches among views on screen, back to front, without descending into matches. Hidden or transparent
    /// subtrees are skipped: the navigation hides covered screens (`isHidden`), whose bars stay in the window.
    private static func visibleViews(in view: UIView, where predicate: (UIView) -> Bool) -> [UIView] {
        if view.isHidden || view.alpha < 0.01 {
            return []
        }
        if predicate(view) {
            return [view]
        }
        return view.subviews.flatMap { visibleViews(in: $0, where: predicate) }
    }
}
