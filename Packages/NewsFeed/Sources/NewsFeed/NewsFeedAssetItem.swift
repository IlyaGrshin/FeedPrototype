import Foundation
import UIKit
import AsyncDisplayKit
import Display
import SwiftSignalKit
import SwiftUI
import PriceChart

/// The cashtag search's first row: the asset's card, on the feed's own white with the posts' 16pt insets
/// (the chart runs edge to edge). Its icon, name and ticker, the price (or, while a finger scrubs the
/// chart, the price then; its digits roll as it changes, SwiftUI's `numericText`) with the change over the period, the period's
/// chart, the periods and the line / candles switch beside them, and "Buy" under them. Fixed height: the data changes inside
/// it, never its size.
final class NewsFeedAssetItem: ListViewItem {
    let market: NewsFeedMarket

    init(market: NewsFeedMarket) {
        self.market = market
    }

    static let height: CGFloat = Layout.height

    var neighborDescriptor: AnyEquatable {
        return .noNeighborInfluence
    }

    var approximateHeight: CGFloat {
        return NewsFeedAssetItem.height
    }

    func nodeConfiguredForParams(async: @escaping (@escaping () -> Void) -> Void, params: ListViewItemLayoutParams, synchronousLoads: Bool, neighbors: ListViewItemNeighbors, completion: @escaping (ListViewItemNode, @escaping () -> (Signal<Void, NoError>?, (ListViewItemApply) -> Void)) -> Void) {
        Queue.mainQueue().async {
            let node = NewsFeedAssetItemNode()
            let layout = ListViewItemNodeLayout(contentSize: CGSize(width: params.width, height: NewsFeedAssetItem.height), insets: UIEdgeInsets())
            node.contentSize = layout.contentSize
            node.insets = layout.insets
            completion(node, {
                return (nil, { _ in
                    node.apply(item: self, width: params.width)
                })
            })
        }
    }

    func updateNode(async: @escaping (@escaping () -> Void) -> Void, node: @escaping () -> ListViewItemNode, params: ListViewItemLayoutParams, neighbors: ListViewItemNeighbors, animation: ListViewItemUpdateAnimation, completion: @escaping (ListViewItemNodeLayout, @escaping (ListViewItemApply) -> Void) -> Void) {
        Queue.mainQueue().async {
            let layout = ListViewItemNodeLayout(contentSize: CGSize(width: params.width, height: NewsFeedAssetItem.height), insets: UIEdgeInsets())
            completion(layout, { _ in
                (node() as? NewsFeedAssetItemNode)?.apply(item: self, width: params.width)
            })
        }
    }

    /// The card's metrics, in its own coordinates.
    enum Layout {
        /// The posts' (compact) side inset.
        static let padding: CGFloat = 16.0
        static let top: CGFloat = 12.0
        static let iconSize: CGFloat = 40.0
        static let priceTop: CGFloat = top + iconSize + 12.0
        static let priceHeight: CGFloat = 41.0
        static let changeHeight: CGFloat = 20.0
        /// As candles, the candle's open, high, low and close on a third line, over the chart's top (the
        /// plot moves down for it, `candlesTopInset`).
        static let candleLineHeight: CGFloat = 18.0
        static let chartTop: CGFloat = priceTop + priceHeight + 2.0 + changeHeight + 8.0
        static let chartHeight: CGFloat = 196.0
        /// The periods and the style switch, one row under the chart.
        static let controlsTop: CGFloat = chartTop + chartHeight + 8.0
        static let controlsHeight: CGFloat = 34.0
        /// "Buy": a large blue glass button under the periods.
        static let buyTop: CGFloat = controlsTop + controlsHeight + 14.0
        static let buyHeight: CGFloat = 50.0
        static let height: CGFloat = buyTop + buyHeight + 16.0
    }
}

