import AsyncDisplayKit
import ContextMenu
import Display
import SwiftUI
import UIKit

/// The News bar's leading button: the tuning panel (`NewsFeedTuningView`) as the custom page of Telegram's context
/// menu (`Packages/ContextMenu`), morphing out of the button's glass capsule and back into it as UIKit's `UIMenu`
/// does out of a glass bar button. The button stays a plain SwiftUI `Button`, so the bar draws it like its neighbors.
struct NewsFeedTuneButton: View {
    let mix: NewsFeedMix
    let panelWidth: CGFloat
    var onApply: @MainActor (NewsFeedMix) -> Void
    @MainActor private static var didAutoOpen = false
    /// The panel's distance from the screen's sides.
    static let screenInset: CGFloat = 6

    /// The sparkles capsule's inset from the panel's side (its center, not its frame: the capsule is still scaled up
    /// by the press as the menu opens).
    @MainActor private static func sourceSideInset(source: UIView) -> CGFloat {
        let minX = source.convert(CGPoint(x: source.bounds.midX, y: source.bounds.midY), to: nil).x - source.bounds.width * 0.5
        return max(0, minX - screenInset)
    }

    /// The panel's top corners, concentric with the sparkles capsule it grows out of (its radius plus its inset),
    /// smaller than the bottom ones, which rhyme with "Apply".
    @MainActor private static func topCornerRadius(source: UIView) -> CGFloat {
        min(source.bounds.width, source.bounds.height) * 0.5 + sourceSideInset(source: source)
    }

    /// The open panel, nil from the moment it starts closing: closed by the panel itself once the wave is gone.
    @MainActor private static weak var menu: ContextControllerImpl?
    /// The feed's mix and the panel's width, for the panel built ahead of the next opening.
    @MainActor private static var upcoming: (mix: NewsFeedMix, width: CGFloat)?

    /// Builds the next opening's panel once the screen has been idle a moment (after launch, a close, a new mix):
    /// built on the tap, it held the main thread ~20 ms of the ~50 the tap took before the morph's first frame.
    @MainActor private static func prepareNextPanel(after delay: TimeInterval) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            guard menu == nil, let upcoming else { return }
            NewsFeedTuningView.prepare(mix: upcoming.mix, width: upcoming.width)
        }
    }

    var body: some View {
        Button(action: open) { Image(systemName: "sparkles") }
            .accessibilityLabel("Tune Your Algorithm")
            .onChange(of: mix, initial: true) {
                Self.upcoming = (mix, panelWidth)
                Self.prepareNextPanel(after: 0.5)
            }
            .task {
                // `-newsFeedTune YES` opens the panel a second after launch (`apply` also presses "Apply", `cycle`
                // closes it 2 s later and reopens it 1.5 s after that, for recording both morphs).
                guard !Self.didAutoOpen, let mode = UserDefaults.standard.string(forKey: "newsFeedTune") else { return }
                Self.didAutoOpen = true
                try? await Task.sleep(for: .seconds(1))
                open()
                while mode == "cycle", !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(2))
                    Self.menu?.dismiss(completion: nil)
                    try? await Task.sleep(for: .seconds(1.5))
                    open()
                }
            }
    }

    private func open() {
        guard Self.menu == nil, let sourceView = NewsFeedMenuSource.find(edge: .leading) else { return }
        // Closes its own menu: with the panel open again while an old one folds, `Self.menu` is the new one.
        weak var controller: ContextControllerImpl?
        let content = NewsFeedTuningContent(mix: mix, panelWidth: panelWidth, onApply: onApply, onFinished: {
            controller?.dismiss(completion: nil)
        })
        controller = ContextMenuPresenter.present(
            // The panel starts 3pt above the bar buttons' top (the user's call): 10pt above them, as much as the
            // capsule's side inset, it almost touched the Dynamic Island.
            items: ContextController.Items(content: .custom(content), screenEdgeInset: Self.screenInset, cornerRadius: NewsFeedTuningView.cornerRadius, topCornerRadius: Self.topCornerRadius(source: sourceView), sourceOverhang: 3, foldsIntoSource: !UserDefaults.standard.bool(forKey: "newsFeedTuneSystemClose")),
            sourceView: sourceView,
            // The capsule's visible shape: a circle as wide as the platter.
            sourcePath: UIBezierPath(roundedRect: sourceView.bounds, cornerRadius: min(sourceView.bounds.width, sourceView.bounds.height) * 0.5),
            // SwiftUI draws the capsule's glass in the bar's shared glass layer, so the panel
            // morphs out of and back into a stand-in, and the capsule is hidden only until the fold lands.
            usesStandIn: true,
            // The bar's glyphs are white templates colored by a vibrancy filter (black over the light bar).
            standInTint: .label,
            // The close morphs through a portal too: the stand-in takes "Apply"'s place before it starts.
            // A closing panel no longer counts as open: a tap on the button while it folds opens it again (the old
            // one keeps itself alive until it has animated out).
            dismissed: { [weak content] in
                MainActor.assumeIsolated {
                    content?.panel?.prepareForClose()
                    Self.menu = nil
                    // After the fold (and the feed's refresh, if "Apply" closed it).
                    Self.prepareNextPanel(after: 1.0)
                }
            }
        )
        Self.menu = controller
    }
}

/// The menu page holding the panel (`ContextController.Items.Content.custom`).
@MainActor
final class NewsFeedTuningContent: @preconcurrency ContextControllerItemsContent {
    private let mix: NewsFeedMix
    private let panelWidth: CGFloat
    private let onApply: @MainActor (NewsFeedMix) -> Void
    private let onFinished: @MainActor () -> Void
    private(set) weak var panel: NewsFeedTuningView?

    init(mix: NewsFeedMix, panelWidth: CGFloat, onApply: @escaping @MainActor (NewsFeedMix) -> Void, onFinished: @escaping @MainActor () -> Void) {
        self.mix = mix
        self.panelWidth = panelWidth
        self.onApply = onApply
        self.onFinished = onFinished
    }

    func node(
        requestUpdate: @escaping (ContainedViewLayoutTransition) -> Void,
        requestUpdateApparentHeight: @escaping (ContainedViewLayoutTransition) -> Void
    ) -> ContextControllerItemsNode {
        let panel = NewsFeedTuningView.make(mix: mix)
        panel.onApply = onApply
        panel.onFinished = onFinished
        self.panel = panel
        return NewsFeedTuningNode(panel: panel, panelWidth: panelWidth)
    }
}

