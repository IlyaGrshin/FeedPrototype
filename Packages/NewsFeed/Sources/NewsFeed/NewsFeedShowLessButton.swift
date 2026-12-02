import Foundation
import UIKit
import Display

/// The floating "Show less" capsule: Liquid Glass like the tab bar it floats over, semibold 15 text. It
/// appears by animating the glass effect in (`effect` nil → glass, the system's materialize animation): a
/// glass view revealed through `alpha` doesn't render its glass.
final class NewsFeedShowLessButton: UIControl {
    private let glassView = UIVisualEffectView(effect: nil)
    private let label = UILabel()
    private(set) var isShown = false

    override init(frame: CGRect) {

        super.init(frame: frame)

        self.glassView.isUserInteractionEnabled = false
        self.label.text = "Show less"
        self.label.font = UIFont.systemFont(ofSize: 15.0, weight: .semibold)
        self.label.textColor = .black
        self.addSubview(self.glassView)
        self.glassView.contentView.addSubview(self.label)
        self.label.alpha = 0.0
        self.isUserInteractionEnabled = false
        self.accessibilityTraits = .button
        self.isAccessibilityElement = true
        self.accessibilityLabel = "Show less"
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setShown(_ isShown: Bool) {
        guard self.isShown != isShown else {
            return
        }
        self.isShown = isShown
        self.isUserInteractionEnabled = isShown
        UIView.animate(withDuration: 0.3, delay: 0.0, usingSpringWithDamping: 1.0, initialSpringVelocity: 0.0, options: [.beginFromCurrentState, .allowUserInteraction], animations: {
            if isShown {
                let effect = UIGlassEffect(style: .regular)
                effect.isInteractive = true
                self.glassView.effect = effect
            } else {
                self.glassView.effect = nil
            }
            self.label.alpha = isShown ? 1.0 : 0.0
        })
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize {
        let labelSize = self.label.sizeThatFits(size)
        return CGSize(width: ceil(labelSize.width) + 40.0, height: 44.0)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        self.glassView.frame = self.bounds
        self.glassView.cornerConfiguration = .capsule()
        let labelSize = self.label.sizeThatFits(self.bounds.size)
        self.label.frame = CGRect(x: floor((self.bounds.width - labelSize.width) / 2.0), y: floor((self.bounds.height - labelSize.height) / 2.0), width: ceil(labelSize.width), height: ceil(labelSize.height))
    }
}