private enum Theme {
    static let background = UIColor.white
    /// The style switch: the segmented control's track.
    static let control = UIColor(white: 0.0, alpha: 0.06)
    static let primary = UIColor.black
    static let secondary = UIColor(rgb: 0x8E8E93)
    static let up = UIColor(rgb: 0x34C759)
    /// Telegram's iOS 26 accent.
    static let buy = UIColor(rgb: 0x0088FF)
    static let down = UIColor(rgb: 0xFF3B30)

    static let nameFont = UIFont.systemFont(ofSize: 17.0, weight: .semibold)
    static let tickerFont = UIFont.systemFont(ofSize: 15.0)
}

final class NewsFeedAssetItemNode: ListViewItemNode {
    private let iconNode = ASImageNode()
    private let nameNode = ImmediateTextNode()
    private let tickerNode = ImmediateTextNode()
    /// Grows under the finger as the glass buttons beside it do (the segmented control's thumb, "Buy"), instead of
    /// `HighlightableButtonNode`'s dimming.
    private let styleButton = HighlightTrackingButtonNode()
    private let lineIconNode = ASImageNode()
    private let candlesIconNode = ASImageNode()
    private let chartNode: PriceChartNode
    /// The price and the change line: SwiftUI's `numericText` content transition rolls their changed digits
    /// (UIKit has no equivalent), hosted over the node.
    private let priceModel: NewsFeedPriceModel
    private let priceHost: UIHostingController<NewsFeedPriceView>
    /// A slow scrub rolls the digits candle by candle; a fast one sets them, as a roll (0.35 s) restarted by the next
    /// candle before it shows anything only blurs the numbers. Slow: the next candle comes this long after the last
    /// (candles 7–8pt apart: a finger under ~120 pt/s).
    private static let scrubRollInterval: CFTimeInterval = 0.06
    private var lastScrubChange: CFTimeInterval = 0
    /// The periods: the system segmented control, whose iOS 26 thumb turns to Liquid Glass under the finger
    /// and follows a drag, as the bar's "For you | Added" picker does.
    private let periodsControl = UISegmentedControl(items: NewsFeedMarketPeriod.allCases.map(\.rawValue))
    private let buyButton: UIButton = {
        var configuration = UIButton.Configuration.prominentGlass()
        configuration.buttonSize = .large
        configuration.cornerStyle = .capsule
        configuration.attributedTitle = AttributedString("Buy", attributes: AttributeContainer([.font: UIFont.systemFont(ofSize: 17.0, weight: .semibold)]))
        let button = UIButton(configuration: configuration)
        button.tintColor = Theme.buy
        return button
    }()

    private var market: NewsFeedMarket?
    /// The market's live icon (`NewsFeedMarket.makeIconView`), in place of `iconNode`.
    private var iconView: UIView?