/// Hosts the UIKit panel in the menu's glass. Its height never changes (the analysis is laid out in the panel's
/// own bounds), so it never asks the menu for a new layout.
@MainActor
final class NewsFeedTuningNode: ASDisplayNode, @preconcurrency ContextControllerItemsNode {
    private let panel: NewsFeedTuningView
    private let panelWidth: CGFloat
    private(set) var apparentHeight: CGFloat = 0

    init(panel: NewsFeedTuningView, panelWidth: CGFloat) {
        self.panel = panel
        self.panelWidth = panelWidth
        super.init()
        view.addSubview(panel)
    }

    func update(theme: ContextMenuTheme, constrainedWidth: CGFloat, maxHeight: CGFloat, bottomInset: CGFloat, transition: ContainedViewLayoutTransition) -> (cleanSize: CGSize, apparentHeight: CGFloat) {
        // The menu keeps `screenInset` from each screen edge (`constrainedWidth` is the screen's).
        let size = CGSize(width: min(panelWidth, constrainedWidth - NewsFeedTuneButton.screenInset * 2), height: min(NewsFeedTuningView.height, maxHeight))
        transition.updateFrame(view: panel, frame: CGRect(origin: .zero, size: size))
        apparentHeight = size.height
        return (size, size.height)
    }
}

/// The News feed's tuning panel: one slider per topic (`MockNewsFeed.Topic`), whose shares always add up to
/// 100%: dragging one rescales the others in the proportions they had when the finger came down, so pulling a
/// topic to 100% and back gives the rest their old mix again. "Apply" first "thinks" (`NewsFeedAnalysisView`):
/// the rows fade, their icons fly out of the rows as glass bubbles into a turning ring around the feed's icon,
/// lighting up in turn over "Preparing your feed…"; then they merge in the center into a checkmark, out of which `NewsFeedRipple` runs over the screen,
/// handing the mix to the feed (`MockNewsFeed.posts(_:mix:)` reorders it) as it passes below the panel.
final class NewsFeedTuningView: UIView {
    private enum Metrics {
        static let inset: CGFloat = 20
        static let titleTop: CGFloat = 22
        static let rowsTop: CGFloat = 82
        static let rowHeight: CGFloat = 42
        /// From the icon column's right edge to the names.
        static let nameGap: CGFloat = 10
        static let percentWidth: CGFloat = 40
        static let buttonTop: CGFloat = 14
        static let buttonHeight: CGFloat = 52
    }
    /// The panel's corners, concentric with "Apply"'s capsule: its radius plus its inset from the panel's sides and
    /// bottom (the display's radius less the panel's 6pt side inset, concentric with the screen's, looked a bit much,
    /// as the panel hangs well below the display's corners).
    static var cornerRadius: CGFloat { Metrics.buttonHeight / 2 + Metrics.inset }

    static var height: CGFloat {
        Metrics.rowsTop + CGFloat(MockNewsFeed.Topic.allCases.count) * Metrics.rowHeight + Metrics.buttonTop + Metrics.buttonHeight + Metrics.inset
    }

    /// The app's blue, as the cashtag card's "Buy".
    static let accent = UIColor(rgb: 0x0088FF)

    /// The new mix, as the wave reaches the feed below the panel.
    var onApply: @MainActor (NewsFeedMix) -> Void = { _ in }
    /// The wave is gone: time to close.
    var onFinished: @MainActor () -> Void = {}

    private var mix: NewsFeedMix
    /// The shares when the finger came down: the others are rescaled from these, not from the last frame.
    private var dragStartShares: [Double]
    /// A selection tick every 5% of the dragged topic, 0 and 100 included.
    private let selection = UISelectionFeedbackGenerator()
    private var dragDetent = 0
    private static let detentStep = 0.05

    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private var rows: [Row] = []
    private let applyButton: UIButton = {
        var configuration = UIButton.Configuration.prominentGlass()
        configuration.buttonSize = .large
        configuration.cornerStyle = .capsule
        configuration.attributedTitle = AttributedString("Apply", attributes: AttributeContainer([.font: UIFont.systemFont(ofSize: 17, weight: .semibold)]))
        let button = UIButton(configuration: configuration)
        button.tintColor = NewsFeedTuningView.accent
        return button
    }()
    /// What "Apply" looks like at rest, in its place while the menu's glass morphs out of the button and back into it.
    /// UIKit draws the menu through a portal during a morph (the menu's own glass view is hidden meanwhile), and the
    /// button's prominent glass doesn't belong there: inside the portal it lost its tint ("Apply" came in pale and
    /// turned blue only as the morph ended, ~0.7 s later), and on the iPhone its glass also drew on its own at its
    /// resting place, outside the morphing menu, before the menu got there and after it had folded away. So the real
    /// button is hidden during the morphs and a plain fill and label, which draw the same in the portal, stand in.
    private let applyStandIn: UIView = {
        let view = UIView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = NewsFeedTuningView.applyRestColor
        view.layer.cornerCurve = .continuous
        // The glass's lighter rim, measured on the settled button.
        view.layer.borderWidth = NewsFeedTuningView.applyRimWidth
        view.layer.borderColor = NewsFeedTuningView.applyRimColor.cgColor
        let label = UILabel()
        label.text = "Apply"
        label.font = .systemFont(ofSize: 17, weight: .semibold)
        label.textColor = .white
        label.textAlignment = .center
        label.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(label)
        return view
    }()
    /// The rows' icons: quieter than the names, a cool gray a little darker and bluer than `secondaryLabel`
    /// (#8A8A8E on white).
    static let rowIconColor = UIColor(rgb: 0x6C7080, alpha: 0.8)
    /// The prominent glass's blue over the menu's white, measured on a screenshot of the settled panel.
    private static let applyRestColor = UIColor(rgb: 0x0088FF)
    private static let applyRimColor = UIColor(rgb: 0x47A8FF)
    private static let applyRimWidth: CGFloat = 1
    /// The prominent glass draws this far outside the button's frame (2 px at 3x, measured).
    private static let applyGlassOutset: CGFloat = 2.0 / 3.0
    /// The stand-in dissolves into the real button, so what the glass adds (its highlights) comes in, not snaps in.
    private static let applyHandoverDuration: TimeInterval = 0.3
    /// Shown again, the glass takes a moment to draw its final look (its dark outline and highlights came in a frame
    /// some 0.3 s later, after the stand-in had nearly gone), so the stand-in holds over it this long before fading.
    private static let applySettleDelay: TimeInterval = 0.25
    private var morphWatch: CADisplayLink?
    private var morphWatchStart: CFTimeInterval = 0
    private var morphSeen = false
    private let analysis = NewsFeedAnalysisView()
    private var didAppear = false

