import UIKit

/// The News feed's search field, in UIKit: Telegram's `SearchBarNode` hands every edit of its `UITextField`
/// straight to the search, and so does this one (`textChanged`), so a keystroke filters the feed without a
/// trip through SwiftUI state (the hosted `ChatListSearchField` re-evaluated the feed's view, re-filtered the
/// posts and re-rendered itself on every letter). Same look as `ChatListSearchField`: at rest a flat 6% black
/// capsule with the loupe and "Search" centered; active (focused, or holding a query) a glass capsule with
/// the loupe and the text at its leading edge, and a round glass close button sliding in from the right.
final class NewsFeedSearchBar: UIView, UITextFieldDelegate {
    /// Every edit of the query.
    var textChanged: (String) -> Void = { _ in }
    /// Activated (tapped, or given a query) or closed.
    var activeChanged: (Bool) -> Void = { _ in }

    private(set) var text = ""
    private var isEditing = false
    private var wasActive = false
    private var isActive: Bool { isEditing || !text.isEmpty }

    private let fillView = UIView()
    /// Revealed by animating its `effect` from nil: a glass view shown through `alpha` doesn't render.
    private let glassView = UIVisualEffectView(effect: nil)
    private let loupeView = UIImageView(image: UIImage(named: "ChatListSearchLoupe")?.withRenderingMode(.alwaysTemplate))
    private let placeholderLabel = UILabel()
    private let textField = UITextField()
    private let closeButton: UIButton = {
        var configuration = UIButton.Configuration.glass()
        configuration.image = NewsFeedSearchBar.closeCross
        configuration.cornerStyle = .capsule
        return UIButton(configuration: configuration)
    }()

    private static let height: CGFloat = 44
    private static let sideInset: CGFloat = 16
    private static let spacing: CGFloat = 8
    private static let placeholderColor = UIColor(red: 0x8E / 255, green: 0x8E / 255, blue: 0x93 / 255, alpha: 1)

    override init(frame: CGRect) {
        super.init(frame: frame)

        fillView.backgroundColor = UIColor.black.withAlphaComponent(0.06)
        fillView.layer.cornerCurve = .continuous
        glassView.cornerConfiguration = .capsule()
        glassView.isUserInteractionEnabled = false
        loupeView.tintColor = Self.placeholderColor
        placeholderLabel.text = "Search"
        placeholderLabel.font = .systemFont(ofSize: 17)
        placeholderLabel.textColor = Self.placeholderColor
        textField.font = .systemFont(ofSize: 17)
        textField.textColor = .black
        textField.returnKeyType = .search
        textField.autocorrectionType = .no
        textField.delegate = self
        textField.isHidden = true
        textField.addTarget(self, action: #selector(editingChanged), for: .editingChanged)
        closeButton.addTarget(self, action: #selector(closePressed), for: .touchUpInside)

        for view in [fillView, glassView, loupeView, placeholderLabel, textField, closeButton] {
            addSubview(view)
        }
        let tap = UITapGestureRecognizer(target: self, action: #selector(fieldTapped))
        // Taps placing the caret in the active field must still reach it.
        tap.cancelsTouchesInView = false
        addGestureRecognizer(tap)
        layout(active: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layout(active: isActive)
    }

    /// Sets the query from outside (`-newsFeedSearch`), as typing would.
    func setText(_ text: String) {
        textField.text = text
        update(text: text)
    }

    // MARK: Layout

    private func layout(active: Bool) {
        let width = bounds.width
        let height = Self.height
        let buttonFrame = CGRect(x: width - Self.sideInset - height, y: 0, width: height, height: height)
        let fieldFrame = CGRect(x: Self.sideInset, y: 0, width: (active ? buttonFrame.minX - Self.spacing : width - Self.sideInset) - Self.sideInset, height: height)
        fillView.frame = fieldFrame
        fillView.layer.cornerRadius = height / 2
        glassView.frame = fieldFrame

        // At rest the loupe and "Search" are centered, 4pt apart; active they sit at the leading edge, 2pt apart.
        let loupeSize = loupeView.image?.size ?? CGSize(width: 18, height: 18)
        let placeholderSize = placeholderLabel.sizeThatFits(CGSize(width: fieldFrame.width, height: height))
        let gap: CGFloat = active ? 2 : 4
        let contentWidth = loupeSize.width + gap + placeholderSize.width
        let loupeX = active ? fieldFrame.minX + 8 : fieldFrame.midX - contentWidth / 2
        loupeView.frame = CGRect(x: loupeX, y: (height - loupeSize.height) / 2, width: loupeSize.width, height: loupeSize.height)
        let textX = loupeView.frame.maxX + gap
        // `textOffset`: +1 for fields 36pt and taller.
        placeholderLabel.frame = CGRect(x: textX, y: (height - placeholderSize.height) / 2 + 1, width: placeholderSize.width, height: placeholderSize.height)
        textField.frame = CGRect(x: textX, y: 0, width: max(0, fieldFrame.maxX - 8 - textX), height: height)

        // The close button comes in from 84pt to the right, from nothing.
        closeButton.bounds = CGRect(origin: .zero, size: buttonFrame.size)
        closeButton.center = CGPoint(x: buttonFrame.midX + (active ? 0 : 84), y: buttonFrame.midY)
        closeButton.transform = active ? .identity : CGAffineTransform(scaleX: 0.001, y: 0.001)
        closeButton.alpha = active ? 1 : 0
    }

    private func updateActive() {
        let active = isActive
        textField.isHidden = !active
        placeholderLabel.isHidden = !text.isEmpty
        guard active != wasActive else { return }
        wasActive = active
        UIView.animate(springDuration: 0.4, bounce: 0.15, initialSpringVelocity: 0, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.glassView.effect = active ? {
                let effect = UIGlassEffect(style: .regular)
                effect.isInteractive = true
                return effect
            }() : nil
            self.fillView.alpha = active ? 0 : 1
            self.layout(active: active)
        }
        activeChanged(active)
    }

    // MARK: Editing

    private func update(text: String) {
        guard text != self.text else { return }
        self.text = text
        updateActive()
        textChanged(text)
    }

    @objc private func fieldTapped() {
        guard !isEditing else { return }
        isEditing = true
        updateActive()
        // Focused in the tap, as Telegram's field is (the process's first keyboard is prewarmed at launch,
        // `KeyboardPrewarm`).
        textField.becomeFirstResponder()
    }

    @objc private func editingChanged() {
        update(text: textField.text ?? "")
    }

    @objc private func closePressed() {
        textField.text = ""
        isEditing = false
        textField.resignFirstResponder()
        update(text: "")
        updateActive()
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        return false
    }

    /// Losing focus with an empty query deactivates, as Telegram's field does.
    func textFieldDidEndEditing(_ textField: UITextField) {
        if text.isEmpty {
            isEditing = false
            updateActive()
        }
    }

    // MARK: Images

    /// `ChatListSearchField`'s cross: a 16pt X, 2pt round strokes.
    private static let closeCross: UIImage = UIGraphicsImageRenderer(size: CGSize(width: 16, height: 16)).image { context in
        let path = UIBezierPath()
        path.move(to: CGPoint(x: 1, y: 1))
        path.addLine(to: CGPoint(x: 15, y: 15))
        path.move(to: CGPoint(x: 15, y: 1))
        path.addLine(to: CGPoint(x: 1, y: 15))
        path.lineWidth = 2
        path.lineCapStyle = .round
        UIColor.black.setStroke()
        path.stroke()
    }
}