    init() {
        self.chartNode = PriceChartNode(theme: PriceChartTheme(up: Theme.up, down: Theme.down, background: Theme.background))
        let priceModel = NewsFeedPriceModel()
        self.priceModel = priceModel
        self.priceHost = UIHostingController(rootView: NewsFeedPriceView(model: priceModel))
        self.priceHost.view.backgroundColor = .clear
        // It reaches over the chart's top: touches there are the chart's.
        self.priceHost.view.isUserInteractionEnabled = false
        self.priceHost.sizingOptions = []
        self.priceHost.safeAreaRegions = []

        super.init(layerBacked: false)

        for node in [self.iconNode, self.lineIconNode, self.candlesIconNode] {
            node.displaysAsynchronously = false
            node.displayWithoutProcessing = true
            node.isUserInteractionEnabled = false
        }
        for node in [self.nameNode, self.tickerNode] {
            node.displaysAsynchronously = false
            node.isUserInteractionEnabled = false
        }
        self.lineIconNode.image = NewsFeedAssetImages.lineIcon
        self.candlesIconNode.image = NewsFeedAssetImages.candlesIcon

        self.styleButton.backgroundColor = Theme.control
        self.styleButton.cornerRadius = NewsFeedAssetItem.Layout.controlsHeight / 2.0
        self.styleButton.addSubnode(self.lineIconNode)
        self.styleButton.addSubnode(self.candlesIconNode)
        self.styleButton.addTarget(self, action: #selector(self.stylePressed), forControlEvents: .touchUpInside)
        self.styleButton.highligthedChanged = { [weak self] highlighted in
            guard let view = self?.styleButton.view else {
                return
            }
            // Pressed: a quick grow; released: back with a little bounce.
            UIView.animate(springDuration: highlighted ? 0.25 : 0.4, bounce: highlighted ? 0.0 : 0.35, initialSpringVelocity: 0.0, delay: 0.0, options: [.allowUserInteraction, .beginFromCurrentState]) {
                view.transform = highlighted ? CGAffineTransform(scaleX: 1.15, y: 1.15) : .identity
            }
        }

        for node in [self.iconNode, self.nameNode, self.tickerNode, self.styleButton, self.chartNode] as [ASDisplayNode] {
            self.addSubnode(node)
        }

        // The candles' extremes, in the exchanges' $0.001 steps.
        self.chartNode.formatPrice = { formatPrice($0, digits: 3) }
        self.chartNode.candlesTopInset = NewsFeedAssetItem.Layout.candleLineHeight + 2.0
        self.chartNode.labelSideInset = NewsFeedAssetItem.Layout.padding
        self.chartNode.scrubbingChanged = { [weak self] index in
            guard let self else {
                return
            }
            // Letting go rolls back to the live price.
            let now = CACurrentMediaTime()
            let isSlow = index == nil || now - self.lastScrubChange >= NewsFeedAssetItemNode.scrubRollInterval
            self.lastScrubChange = now
            self.updateTexts(animated: isSlow)
        }
    }

    override func didLoad() {
        super.didLoad()
        self.view.addSubview(self.priceHost.view)
        self.periodsControl.addTarget(self, action: #selector(self.periodChanged), for: .valueChanged)
        self.view.addSubview(self.periodsControl)
        self.buyButton.addTarget(self, action: #selector(self.buyPressed), for: .touchUpInside)
        self.view.addSubview(self.buyButton)
    }

    func apply(item: NewsFeedAssetItem, width: CGFloat) {
        typealias L = NewsFeedAssetItem.Layout
        let isNewMarket = self.market !== item.market
        self.market = item.market
        item.market.node = self

        self.iconNode.frame = CGRect(x: L.padding, y: L.top, width: L.iconSize, height: L.iconSize)
        if isNewMarket {
            self.iconView?.removeFromSuperview()
            self.iconView = item.market.makeIconView?()
            if let iconView = self.iconView {
                // Above the price, which a grown stone reaches over.
                self.view.addSubview(iconView)
            }
        }
        if let iconView = self.iconView {
            self.iconNode.image = nil
            iconView.center = CGPoint(x: self.iconNode.frame.midX, y: self.iconNode.frame.midY)
        } else {
            self.iconNode.image = item.market.icon
        }

        let textLeft = self.iconNode.frame.maxX + 10.0
        let buttonFrame = CGRect(x: width - L.padding - L.controlsHeight, y: L.controlsTop, width: L.controlsHeight, height: L.controlsHeight)
        let textWidth = width - L.padding - textLeft
        self.nameNode.attributedText = NSAttributedString(string: item.market.name, font: Theme.nameFont, textColor: Theme.primary)
        self.tickerNode.attributedText = tickerLine(item.market)
        let nameSize = self.nameNode.updateLayout(CGSize(width: textWidth, height: 100.0))
        let tickerSize = self.tickerNode.updateLayout(CGSize(width: textWidth, height: 100.0))
        let textTop = self.iconNode.frame.midY - floor((nameSize.height + tickerSize.height) / 2.0)
        self.nameNode.frame = CGRect(origin: CGPoint(x: textLeft, y: textTop), size: nameSize)
        self.tickerNode.frame = CGRect(origin: CGPoint(x: textLeft, y: self.nameNode.frame.maxY), size: tickerSize)

        self.priceHost.view.frame = CGRect(x: L.padding, y: L.priceTop, width: width - L.padding * 2.0, height: L.priceHeight + 2.0 + L.changeHeight + 2.0 + L.candleLineHeight)

        self.buyButton.frame = CGRect(x: L.padding, y: L.buyTop, width: width - L.padding * 2.0, height: L.buyHeight)
        self.buyButton.setNeedsUpdateConfiguration()
        self.buyButton.configuration?.attributedTitle = AttributedString("Buy " + item.market.name, attributes: AttributeContainer([.font: UIFont.systemFont(ofSize: 17.0, weight: .semibold)]))

        // Not `frame`: it may be scaled by its press.
        self.styleButton.bounds = CGRect(origin: .zero, size: buttonFrame.size)
        self.styleButton.position = CGPoint(x: buttonFrame.midX, y: buttonFrame.midY)
        let iconSize = NewsFeedAssetImages.iconSize
        let iconFrame = CGRect(x: (L.controlsHeight - iconSize.width) / 2.0, y: (L.controlsHeight - iconSize.height) / 2.0, width: iconSize.width, height: iconSize.height)
        self.lineIconNode.frame = iconFrame
        self.candlesIconNode.frame = iconFrame

        self.chartNode.frame = CGRect(x: 0.0, y: L.chartTop, width: width, height: L.chartHeight)
        self.periodsControl.frame = CGRect(x: L.padding, y: L.controlsTop, width: buttonFrame.minX - 12.0 - L.padding, height: L.controlsHeight)

        self.marketUpdated(animated: !isNewMarket)

        // The first time the card shows, its chart rises from the axis once the sheet has come up.
        if isNewMarket && !item.market.didPlayAppearance {
            item.market.didPlayAppearance = true
            self.chartNode.prepareAppearance()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                self?.chartNode.playAppearance()
            }
        }
    }

    /// The market changed (data, period, style): everything follows, animated unless the card just appeared.
    func marketUpdated(animated: Bool) {
        guard let market = self.market else {
            return
        }
        self.chartNode.setStyle(market.style, animated: animated)
        self.chartNode.setCandles(market.currentCandles, animated: animated)
        if let index = NewsFeedMarketPeriod.allCases.firstIndex(of: market.period), self.periodsControl.selectedSegmentIndex != index {
            self.periodsControl.selectedSegmentIndex = index
        }

        let transition: ContainedViewLayoutTransition = animated ? .animated(duration: 0.25, curve: .easeInOut) : .immediate
        // The button shows the style it switches to.
        transition.updateAlpha(node: self.lineIconNode, alpha: market.style == .candles ? 1.0 : 0.0)
        transition.updateAlpha(node: self.candlesIconNode, alpha: market.style == .line ? 1.0 : 0.0)
        self.updateTexts(animated: animated)
    }

    /// The price and the change since the period opened: now, or at the scrubbed candle with its date.
    private func updateTexts(animated: Bool) {
        guard let market = self.market else {
            return
        }
        let candles = market.currentCandles
        let scrubbed = self.chartNode.scrubIndex.flatMap { candles.indices.contains($0) ? candles[$0] : nil }
        let price = scrubbed?.close ?? candles.last?.close

        var state = NewsFeedPriceModel.State(price: price ?? 0.0, priceText: price.map { formatPrice($0) } ?? "—")
        if let price, let open = candles.first?.open, open > 0.0 {
            let delta = price - open
            let sign = delta >= 0.0 ? "+" : "\u{2212}"
            let percent = String(format: "%.2f", abs(delta) / open * 100.0)
            state.change = delta
            state.changeText = "\(sign)\(formatPrice(abs(delta))) (\(sign)\(percent)%)"
            state.isUp = delta >= 0.0
            state.caption = scrubbed.map { formatDate($0.time, period: market.period) } ?? market.period.changeTitle
        }
        // The scrubbed candle's prices, or the last one's.
        if let candle = scrubbed ?? candles.last {
            let values = [("O", candle.open), ("H", candle.high), ("L", candle.low), ("C", candle.close)]
            state.candleText = values.map { "\($0.0) \(formatNumber($0.1, digits: 3))" }.joined(separator: "  ")
        }
        state.showsCandle = market.style == .candles
        self.priceModel.update(state, animated: animated)

        // The market cap follows the price.
        let ticker = tickerLine(market)
        if self.tickerNode.attributedText?.string != ticker.string {
            self.tickerNode.attributedText = ticker
            let size = self.tickerNode.updateLayout(CGSize(width: self.bounds.width - NewsFeedAssetItem.Layout.padding - self.tickerNode.frame.minX, height: 100.0))
            self.tickerNode.frame = CGRect(origin: self.tickerNode.frame.origin, size: size)
        }
    }

    @objc private func periodChanged() {
        let periods = NewsFeedMarketPeriod.allCases
        guard periods.indices.contains(self.periodsControl.selectedSegmentIndex) else {
            return
        }
        self.market?.select(period: periods[self.periodsControl.selectedSegmentIndex])
    }

    @objc private func buyPressed() {
        self.market?.buy()
    }

    @objc private func stylePressed() {
        guard let market = self.market else {
            return
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        market.select(style: market.style == .line ? .candles : .line)
    }

    func debugScrub(at fraction: CGFloat?) {
        self.chartNode.debugScrub(at: fraction)
    }
}

/// What the price view shows; changed inside `withAnimation`, so its numbers roll.
final class NewsFeedPriceModel: ObservableObject {
    struct State: Equatable {
        var price: Double
        var priceText: String
        var change: Double = 0.0
        var changeText: String = ""
        var isUp: Bool = true
        var caption: String = ""
        /// "O 1.162  H 1.165  L 1.160  C 1.162", shown as candles.
        var candleText: String = ""
        var showsCandle = false
    }

    @Published private(set) var state = State(price: 0.0, priceText: "")

    func update(_ state: State, animated: Bool) {
        guard state != self.state else {
            return
        }
        if animated {
            withAnimation(.snappy(duration: 0.35)) {
                self.state = state
            }
        } else {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                self.state = state
            }
        }
    }
}

/// "$1.112" over "−$0.075 (−6.32%)  Past day", their digits rolling as they change.
struct NewsFeedPriceView: View {
    @ObservedObject var model: NewsFeedPriceModel

    var body: some View {
        let state = self.model.state
        VStack(alignment: .leading, spacing: 2.0) {
            Text(state.priceText)
                .font(.system(size: 34.0, weight: .bold).monospacedDigit())
                .foregroundStyle(Color(Theme.primary))
                .contentTransition(.numericText(value: state.price))
                .frame(height: NewsFeedAssetItem.Layout.priceHeight)
            HStack(spacing: 8.0) {
                Text(state.changeText)
                    .foregroundStyle(Color(state.isUp ? Theme.up : Theme.down))
                    .contentTransition(.numericText(value: state.change))
                Text(state.caption)
                    .foregroundStyle(Color(Theme.secondary))
                    .contentTransition(.opacity)
            }
            .font(.system(size: 15.0, weight: .medium).monospacedDigit())
            .lineLimit(1)
            .frame(height: NewsFeedAssetItem.Layout.changeHeight)
            Text(state.candleText)
                .font(.system(size: 13.0, weight: .medium).monospacedDigit())
                .foregroundStyle(Color(Theme.secondary))
                .lineLimit(1)
                .contentTransition(.numericText())
                .frame(height: NewsFeedAssetItem.Layout.candleLineHeight)
                .opacity(state.showsCandle ? 1.0 : 0.0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

// MARK: - Formatting

/// "GRAM · Market Cap $3.19B".
private func tickerLine(_ market: NewsFeedMarket) -> NSAttributedString {
    var text = market.ticker
    if let cap = market.marketCap {
        text += " \u{00B7} Market Cap " + formatLargeAmount(cap)
    }
    return NSAttributedString(string: text, font: Theme.tickerFont, textColor: Theme.secondary)
}

/// "$3.19B", "$412.5M", "$1.02T".
private func formatLargeAmount(_ value: Double) -> String {
    let units: [(Double, String)] = [(1e12, "T"), (1e9, "B"), (1e6, "M"), (1e3, "K")]
    for (scale, suffix) in units where value >= scale {
        let scaled = value / scale
        return "$" + String(format: scaled >= 100.0 ? "%.1f" : "%.2f", scaled) + suffix
    }
    return formatPrice(value)
}

/// "1.162": a candle's price, without the currency.
private func formatNumber(_ value: Double, digits: Int) -> String {
    let formatter = NumberFormatter()
    formatter.numberStyle = .decimal
    formatter.locale = Locale(identifier: "en_US")
    formatter.minimumFractionDigits = digits
    formatter.maximumFractionDigits = digits
    return formatter.string(from: NSNumber(value: value)) ?? String(value)
}

/// "$1.1153": four decimals under $10 (the live index moves in the fourth), two above, grouped thousands.
private func formatPrice(_ value: Double, digits: Int? = nil) -> String {
    let formatter = NumberFormatter()
    formatter.numberStyle = .decimal
    formatter.locale = Locale(identifier: "en_US")
    let digits = digits ?? (value < 10.0 ? 4 : 2)
    formatter.minimumFractionDigits = digits
    formatter.maximumFractionDigits = digits
    return "$" + (formatter.string(from: NSNumber(value: value)) ?? String(value))
}

private let shortDateFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US")
    formatter.setLocalizedDateFormatFromTemplate("MMMd HH:mm")
    return formatter
}()

private let longDateFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US")
    formatter.setLocalizedDateFormatFromTemplate("MMMd yyyy")
    return formatter
}()

/// A scrubbed candle's time: with the hour within a month, with the year beyond.
private func formatDate(_ time: Double, period: NewsFeedMarketPeriod) -> String {
    let date = Date(timeIntervalSince1970: time)
    switch period {
    case .day, .week, .month:
        return shortDateFormatter.string(from: date)
    case .year, .all:
        return longDateFormatter.string(from: date)
    }
}

// MARK: - Images

enum NewsFeedAssetImages {
    static let iconSize = CGSize(width: 20.0, height: 20.0)

    /// A rising zigzag: switches to the line.
    static let lineIcon: UIImage? = generateImage(iconSize, rotatedContext: { size, context in
        context.clear(CGRect(origin: .zero, size: size))
        context.setStrokeColor(UIColor.black.cgColor)
        context.setLineWidth(1.8)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.move(to: CGPoint(x: 2.0, y: 15.0))
        context.addLine(to: CGPoint(x: 7.0, y: 9.0))
        context.addLine(to: CGPoint(x: 11.0, y: 12.5))
        context.addLine(to: CGPoint(x: 18.0, y: 4.5))
        context.strokePath()
    })

    /// Three candlesticks: switches to the candles.
    static let candlesIcon: UIImage? = generateImage(iconSize, rotatedContext: { size, context in
        context.clear(CGRect(origin: .zero, size: size))
        context.setFillColor(UIColor.black.cgColor)
        let candles: [(x: CGFloat, wick: (CGFloat, CGFloat), body: (CGFloat, CGFloat))] = [
            (4.0, (5.0, 17.0), (8.0, 14.0)),
            (10.0, (2.0, 14.0), (4.0, 11.0)),
            (16.0, (6.0, 18.0), (9.0, 15.5)),
        ]
        for candle in candles {
            context.fill(CGRect(x: candle.x - 0.75, y: candle.wick.0, width: 1.5, height: candle.wick.1 - candle.wick.0))
            let body = CGRect(x: candle.x - 2.25, y: candle.body.0, width: 4.5, height: candle.body.1 - candle.body.0)
            context.addPath(UIBezierPath(roundedRect: body, cornerRadius: 1.0).cgPath)
            context.fillPath()
        }
    })
}
