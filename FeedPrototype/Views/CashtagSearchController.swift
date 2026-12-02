import UIKit
import Display
import NewsFeed
import PriceChart

/// The sheet a tapped cashtag opens: a search with the cashtag typed in, the asset's card first ($GRAM:
/// price, change, chart) and below it every post of both feeds that mentions it, in the feed's format.
/// Editing the query searches again; a cashtag tapped here replaces the query.
///
/// UIKit (the prototype's rule: the search field's focus and the list's scrolling are faster than in
/// SwiftUI): a glass capsule with the query and a glass close button over `NewsFeedSearchNode`.
///
/// Its own sheet, after Telegram's `AttachmentContainer`: the system sheet stops at `.large()`, this one
/// opens as a card under the status bar and fills the screen as you scroll. The sheet is the screen's size
/// and only moves (`top`); dragging up first lifts it — the list held in place — until it reaches the top,
/// its corners turning into the screen's and the header sliding under the status bar, and only then does
/// the list scroll; dragging down with the list at its top lowers it back to the card and on to dismiss.
/// Released, it settles on the nearer state, or the one the finger was flicking toward.
final class CashtagSearchController: UIViewController, UITextFieldDelegate, UIGestureRecognizerDelegate, UIViewControllerTransitioningDelegate {
    private let mode: NewsFeedMode
    private let gramMarket = GramMarket()
    private let searchNode = NewsFeedSearchNode()
    private let searchField = UIVisualEffectView(effect: {
        let effect = UIGlassEffect(style: .regular)
        effect.isInteractive = true
        return effect
    }())
    private let loupeView = UIImageView(image: UIImage(named: "ChatListSearchLoupe")?.withRenderingMode(.alwaysTemplate))
    /// In the loupe's place while the query is a cashtag, which the field then holds without its "$": SF Rounded
    /// Medium's dollar sign with `cv09`, whose stroke shows only above and below the S instead of crossing it.
    private let dollarView = UILabel()
    /// The query is a cashtag (opened from one, or one tapped in the results); emptying the field makes it a
    /// plain search again.
    private var isCashtag = false
    private let textField = UITextField()
    private let closeButton: UIButton = {
        var configuration = UIButton.Configuration.glass()
        configuration.image = UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold))
        configuration.baseForegroundColor = .black
        configuration.cornerStyle = .capsule
        return UIButton(configuration: configuration)
    }()
    private var keyboardHeight: CGFloat = 0

    private let dimView = UIView()
    private let sheetView = UIView()
    /// The sheet's top edge on screen: `cardTop` as a card, 0 filling the screen, the screen's height
    /// offscreen (nil until presented).
    private var top: CGFloat?
    private var lastPanTranslation: CGFloat = 0
    /// The list's offset held while the finger moves the sheet instead.
    private var pinnedListOffset: CGPoint?
    private var laidOutSize = CGSize.zero

    /// The card's top: under the status bar, as a system sheet's.
    private var cardTop: CGFloat { view.safeAreaInsets.top + 10 }
    /// The search field filling the screen: where the feed pins its focused field (`NewsFeedNode`'s
    /// `pinnedSearchFrame`, the status bar + 0.5pt), so both searches sit alike.
    private var fullHeaderY: CGFloat { view.safeAreaInsets.top + 0.5 }
    private static let cardCornerRadius: CGFloat = 38

    private static let headerTop: CGFloat = 14
    private static let fieldHeight: CGFloat = 44
    private static let sideInset: CGFloat = 16

    init(cashtag: String, mode: NewsFeedMode) {
        self.mode = mode
        super.init(nibName: nil, bundle: nil)
        setCashtag(cashtag)
        modalPresentationStyle = .overFullScreen
        transitioningDelegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        dimView.backgroundColor = UIColor.black.withAlphaComponent(0.4)
        dimView.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(closePressed)))
        view.addSubview(dimView)
        sheetView.backgroundColor = .white
        sheetView.clipsToBounds = true
        sheetView.layer.cornerCurve = .continuous
        sheetView.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        view.addSubview(sheetView)
        sheetView.addSubview(searchNode.view)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(sheetPan(_:)))
        pan.delegate = self
        sheetView.addGestureRecognizer(pan)

        searchField.cornerConfiguration = .capsule()
        loupeView.tintColor = UIColor(rgb: 0x8E8E93)
        loupeView.contentMode = .center
        dollarView.attributedText = NSAttributedString(string: "$", attributes: [.font: Self.dollarFont, .foregroundColor: UIColor(rgb: 0x8E8E93)])
        dollarView.textAlignment = .center
        searchField.contentView.addSubview(dollarView)
        updateIcon(animated: false)
        textField.font = .systemFont(ofSize: 17)
        textField.textColor = .black
        textField.placeholder = "Search"
        textField.clearButtonMode = .whileEditing
        textField.returnKeyType = .search
        textField.autocorrectionType = .no
        textField.autocapitalizationType = .none
        textField.delegate = self
        textField.addTarget(self, action: #selector(queryChanged), for: .editingChanged)
        searchField.contentView.addSubview(loupeView)
        searchField.contentView.addSubview(textField)
        sheetView.addSubview(searchField)
        closeButton.addTarget(self, action: #selector(closePressed), for: .touchUpInside)
        sheetView.addSubview(closeButton)

        searchNode.openCashtag = { [weak self] cashtag in
            MainActor.assumeIsolated {
                self?.search(cashtag)
            }
        }
        gramMarket.market.buy = { [weak self] in
            MainActor.assumeIsolated {
                self?.presentBuy()
            }
        }
        updateResults(animated: false)
        gramMarket.start()

        NotificationCenter.default.addObserver(self, selector: #selector(keyboardWillChangeFrame(_:)), name: UIResponder.keyboardWillChangeFrameNotification, object: nil)

        // `-newsCashtagSheet full` lifts the sheet to fill the screen 1.5 s after it opens (debug).
        if UserDefaults.standard.string(forKey: "newsCashtagSheet") == "full" {
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(1.5))
                self?.animateSheet(to: 0)
            }
        }
        // `-newsCashtagBuy YES` presses the card's "Buy Gram" 1.5 s after the sheet opens, `large` opens it
        // expanded (debug).
        if let buy = UserDefaults.standard.string(forKey: "newsCashtagBuy"), buy == "YES" || buy == "large" {
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(1.5))
                self?.presentBuy(expanded: buy == "large")
            }
        }
        // `-newsChartDemo YES` plays the card's transitions on its own, 1.5 s apart (debug, for recordings).
        if UserDefaults.standard.bool(forKey: "newsChartDemo") {
            Task { @MainActor [weak self] in
                let steps: [(NewsFeedMarketPeriod?, PriceChartStyle?)] = [
                    (nil, .candles), (.week, nil), (.month, nil), (nil, .line), (.year, nil), (.all, nil), (nil, .candles), (.day, nil), (nil, .line),
                ]
                for (period, style) in steps {
                    try? await Task.sleep(for: .seconds(1.5))
                    guard let market = self?.gramMarket.market else { return }
                    if let period { market.select(period: period) }
                    if let style { market.select(style: style) }
                }
            }
        }
        // `-newsChartScrub 0.6` holds a finger on the chart at 60% of its width, then moves it 15% right
        // (debug: the price's digits roll).
        let scrub = UserDefaults.standard.double(forKey: "newsChartScrub")
        if scrub > 0 {
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(1))
                self?.searchNode.debugScrub(at: scrub)
                try? await Task.sleep(for: .seconds(1.5))
                self?.searchNode.debugScrub(at: min(1, scrub + 0.15))
            }
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed {
            gramMarket.stop()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if laidOutSize != view.bounds.size {
            laidOutSize = view.bounds.size
            layoutList(transition: .immediate)
        }
        layoutSheet()
    }

    /// The list's insets: the full-screen header's band, results 8pt under the field as in the feed's search
    /// (as a card the list is shifted up with the header, see `layoutSheet`), and the bottom, plus the
    /// sheet's 10pt below the screen as a card.
    private func layoutList(transition: ContainedViewLayoutTransition) {
        let size = view.bounds.size
        searchNode.updateLayout(
            size: size,
            topInset: fullHeaderY + Self.fieldHeight + 8,
            bottomInset: max(view.safeAreaInsets.bottom, keyboardHeight) + 10,
            transition: transition
        )
    }

    /// Everything that follows the sheet's position; inside an animation block it animates.
    private func layoutSheet() {
        let size = view.bounds.size
        let top = self.top ?? size.height
        let cardTop = self.cardTop
        // 0 as a card, 1 filling the screen.
        let fill = 1 - max(0, min(1, top / cardTop))
        // 1 from the card up, fading out on the way down.
        let presence = 1 - max(0, min(1, (top - cardTop) / max(1, size.height - cardTop)))

        dimView.frame = CGRect(origin: .zero, size: size)
        dimView.alpha = presence
        sheetView.frame = CGRect(x: 0, y: top, width: size.width, height: size.height)
        let screenRadius = view.displayCornerRadius
        sheetView.layer.cornerRadius = Self.cardCornerRadius + (screenRadius - Self.cardCornerRadius) * fill

        // Filling the screen, the header slides down under the status bar, the list's content with it.
        let headerY = Self.headerTop + (fullHeaderY - Self.headerTop) * fill
        let closeFrame = CGRect(x: size.width - Self.sideInset - Self.fieldHeight, y: headerY, width: Self.fieldHeight, height: Self.fieldHeight)
        closeButton.frame = closeFrame
        searchField.frame = CGRect(x: Self.sideInset, y: headerY, width: closeFrame.minX - 12 - Self.sideInset, height: Self.fieldHeight)
        loupeView.frame = CGRect(x: 10, y: 0, width: 24, height: Self.fieldHeight)
        dollarView.frame = loupeView.frame
        textField.frame = CGRect(x: loupeView.frame.maxX + 4, y: 0, width: searchField.bounds.width - loupeView.frame.maxX - 4 - 8, height: Self.fieldHeight)
        searchNode.view.frame = CGRect(x: 0, y: headerY - fullHeaderY, width: size.width, height: size.height)
    }

    private func animateSheet(to top: CGFloat, velocity: CGFloat = 0, completion: (() -> Void)? = nil) {
        let distance = top - (self.top ?? view.bounds.height)
        self.top = top
        UIView.animate(springDuration: 0.45, bounce: 0, initialSpringVelocity: distance == 0 ? 0 : velocity / distance, delay: 0, options: [.allowUserInteraction, .beginFromCurrentState]) {
            self.layoutSheet()
        } completion: { _ in
            completion?()
        }
    }

    // MARK: Sheet gesture

    private var isListAtTop: Bool {
        switch searchNode.listView.visibleContentOffset() {
        case let .known(offset):
            return offset <= 0.5
        case .none:
            return true
        case .unknown:
            return false
        }
    }

    private func pinList() {
        let scroller = searchNode.listView.scroller
        if pinnedListOffset == nil {
            pinnedListOffset = scroller.contentOffset
        }
        if let pinnedListOffset, scroller.contentOffset != pinnedListOffset {
            scroller.setContentOffset(pinnedListOffset, animated: false)
        }
    }

    @objc private func sheetPan(_ pan: UIPanGestureRecognizer) {
        switch pan.state {
        case .began:
            // Caught mid-animation: from where it is on screen.
            if let presented = sheetView.layer.presentation() {
                top = presented.frame.minY
            }
            for animated in [sheetView, dimView, searchField, closeButton, searchNode.view] {
                animated.layer.removeAllAnimations()
            }
            layoutSheet()
            lastPanTranslation = 0
            pinnedListOffset = nil
            if (top ?? 0) > 0 {
                pinList()
            }
        case .changed:
            let translation = pan.translation(in: view).y
            let delta = translation - lastPanTranslation
            lastPanTranslation = translation
            let top = self.top ?? cardTop
            if delta < 0 && top > 0 {
                // Up: the sheet first, to the screen's top.
                self.top = max(0, top + delta)
                pinList()
            } else if delta > 0 && (top > 0 || isListAtTop) {
                // Down with the list at its top: the sheet back down.
                self.top = top + delta
                pinList()
            } else {
                pinnedListOffset = nil
            }
            layoutSheet()
        case .ended, .cancelled:
            let velocity = pan.velocity(in: view).y
            // Moving the sheet, the list mustn't fling on with the finger's speed.
            if let pinnedListOffset {
                searchNode.listView.scroller.setContentOffset(pinnedListOffset, animated: false)
            }
            let wasPinned = pinnedListOffset != nil
            pinnedListOffset = nil
            guard wasPinned, let top = self.top else { return }
            let cardTop = self.cardTop
            if top > cardTop + 80 || (top > cardTop && velocity > 500) {
                dismiss(animated: true)
            } else if top >= cardTop {
                animateSheet(to: cardTop, velocity: velocity)
            } else if top > 0 {
                let fillsScreen = velocity < -200 || (velocity < 200 && top < cardTop / 2)
                animateSheet(to: fillsScreen ? 0 : cardTop, velocity: velocity)
            }
        default:
            break
        }
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return true }
        // Vertical only: sideways drags are the chart's scrubbing and the albums'. (By the distance moved:
        // a slow drag's velocity can still be zero here.)
        let translation = pan.translation(in: view)
        guard abs(translation.y) >= abs(translation.x) else { return false }
        // Not while a finger scrubs the chart.
        var hit = sheetView.hitTest(pan.location(in: sheetView), with: nil)
        while let current = hit {
            if let chart = current.asyncdisplaykit_node as? PriceChartNode, chart.scrubIndex != nil {
                return false
            }
            hit = current.superview
        }
        return true
    }

    /// Alongside the list's own scrolling, which it holds while moving the sheet, as Telegram's attachment
    /// sheet does with any pan. `ListView` hides its scroller and moves the scroller's pan onto its own view,
    /// so the other pan's view isn't a `UIScrollView`. Not alongside the chart's scrubbing pan.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        guard otherGestureRecognizer is UIPanGestureRecognizer else { return false }
        return !(otherGestureRecognizer.view?.asyncdisplaykit_node is PriceChartNode)
    }

    // MARK: Presentation

    func animationController(forPresented presented: UIViewController, presenting: UIViewController, source: UIViewController) -> (any UIViewControllerAnimatedTransitioning)? {
        CashtagSheetAnimator(isPresenting: true)
    }

    func animationController(forDismissed dismissed: UIViewController) -> (any UIViewControllerAnimatedTransitioning)? {
        CashtagSheetAnimator(isPresenting: false)
    }

    /// Up from below to the card, or down off the screen.
    fileprivate func animatePresentation(_ isPresenting: Bool, completion: @escaping () -> Void) {
        view.layoutIfNeeded()
        if isPresenting {
            top = nil
            layoutSheet()
            animateSheet(to: cardTop, completion: completion)
        } else {
            view.endEditing(true)
            animateSheet(to: view.bounds.height, completion: completion)
        }
    }

    // MARK: Search

    private func search(_ cashtag: String) {
        setCashtag(cashtag)
        updateIcon(animated: true)
        textField.resignFirstResponder()
        updateResults(animated: true)
        searchNode.scrollToTop()
    }

    @objc private func queryChanged() {
        if isCashtag, textField.text?.isEmpty ?? true {
            isCashtag = false
            updateIcon(animated: true)
        }
        updateResults(animated: true)
    }

    /// "$GRAM" → the dollar sign in the loupe's place and "GRAM" in the field.
    private func setCashtag(_ cashtag: String) {
        isCashtag = true
        textField.text = cashtag.hasPrefix("$") ? String(cashtag.dropFirst()) : cashtag
    }

    private func updateIcon(animated: Bool) {
        let apply = { [self] in
            loupeView.alpha = isCashtag ? 0 : 1
            dollarView.alpha = isCashtag ? 1 : 0
        }
        if animated {
            UIView.animate(withDuration: 0.2, animations: apply)
        } else {
            apply()
        }
    }

    private static let dollarFont: UIFont = {
        let size: CGFloat = 19
        let base = UIFont.systemFont(ofSize: size, weight: .medium)
        guard let rounded = base.fontDescriptor.withDesign(.rounded) else { return base }
        let alternate: [String: Any] = [kCTFontOpenTypeFeatureTag as String: "cv09", kCTFontOpenTypeFeatureValue as String: 1]
        return UIFont(descriptor: rounded.addingAttributes([.featureSettings: [alternate]]), size: size)
    }()

    private func updateResults(animated: Bool) {
        let text = textField.text ?? ""
        let (showsMarket, posts) = Self.results(for: isCashtag ? "$" + text : text)
        searchNode.update(market: showsMarket ? gramMarket.market : nil, posts: posts, mode: mode, animated: animated)
    }

    /// A cashtag ("$GRAM") or a word ("gram") finds the posts with a word starting with it, "$" or not —
    /// "gr" already finds Gram as it's typed, and "Telegram" isn't Gram; the whole "gram" brings $GRAM's card
    /// first.
    static func results(for query: String) -> (showsMarket: Bool, posts: [NewsFeedPost]) {
        let query = query.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return (false, []) }
        let term = query.hasPrefix("$") ? String(query.dropFirst()) : query
        let showsMarket = term.caseInsensitiveCompare("gram") == .orderedSame
        let pattern = "(?<![\\p{L}\\p{N}])\\$?" + NSRegularExpression.escapedPattern(for: term)
        let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
        let posts = MockNewsFeed.allPosts.filter { post in
            [post.channel.title, post.title ?? "", post.text].contains { text in
                if let regex, !term.isEmpty {
                    return regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
                }
                return text.localizedCaseInsensitiveContains(query)
            }
        }
        return (showsMarket, posts)
    }

    /// Typing, the sheet fills the screen, as Telegram's attachment sheet does for its input.
    func textFieldDidBeginEditing(_ textField: UITextField) {
        if (top ?? 0) > 0 {
            animateSheet(to: 0)
        }
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        return true
    }

    @objc private func closePressed() {
        dismiss(animated: true)
    }

    /// The card's "Buy Gram": where to buy it, as a system sheet over this one.
    private func presentBuy(expanded: Bool = false) {
        guard presentedViewController == nil else { return }
        view.endEditing(true)
        present(BuyGramSheetController.makePresentable(expanded: expanded), animated: true)
    }

    @objc private func keyboardWillChangeFrame(_ notification: Notification) {
        guard let frame = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
        let local = view.convert(frame, from: nil)
        keyboardHeight = max(0, view.bounds.maxY - local.minY)
        layoutList(transition: .animated(duration: 0.4, curve: .spring))
    }
}

/// Presents and dismisses `CashtagSearchController`'s sheet; the controller moves it.
private final class CashtagSheetAnimator: NSObject, UIViewControllerAnimatedTransitioning {
    let isPresenting: Bool

    init(isPresenting: Bool) {
        self.isPresenting = isPresenting
    }

    func transitionDuration(using transitionContext: (any UIViewControllerContextTransitioning)?) -> TimeInterval {
        0.45
    }

    func animateTransition(using transitionContext: any UIViewControllerContextTransitioning) {
        let key: UITransitionContextViewControllerKey = isPresenting ? .to : .from
        guard let controller = transitionContext.viewController(forKey: key) as? CashtagSearchController else {
            transitionContext.completeTransition(false)
            return
        }
        if isPresenting {
            controller.view.frame = transitionContext.containerView.bounds
            transitionContext.containerView.addSubview(controller.view)
        }
        controller.animatePresentation(isPresenting) {
            transitionContext.completeTransition(!transitionContext.transitionWasCancelled)
        }
    }
}