    /// How long the ring "analyses" before the checkmark.
    private static let thinkingDuration: Duration = .seconds(4)
    /// How long the checkmark stays once the wave is gone.
    private static let checkmarkHold: Duration = .seconds(1)

    private static let nameFont = UIFont.systemFont(ofSize: 15, weight: .medium)
    /// The widest topic name, so every slider starts at the same x.
    private static let nameWidth: CGFloat = MockNewsFeed.Topic.allCases.map {
        ceil(($0.title as NSString).size(withAttributes: [.font: nameFont]).width)
    }.max() ?? 0
    /// The topics' symbols, the same in the rows and the analysis' bubbles, so a flight starts without a jump.
    /// Point sizes balanced by eye, around 15: the thin sparkles and runner larger, the solid coin and the wide
    /// controller smaller.
    static func iconImage(_ topic: MockNewsFeed.Topic) -> UIImage? {
        let pointSize: CGFloat = switch topic {
        case .ai: 16.5
        case .crypto: 14
        case .biotech: 14.5
        case .games: 13
        case .sports: 15.5
        case .health: 14
        case .psychology: 14.5
        case .politics: 14
        }
        return UIImage(systemName: topic.symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: pointSize, weight: .regular))
    }

    @MainActor private final class Row {
        let icon = UIImageView()
        let name = UILabel()
        let slider = UISlider()
        /// SwiftUI only for its `numericText` digit roll, which UIKit has none of (as the cashtag card's price).
        let percentModel = NewsFeedPercentModel()
        let percent: UIHostingController<NewsFeedPercentText>

        init() {
            percent = UIHostingController(rootView: NewsFeedPercentText(model: percentModel))
            percent.view.backgroundColor = .clear
            percent.view.isUserInteractionEnabled = false
            percent.sizingOptions = []
            percent.safeAreaRegions = []
        }
    }

    init(mix: NewsFeedMix) {
        self.mix = mix
        self.dragStartShares = mix.shares
        super.init(frame: .zero)

        titleLabel.text = "Tune Your Algorithm"
        titleLabel.font = .systemFont(ofSize: 22, weight: .bold)
        addSubview(titleLabel)
        subtitleLabel.text = "Drag to fine-tune your mix."
        subtitleLabel.font = .systemFont(ofSize: 15)
        subtitleLabel.textColor = .secondaryLabel
        addSubview(subtitleLabel)

        for (index, topic) in MockNewsFeed.Topic.allCases.enumerated() {
            let row = Row()
            row.icon.image = Self.iconImage(topic)
            row.icon.tintColor = Self.rowIconColor
            row.icon.contentMode = .center
            addSubview(row.icon)
            row.name.text = topic.title
            row.name.font = Self.nameFont
            addSubview(row.name)
            row.slider.minimumTrackTintColor = .label
            // Translucent, so the menu's glass shows through it (the default track is an opaque gray).
            row.slider.maximumTrackTintColor = .systemFill
            row.slider.value = Float(mix.shares[index])
            row.slider.tag = index
            row.slider.addTarget(self, action: #selector(sliderBegan(_:)), for: .touchDown)
            row.slider.addTarget(self, action: #selector(sliderChanged(_:)), for: .valueChanged)
            addSubview(row.slider)
            addSubview(row.percent.view)
            rows.append(row)
        }
        updatePercents(animated: false)

        applyButton.addTarget(self, action: #selector(apply), for: .primaryActionTriggered)
        applyButton.isHidden = true
        addSubview(applyButton)
        addSubview(applyStandIn)
        analysis.isHidden = true
        addSubview(analysis)

    }

    required init?(coder: NSCoder) { fatalError() }

    /// A panel built and laid out ahead for the next opening (`NewsFeedTuneButton` builds it while idle).
    private static var prepared: (mix: NewsFeedMix, view: NewsFeedTuningView)?

    static func prepare(mix: NewsFeedMix, width: CGFloat) {
        if let prepared, prepared.mix == mix, prepared.view.bounds.width == width { return }
        let view = NewsFeedTuningView(mix: mix)
        view.frame = CGRect(x: 0, y: 0, width: width, height: height)
        view.layoutIfNeeded()
        prepared = (mix, view)
    }

    /// The prepared panel if it was built for this mix, else a new one.
    static func make(mix: NewsFeedMix) -> NewsFeedTuningView {
        defer { prepared = nil }
        if let prepared, prepared.mix == mix {
            return prepared.view
        }
        return NewsFeedTuningView(mix: mix)
    }

    /// Everything the panel shows before "Apply", in the order it comes in.
    private var contentGroups: [[UIView]] {
        [[titleLabel, subtitleLabel]] + rows.map { [$0.icon, $0.name, $0.slider, $0.percent.view] } + [[applyButton, applyStandIn]]
    }

    /// The menu's glass morphs out of the sparkles button in about a fifth of a second; the contents come in
    /// while it grows: title, rows and button in turn, rising a few points and fading in. Explicit layer
    /// animations from the resting values, so the views' own alpha, transform and frames stay at rest (in the
    /// SwiftUI popover this panel used to live in, `UIView.animate` started here never showed inside the
    /// presentation's transaction).
    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil, !didAppear else { return }
        didAppear = true
        for (index, group) in contentGroups.enumerated() {
            let delay = 0.04 + Double(index) * 0.03
            for view in group {
                view.layer.animateAlpha(from: 0, to: 1, duration: 0.35, delay: delay, timingFunction: CAMediaTimingFunctionName.easeOut.rawValue)
                view.layer.animateSpring(from: 10 as NSNumber, to: 0 as NSNumber, keyPath: "transform.translation.y", duration: 0.5, delay: delay, additive: true)
                view.layer.animateSpring(from: 0.97 as NSNumber, to: 1 as NSNumber, keyPath: "transform.scale", duration: 0.5, delay: delay)
            }
        }
        morphWatchStart = CACurrentMediaTime()
        morphWatch = CADisplayLink(target: self, selector: #selector(watchMorph))
        morphWatch?.add(to: .main, forMode: .common)

        // `-newsFeedTune apply` pulls Biotech up to 60% and presses "Apply" a second after the panel opens.
        if UserDefaults.standard.string(forKey: "newsFeedTune") == "apply" {
            Task { @MainActor [self] in
                try? await Task.sleep(for: .seconds(1))
                let index = MockNewsFeed.Topic.allCases.firstIndex(of: .biotech)!
                rows[index].slider.setValue(0.6, animated: true)
                setShare(0.6, at: index)
                try? await Task.sleep(for: .seconds(0.6))
                apply()
            }
        }
    }

    /// The morph hides the menu's glass view by its presentation opacity while it draws the menu itself; once that's
    /// back, the real button is shown and the stand-in goes. No morph seen in the first frames (the menu faded in
    /// instead), or one that never ends: the same.
    @objc private func watchMorph() {
        var morphing = false
        var view = superview
        while let current = view, !morphing {
            morphing = current.layer.opacity > 0 && (current.layer.presentation()?.opacity ?? 1) == 0
            view = current.superview
        }
        morphSeen = morphSeen || morphing
        let elapsed = CACurrentMediaTime() - morphWatchStart
        guard !morphing && (morphSeen || elapsed > 0.1) || elapsed > 2 else { return }
        morphWatch?.invalidate()
        morphWatch = nil
        guard isUserInteractionEnabled else { return }
        applyButton.isHidden = false
        UIView.animate(withDuration: Self.applyHandoverDuration, delay: Self.applySettleDelay, options: [.curveEaseInOut, .allowUserInteraction]) {
            self.applyStandIn.alpha = 0
        } completion: { _ in
            self.applyStandIn.isHidden = true
        }
    }

    /// The menu starts closing: the stand-in takes the button's place for the fold (unless "Apply" was pressed and
    /// both are gone already).
    func prepareForClose() {
        morphWatch?.invalidate()
        morphWatch = nil
        analysis.prepareForClose()
        guard isUserInteractionEnabled else { return }
        applyStandIn.layer.removeAllAnimations()
        applyStandIn.isHidden = false
        applyStandIn.alpha = 1
        applyButton.isHidden = true
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = bounds.width
        let inset = Metrics.inset
        titleLabel.frame = CGRect(x: inset, y: Metrics.titleTop, width: width - inset * 2, height: 28)
        subtitleLabel.frame = CGRect(x: inset, y: Metrics.titleTop + 30, width: width - inset * 2, height: 20)

        // The glyphs centered on one axis (by their alignment rects: SF Symbols differ in width and padding),
        // the widest one's left edge on the title's.
        let glyphs = rows.map { $0.icon.image?.alignmentRectInsets ?? .zero }
        let widest = zip(rows, glyphs).map { ($0.icon.image?.size.width ?? 0) - $1.left - $1.right }.max() ?? 0
        let iconAxis = inset + widest / 2
        let nameX = inset + widest + Metrics.nameGap
        let sliderX = nameX + Self.nameWidth + 12
        let percentX = width - inset - Metrics.percentWidth
        for (index, row) in rows.enumerated() {
            let midY = Metrics.rowsTop + (CGFloat(index) + 0.5) * Metrics.rowHeight
            let size = row.icon.image?.size ?? .zero
            let insets = glyphs[index]
            let glyph = CGSize(width: size.width - insets.left - insets.right, height: size.height - insets.top - insets.bottom)
            row.icon.frame = CGRect(x: iconAxis - glyph.width / 2 - insets.left, y: midY - glyph.height / 2 - insets.top, width: size.width, height: size.height)
            row.name.frame = CGRect(x: nameX, y: midY - 11, width: Self.nameWidth, height: 22)
            let sliderHeight = row.slider.sizeThatFits(.zero).height
            row.slider.frame = CGRect(x: sliderX, y: midY - sliderHeight / 2, width: percentX - 10 - sliderX, height: sliderHeight)
            row.percent.view.frame = CGRect(x: percentX, y: midY - 11, width: Metrics.percentWidth, height: 22)
        }

        let buttonY = Metrics.rowsTop + CGFloat(rows.count) * Metrics.rowHeight + Metrics.buttonTop
        applyButton.frame = CGRect(x: inset, y: buttonY, width: width - inset * 2, height: Metrics.buttonHeight)
        applyStandIn.frame = applyButton.frame.insetBy(dx: -Self.applyGlassOutset, dy: -Self.applyGlassOutset)
        applyStandIn.layer.cornerRadius = applyStandIn.frame.height / 2
        analysis.frame = bounds
    }

    @objc private func sliderBegan(_ slider: UISlider) {
        dragStartShares = mix.shares
        dragDetent = Int((Double(slider.value) / Self.detentStep).rounded())
        selection.prepare()
    }

    @objc private func sliderChanged(_ slider: UISlider) {
        let value = Double(slider.value)
        setShare(value, at: slider.tag)
        let detent = Int((value / Self.detentStep).rounded())
        if detent != dragDetent {
            dragDetent = detent
            selection.selectionChanged()
        }
    }

    /// Topic `index` takes `value`; the others share the rest in their proportions at touch-down.
    private func setShare(_ value: Double, at index: Int) {
        let othersBefore = 1 - dragStartShares[index]
        var shares = dragStartShares
        for other in shares.indices where other != index {
            // Everything else was at 0 (this topic had 100%): they split the rest evenly.
            shares[other] = othersBefore > 0.0001
                ? dragStartShares[other] * (1 - value) / othersBefore
                : (1 - value) / Double(shares.count - 1)
        }
        shares[index] = value
        mix.shares = shares
        for (other, row) in rows.enumerated() where other != index {
            row.slider.setValue(Float(shares[other]), animated: false)
        }
        // Set, not rolled: a drag changes several shares every few frames, and each 0.3 s digit roll, restarted by
        // the next change before it showed anything, left the column a blur of half-rolled digits.
        updatePercents(animated: false)
    }

    private func updatePercents(animated: Bool) {
        for (row, percent) in zip(rows, mix.percents) {
            row.percentModel.set(percent, animated: animated)
        }
    }

    /// Think, then apply: the checkmark sends the wave, the wave hands the mix to the feed as it passes below
    /// the panel and closes it once gone; nothing goes out if the menu was dismissed meanwhile (a tap outside closes it at any time, as it
    /// closed the popover the panel used to live in).
    @objc private func apply() {
        guard isUserInteractionEnabled else { return }
        isUserInteractionEnabled = false
        UIImpactFeedbackGenerator(style: .light).impactOccurred()

        // The icons fly out instead. Hidden once faded, so nothing invisible stays under the analysis.
        let fading = contentGroups.joined().filter { !($0 is UIImageView) }
        UIView.animate(withDuration: 0.25) {
            for view in fading { view.alpha = 0 }
        } completion: { _ in
            for view in fading { view.isHidden = true }
        }
        analysis.isHidden = false
        analysis.layoutIfNeeded()
        let sources = rows.map { analysis.convert($0.icon.center, from: self) }
        for row in rows { row.icon.isHidden = true }
        analysis.start(from: sources)

        Task { @MainActor [self] in
            try? await Task.sleep(for: Self.thinkingDuration - .seconds(1))
            analysis.prepareFinish()
            NewsFeedRipple.prepare(in: self)
            try? await Task.sleep(for: .seconds(0.4))
            analysis.converge()
            try? await Task.sleep(for: .seconds(0.6))
            guard window != nil else { return }
            analysis.finish()
            // The panel closes once the wave is gone: the popover it used to live in cost ~30 ms of main thread
            // to start its closing morph (measured on the iPhone, through SwiftUI or UIKit alike), which stuttered
            // the wave; the menu's fold is UIKit's liquid morph too, so it stays after the wave.
            NewsFeedRipple.trigger(from: analysis.checkmark, reaching: self, onReach: { [mix, onApply] in
                onApply(mix)
            }, completion: { [onFinished] in
                // The checkmark stays a moment after the wave before the panel closes.
                Task { @MainActor in
                    try? await Task.sleep(for: Self.checkmarkHold)
                    onFinished()
                }
            })
        }
    }
}

/// The panel "thinking" over the new mix, after the reference's "Analysing your interests…": the topics'
/// icons fly out of their rows as glass bubbles into a ring that turns around the feed's icon and light up
/// blue one after another, a selection tick each, over a shimmering caption; `converge()` pulls the bubbles
/// into the center, where their glass merges (one `UIGlassContainerEffect`) into the drop that turns blue on the way,
/// on which `finish()` draws a white checkmark.
final class NewsFeedAnalysisView: UIView {
    private enum Metrics {
        static let ringDiameter: CGFloat = 240
        static let bubble: CGFloat = 48
        /// The disc a bubble grows from, about the size of the rows' icons.
        static let bubbleStart: CGFloat = 28
        /// A lit bubble's swell.
        static let bubblePulse: CGFloat = 56
        /// The merged drop, then the checkmark's disc.
        static let merged: CGFloat = 44
        static let checkmark: CGFloat = 96
        /// The ring's center above the panel's middle, and the caption's top below the ring's center.
        static let ringLift: CGFloat = 24
        static let captionOffset: CGFloat = 164
        /// One turn of the ring.
        static let period: CFTimeInterval = 9
    }

    private let ring = CAShapeLayer()
    /// The bubbles' glass: one container, so they merge as they meet in the center.
    private let glassContainer = UIVisualEffectView(effect: UIGlassContainerEffect())
    private var bubbles: [Bubble] = []
    /// The News tab's icon: the feed being prepared, under the glass. Its blue is made of what the menu shows
    /// behind it (`feedBackdrop`, cut to the symbol by `feedSymbol`), as a vibrant fill is: a plain blue icon sat
    /// flat on the gray the glass makes of the feed's photos, and a compositing filter on the icon blends with
    /// nothing here (the menu's glass is drawn apart from the panel; a glass disc under it was turned down).
    private let feedIcon = UIView()
    private let feedSymbol = UIImageView()
    private let feedBackdrop = BackdropView(frame: .zero)
    /// The `checkmark` symbol drawn white on the blue drop by its own `.drawOn`. It used to be cut out of the
    /// drop, but the cut showed whatever the menu's glass blurred behind it, gray over the feed's darker parts.
    private let checkmarkSymbol = UIImageView()
    private let caption = UILabel()
    private let shimmer = CAGradientLayer()
    private var isFinished = false

    /// The ring's turn is placed every frame rather than spun with a layer rotation: glass under a turning
    /// ancestor turned its highlights with it, and the bubbles must leave the ring from where they are.
    private var orbitLink: CADisplayLink?
    private var orbitBegin: CFTimeInterval = 0
    /// The gathering bubbles' blue, ramped by the frame: glass doesn't animate a change of `tintColor` (it
    /// jumped, and the bubbles flashed square while their shape was rebuilt).
    private var tintBegin: CFTimeInterval?
    private var appliedTint: CGFloat = 0
    private static let tintDuration: CFTimeInterval = 0.3

    /// Made and prepared ahead (`prepareFinish`), so the checkmark's frame doesn't pay for them: the haptic's
    /// first use starts the haptic engine.
    private let success = UINotificationFeedbackGenerator()

    /// Where the wave starts: the drop that becomes the checkmark.
    var checkmark: UIView { bubbles[0].glass }

    /// What the checkmark's blue drop looks like at rest, in its place while the menu folds away (`prepareForClose`):
    /// the fold fades the panel's content, and glass doesn't fade with its ancestors' alpha — the drop's own shadow
    /// stayed behind as a gray ring around it. Measured on the settled drop at 60 fps (simulator, 3x): a 96⅔pt disc of
    /// #2F9AFB, lighter (#3FBBFF) in the last 1⅓pt at its top and bottom, a 1px edge grayish at the top (#B0B0AE) and
    /// pale cyan at the bottom (#BDFAFF); no shadow, as the drop has none (`shadowless`).
    private lazy var dropStandIn: UIView = {
        let size = Metrics.checkmark + 2.0 / 3.0
        let bounds = CGRect(x: 0, y: 0, width: size, height: size)
        let view = UIView(frame: bounds)
        view.isUserInteractionEnabled = false
        let disc = CAShapeLayer()
        disc.path = UIBezierPath(ovalIn: bounds).cgPath
        disc.fillColor = UIColor(rgb: 0x2F9AFB).cgColor
        view.layer.addSublayer(disc)
        let glow = CAGradientLayer()
        glow.frame = bounds
        let band = (4.0 / 3.0) / size
        glow.colors = [UIColor(rgb: 0x3FBBFF), UIColor(rgb: 0x2F9AFB, alpha: 0), UIColor(rgb: 0x2F9AFB, alpha: 0), UIColor(rgb: 0x3FBBFF)].map(\.cgColor)
        glow.locations = [0, NSNumber(value: Double(band)), NSNumber(value: Double(1 - band)), 1]
        let glowMask = CAShapeLayer()
        glowMask.path = disc.path
        glow.mask = glowMask
        view.layer.addSublayer(glow)
        let edgeWidth: CGFloat = 1.0 / 3.0
        let edge = CAGradientLayer()
        edge.frame = bounds
        edge.colors = [UIColor(rgb: 0xB0B0AE), UIColor(rgb: 0x2F9AFB), UIColor(rgb: 0xBDFAFF)].map(\.cgColor)
        let ring = CAShapeLayer()
        ring.path = UIBezierPath(ovalIn: bounds.insetBy(dx: edgeWidth / 2, dy: edgeWidth / 2)).cgPath
        ring.fillColor = nil
        ring.strokeColor = UIColor.black.cgColor
        ring.lineWidth = edgeWidth
        edge.mask = ring
        view.layer.addSublayer(edge)
        return view
    }()

    /// The menu starts folding away: the finished drop's glass hands over to `dropStandIn` in one frame (all the
    /// merged bubbles' glass at once: dropping all but one made the container rebuild the drop, which flashed pale,
    /// and a hidden glass view is still drawn by the menu's glass container); bubbles still on the ring
    /// dematerialize, as glass leaves.
    func prepareForClose() {
        if !checkmarkSymbol.isHidden {
            dropStandIn.center = ringCenter
            insertSubview(dropStandIn, belowSubview: checkmarkSymbol)
            for bubble in bubbles {
                bubble.glass.effect = nil
            }
        } else {
            UIView.animate(withDuration: 0.15) {
                for bubble in self.bubbles {
                    bubble.glass.effect = nil
                    for icon in bubble.icons { icon.alpha = 0 }
                }
            }
        }
    }

    @MainActor private final class Bubble {
        /// Positioned by the orbit, sized for the growth and the pulse (no transforms on glass).
        let glass = UIVisualEffectView(effect: nil)
        let icon = UIImageView()
        /// The glyph in its row's gray, over `icon` as the bubble leaves the row, and in the accent, over it while
        /// the bubble lights up: colored copies crossfaded, since a glyph's `tintColor` doesn't animate (the icon
        /// was redrawn in the new color at once, gray to black as the bubbles took off and black to blue on each
        /// pulse).
        let restIcon = UIImageView()
        let litIcon = UIImageView()
        var icons: [UIImageView] { [icon, restIcon, litIcon] }
    }

    private var ringCenter: CGPoint { CGPoint(x: bounds.midX, y: bounds.midY - Metrics.ringLift) }

    override init(frame: CGRect) {
        super.init(frame: frame)
        ring.fillColor = nil
        // Translucent, so it sits on whatever the menu's glass shows (`systemGray5` read as an opaque line
        // over the feed's darker parts).
        ring.strokeColor = UIColor.systemFill.cgColor
        ring.lineWidth = 1.5
        ring.strokeEnd = 0
        layer.addSublayer(ring)

        feedSymbol.image = UIImage(systemName: "newspaper.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 34, weight: .medium))
        feedSymbol.tintColor = .black
        feedSymbol.contentMode = .center
        // The backdrop's luminance onto the accent: out = accent · (0.9 · L + 0.1) + (0, 0.15, 0.2), so the icon
        // darkens and lightens with what's behind it while staying blue (the lift keeps it from going black).
        if let filter = CALayer.colorMatrix() {
            let accent: [Float] = [0, 0.533, 1]
            let lift: [Float] = [0, 0.15, 0.2]
            let luminance: [Float] = [0.2126, 0.7152, 0.0722]
            var matrix: [Float] = []
            for channel in 0..<3 {
                matrix += luminance.map { $0 * accent[channel] * 0.9 } + [0, accent[channel] * 0.1 + lift[channel]]
            }
            matrix += [0, 0, 0, 1, 0]
            filter.setValue(NSValue(bytes: &matrix, objCType: "{CAColorMatrix=ffffffffffffffffffff}"), forKey: "inputColorMatrix")
            feedBackdrop.layer.filters = [filter]
        }
        feedIcon.addSubview(feedBackdrop)
        feedIcon.mask = feedSymbol
        feedIcon.alpha = 0
        addSubview(feedIcon)

        addSubview(glassContainer)
        for topic in MockNewsFeed.Topic.allCases {
            let bubble = Bubble()
            bubble.glass.cornerConfiguration = .capsule()
            bubble.glass.bounds = CGRect(x: 0, y: 0, width: Metrics.bubble, height: Metrics.bubble)
            let image = NewsFeedTuningView.iconImage(topic)
            bubble.icon.image = image
            bubble.icon.tintColor = .label
            // Their own colors (glass content re-tints template images).
            bubble.restIcon.image = image?.withTintColor(NewsFeedTuningView.rowIconColor, renderingMode: .alwaysOriginal)
            bubble.litIcon.image = image?.withTintColor(NewsFeedTuningView.accent, renderingMode: .alwaysOriginal)
            bubble.litIcon.alpha = 0
            for icon in bubble.icons {
                icon.contentMode = .center
                icon.frame = bubble.glass.bounds
                // Stays centered while the glass grows and swells.
                icon.autoresizingMask = [.flexibleLeftMargin, .flexibleRightMargin, .flexibleTopMargin, .flexibleBottomMargin]
                bubble.glass.contentView.addSubview(icon)
            }
            glassContainer.contentView.addSubview(bubble.glass)
            bubbles.append(bubble)
        }

        checkmarkSymbol.image = UIImage(systemName: "checkmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 45, weight: .bold))
        checkmarkSymbol.tintColor = .white
        checkmarkSymbol.contentMode = .center
        checkmarkSymbol.bounds = CGRect(x: 0, y: 0, width: Metrics.checkmark, height: Metrics.checkmark)
        // Until `finish()` draws it on (`prepareFinish` has drawn it off by then).
        checkmarkSymbol.isHidden = true
        addSubview(checkmarkSymbol)

        caption.text = "Preparing your feed…"
        caption.font = .systemFont(ofSize: 17, weight: .medium)
        caption.textColor = .secondaryLabel
        caption.textAlignment = .center
        caption.alpha = 0
        addSubview(caption)
        // A brighter band sweeping across the caption, as Apple Intelligence's "thinking" text.
        shimmer.startPoint = CGPoint(x: 0, y: 0.5)
        shimmer.endPoint = CGPoint(x: 1, y: 0.5)
        shimmer.colors = [UIColor(white: 0, alpha: 0.45), .black, UIColor(white: 0, alpha: 0.45)].map(\.cgColor)
        shimmer.locations = [-0.3, -0.15, 0]
        caption.layer.mask = shimmer
    }

    required init?(coder: NSCoder) { fatalError() }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            orbitLink?.invalidate()
            orbitLink = nil
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let center = ringCenter
        glassContainer.frame = bounds
        checkmarkSymbol.center = center
        ring.bounds = CGRect(x: 0, y: 0, width: Metrics.ringDiameter, height: Metrics.ringDiameter)
        ring.position = center
        ring.path = UIBezierPath(ovalIn: ring.bounds).cgPath
        // Not `frame`: set under the converge's fade it was placed through the icon's transform and jumped.
        feedIcon.bounds = CGRect(x: 0, y: 0, width: 60, height: 60)
        feedIcon.center = center
        feedSymbol.frame = feedIcon.bounds
        feedBackdrop.frame = feedIcon.bounds
        caption.frame = CGRect(x: 20, y: center.y + Metrics.captionOffset, width: bounds.width - 40, height: 24)
        shimmer.frame = caption.bounds
    }

    /// Bubble `index` on the ring turned by `turn`: clockwise from the top, as the reference's pentagon.
    private func orbitPoint(_ index: Int, turn: CGFloat) -> CGPoint {
        let radius = Metrics.ringDiameter / 2
        let angle = -CGFloat.pi / 2 + CGFloat(index) * 2 * .pi / CGFloat(bubbles.count) + turn
        return CGPoint(x: ringCenter.x + radius * cos(angle), y: ringCenter.y + radius * sin(angle))
    }

    /// `sources`: the rows' icon centers in this view.
    func start(from sources: [CGPoint]) {
        let start = CGRect(x: 0, y: 0, width: Metrics.bubbleStart, height: Metrics.bubbleStart)
        for (index, bubble) in bubbles.enumerated() {
            bubble.glass.center = sources[index]
            bubble.glass.bounds = start
            // Takes off in its row's gray and darkens on the way.
            bubble.icon.alpha = 0
            bubble.restIcon.alpha = 1
            let delay = 0.05 + Double(index) * 0.045
            // The glass materializes through `effect`: a glass view revealed through `alpha` doesn't render.
            UIView.animate(withDuration: 0.75, delay: delay, usingSpringWithDamping: 0.78, initialSpringVelocity: 0) {
                bubble.glass.center = self.orbitPoint(index, turn: 0)
                bubble.glass.bounds.size = CGSize(width: Metrics.bubble, height: Metrics.bubble)
                bubble.glass.effect = UIGlassEffect(style: .regular)
            }
            UIView.animate(withDuration: 0.4, delay: delay, options: [.curveEaseInOut]) {
                bubble.icon.alpha = 1
                bubble.restIcon.alpha = 0
            }
        }

        let draw = CABasicAnimation(keyPath: "strokeEnd")
        draw.fromValue = 0
        draw.toValue = 1
        draw.duration = 0.8
        draw.beginTime = CACurrentMediaTime() + 0.15
        draw.fillMode = .backwards
        draw.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        ring.strokeEnd = 1
        ring.add(draw, forKey: "draw")

        UIView.animate(withDuration: 0.4, delay: 0.3) {
            self.feedIcon.alpha = 1
            self.caption.alpha = 1
        }
        // `.breathe.plain` only scales it (`.pulse` faded it).
        feedSymbol.addSymbolEffect(.breathe.plain, options: .repeat(.continuous))

        let sweep = CABasicAnimation(keyPath: "locations")
        sweep.fromValue = [-0.3, -0.15, 0]
        sweep.toValue = [1, 1.15, 1.3]
        sweep.duration = 1.4
        sweep.repeatCount = .infinity
        shimmer.add(sweep, forKey: "sweep")

        if !UIAccessibility.isReduceMotionEnabled {
            // Turns once the bubbles have mostly landed. Setting the centers under the flights' springs doesn't
            // cut them: UIKit's position animations are additive, so the flights settle onto the moving ring.
            orbitBegin = CACurrentMediaTime() + 0.45
            let link = CADisplayLink(target: AnalysisDisplayLinkTarget(self), selector: #selector(AnalysisDisplayLinkTarget.tick(_:)))
            link.add(to: .main, forMode: .common)
            orbitLink = link
        }

        Task { @MainActor [self] in
            try? await Task.sleep(for: .seconds(0.75))
            let selection = UISelectionFeedbackGenerator()
            var index = 0
            while !isFinished, window != nil {
                pulse(bubbles[index % bubbles.count])
                selection.selectionChanged()
                index += 1
                try? await Task.sleep(for: .seconds(0.32))
            }
        }
    }

    fileprivate func tick() {
        if let tintBegin {
            tintTick(begin: tintBegin)
        } else {
            orbitTick()
        }
    }

    private func orbitTick() {
        let elapsed = max(0, CACurrentMediaTime() - orbitBegin)
        let turn = CGFloat(elapsed / Metrics.period) * 2 * .pi
        for index in bubbles.indices {
            bubbles[index].glass.center = orbitPoint(index, turn: turn)
        }
    }

    func prepareFinish() {
        success.prepare()
        // Drawn on in `finish()`.
        checkmarkSymbol.addSymbolEffect(.drawOff, options: .nonRepeating, animated: false)
    }

    /// The bubbles leave the ring for its center, where their glass merges into one drop that then turns blue;
    /// the ring and the feed's icon go in with them. 0.6 s before `finish()`.
    func converge() {
        isFinished = true
        // The link stays for the tint ramp, which waits until they've stuck together: tinted on the way in,
        // five blue bubbles flew into the center instead of one drop turning blue.
        tintBegin = CACurrentMediaTime() + 0.3
        if orbitLink == nil {
            let link = CADisplayLink(target: AnalysisDisplayLinkTarget(self), selector: #selector(AnalysisDisplayLinkTarget.tick(_:)))
            link.add(to: .main, forMode: .common)
            orbitLink = link
        }
        // Merge from farther apart, so the bubbles join on their way in instead of popping together at the end.
        let container = UIGlassContainerEffect()
        container.spacing = 24
        glassContainer.effect = container

        let center = ringCenter
        for (index, bubble) in bubbles.enumerated() {
            UIView.animate(withDuration: 0.15, delay: 0, options: [.beginFromCurrentState]) {
                for icon in bubble.icons { icon.alpha = 0 }
            }
            UIView.animate(withDuration: 0.5, delay: Double(index) * 0.02, usingSpringWithDamping: 0.82, initialSpringVelocity: 0, options: [.beginFromCurrentState]) {
                bubble.glass.center = center
                bubble.glass.bounds.size = CGSize(width: Metrics.merged, height: Metrics.merged)
            }
        }

        // The feed's icon blurs away under the gathering glass.
        feedSymbol.removeAllSymbolEffects()
        if let blur = CALayer.blur() {
            blur.setValue(10 as NSNumber, forKey: "inputRadius")
            feedSymbol.layer.filters = [blur]
            feedSymbol.layer.animate(from: 0 as NSNumber, to: 10 as NSNumber, keyPath: "filters.gaussianBlur.inputRadius", timingFunction: CAMediaTimingFunctionName.easeOut.rawValue, duration: 0.3)
        }
        UIView.animate(withDuration: 0.3, delay: 0, options: .curveEaseIn) {
            self.feedIcon.alpha = 0
        }
        let shrink = CABasicAnimation(keyPath: "transform.scale")
        shrink.fromValue = 1
        shrink.toValue = 0.2
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        let group = CAAnimationGroup()
        group.animations = [shrink, fade]
        group.duration = 0.35
        group.timingFunction = CAMediaTimingFunction(name: .easeIn)
        ring.opacity = 0
        ring.transform = CATransform3DMakeScale(0.2, 0.2, 1)
        ring.add(group, forKey: "converge")
    }

    private static func tintedGlass(_ amount: CGFloat) -> UIGlassEffect {
        let glass = UIGlassEffect(style: .regular)
        // Short of opaque, so the drop still reads as glass (a full tint looked like a flat disc).
        glass.tintColor = NewsFeedTuningView.accent.withAlphaComponent(amount * 0.8)
        return shadowless(glass)
    }

    /// `effect` without the drop shadow glass casts (a gray halo under the blue drop, heaviest below it, which read
    /// as a smudge on the panel's frosted glass): UIKit's private `_UIViewGlass` behind the effect (`glass`) has
    /// `excludingShadow`, and `+[UIGlassEffect effectWithGlass:]` makes an effect of it. The effect as it was if
    /// either is missing.
    private static func shadowless(_ effect: UIGlassEffect) -> UIGlassEffect {
        let make = NSSelectorFromString("effectWithGlass:")
        guard let glass = effect.value(forKey: "glass") as? NSObject, glass.responds(to: NSSelectorFromString("setExcludingShadow:")),
              UIGlassEffect.responds(to: make) else {
            return effect
        }
        glass.setValue(true, forKey: "excludingShadow")
        return (UIGlassEffect.self as AnyObject).perform(make, with: glass)?.takeUnretainedValue() as? UIGlassEffect ?? effect
    }

    /// The merged drop turns blue.
    private func tintTick(begin: CFTimeInterval) {
        let linear = min(1, max(0, (CACurrentMediaTime() - begin) / Self.tintDuration))
        let amount = CGFloat(linear < 0.5 ? 2 * linear * linear : 1 - pow(-2 * linear + 2, 2) / 2)
        // Every few percent: each new effect costs the glass a rebuild.
        guard amount - appliedTint >= 0.04 || (amount == 1 && appliedTint < 1) else { return }
        appliedTint = amount
        let effect = Self.tintedGlass(amount)
        for bubble in bubbles { bubble.glass.effect = effect }
    }

    /// The merged blue drop swells, and the checkmark is drawn on it.
    func finish() {
        success.notificationOccurred(.success)
        tintBegin = nil
        orbitLink?.invalidate()
        orbitLink = nil
        if appliedTint < 1 {
            let effect = Self.tintedGlass(1)
            for bubble in bubbles { bubble.glass.effect = effect }
        }
        // All of them, still one drop: hiding the merged bubbles but one made the container rebuild the drop,
        // which flashed pale.
        let size = CGSize(width: Metrics.checkmark, height: Metrics.checkmark)
        for bubble in bubbles {
            // The rounding animated with the size: with `.capsule` the glass took the final size's radius at once,
            // so the small drop pinched into a diamond for its first frames and squared off in the overshoot.
            let current = bubble.glass.layer.presentation()?.bounds.height ?? bubble.glass.bounds.height
            bubble.glass.cornerConfiguration = .corners(radius: .fixed(current / 2))
            UIView.animate(withDuration: 0.55, delay: 0, usingSpringWithDamping: 0.6, initialSpringVelocity: 0, options: [.beginFromCurrentState]) {
                bubble.glass.bounds.size = size
                bubble.glass.cornerConfiguration = .corners(radius: .fixed(size.height / 2))
            }
        }
        checkmarkSymbol.isHidden = false
        checkmarkSymbol.addSymbolEffect(.drawOn, options: .nonRepeating)

        shimmer.removeAllAnimations()
        caption.layer.mask = nil
        UIView.transition(with: caption, duration: 0.25, options: .transitionCrossDissolve) {
            self.caption.text = "Your feed is ready"
            self.caption.textColor = .label
        }
    }

    private func pulse(_ bubble: Bubble) {
        UIView.animate(withDuration: 0.16, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
            bubble.glass.bounds.size = CGSize(width: Metrics.bubblePulse, height: Metrics.bubblePulse)
            bubble.litIcon.alpha = 1
        } completion: { _ in
            guard !self.isFinished else { return }
            UIView.animate(withDuration: 0.45, delay: 0, usingSpringWithDamping: 0.6, initialSpringVelocity: 0) {
                bubble.glass.bounds.size = CGSize(width: Metrics.bubble, height: Metrics.bubble)
            }
            // Fades back without the spring's overshoot.
            UIView.animate(withDuration: 0.35, delay: 0, options: [.curveEaseInOut, .allowUserInteraction]) {
                bubble.litIcon.alpha = 0
            }
        }
    }
}

/// Holds the analysis weakly: a display link retains its target.
private final class AnalysisDisplayLinkTarget: NSObject {
    private weak var view: NewsFeedAnalysisView?

    init(_ view: NewsFeedAnalysisView) {
        self.view = view
    }

    @MainActor @objc func tick(_ link: CADisplayLink) {
        guard let view else {
            link.invalidate()
            return
        }
        view.tick()
    }
}

/// A row's percent; changed inside `withAnimation`, so its digits roll.
final class NewsFeedPercentModel: ObservableObject {
    @Published private(set) var percent = 0

    func set(_ percent: Int, animated: Bool) {
        guard percent != self.percent else { return }
        withAnimation(animated ? .snappy(duration: 0.3) : nil) {
            self.percent = percent
        }
    }
}

struct NewsFeedPercentText: View {
    @ObservedObject var model: NewsFeedPercentModel

    var body: some View {
        Text("\(model.percent)%")
            .font(.system(size: 15, weight: .medium).monospacedDigit())
            .contentTransition(.numericText(value: Double(model.percent)))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
    }
}

