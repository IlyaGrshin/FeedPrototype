import Foundation
import UIKit
import PriceChart

/// The periods the asset card switches between.
public enum NewsFeedMarketPeriod: String, CaseIterable, Sendable {
    case day = "1D"
    case week = "1W"
    case month = "1M"
    case year = "1Y"
    case all = "All"

    /// After the change: "+$0.012 (+1.05%) Past day".
    var changeTitle: String {
        switch self {
        case .day:
            return "Past day"
        case .week:
            return "Past week"
        case .month:
            return "Past month"
        case .year:
            return "Past year"
        case .all:
            return "All time"
        }
    }
}

/// A cashtag's asset as the search shows it on its first card: the current price, the change over the
/// selected period and the period's chart. The app owns the data (it loads the candles and the live price
/// and hands them in); the card only reads it and reports the user's choices, so the state survives the
/// list recycling the card's node.
public final class NewsFeedMarket {
    /// "GRAM".
    public let ticker: String
    /// "Gram".
    public let name: String
    /// A round icon, drawn at 40pt.
    public let icon: UIImage?
    /// A live view drawn instead of `icon` (Gram's Metal stone), centered on the icon's place at its own size
    /// (and taking its own touches): the card makes it once per node and keeps it while the node shows this
    /// market.
    public var makeIconView: (() -> UIView)?

    public private(set) var period: NewsFeedMarketPeriod
    public private(set) var style: PriceChartStyle
    public private(set) var candles: [NewsFeedMarketPeriod: [PriceCandle]] = [:]

    /// The card's "Buy" was pressed.
    public var buy: () -> Void = {}
    /// The card selected a period: load (or refresh) its candles.
    public var periodSelected: (NewsFeedMarketPeriod) -> Void = { _ in }

    private var livePrice: Double?
    /// The card has drawn its chart up from the axis once; it doesn't again when the list makes it anew.
    var didPlayAppearance = false
    /// Coins in circulation: the market cap is this times the price.
    public private(set) var circulatingSupply: Double?

    public func update(circulatingSupply: Double) {
        guard circulatingSupply != self.circulatingSupply else {
            return
        }
        self.circulatingSupply = circulatingSupply
        self.node?.marketUpdated(animated: true)
    }

    /// Now, at the live price (or the last close).
    var marketCap: Double? {
        guard let supply = self.circulatingSupply, let price = self.livePrice ?? self.currentCandles.last?.close else {
            return nil
        }
        return supply * price
    }

    /// The card showing the market, told about every change.
    weak var node: NewsFeedAssetItemNode?

    public init(ticker: String, name: String, icon: UIImage?, period: NewsFeedMarketPeriod = .day, style: PriceChartStyle = .line) {
        self.ticker = ticker
        self.name = name
        self.icon = icon
        self.period = period
        self.style = style
    }

    public func update(candles: [PriceCandle], for period: NewsFeedMarketPeriod) {
        var candles = candles
        // Fresh candles close at the last trade; the live price (another source) goes on from where it is,
        // or the price would jump to the trade and back.
        if let livePrice = self.livePrice, var last = candles.last {
            last.close = livePrice
            last.high = max(last.high, livePrice)
            last.low = min(last.low, livePrice)
            candles[candles.count - 1] = last
        }
        self.candles[period] = candles
        if period == self.period {
            self.node?.marketUpdated(animated: true)
        }
    }

    /// A live price: the last candle of every period closes at it (and stretches its high or low).
    public func update(price: Double) {
        self.livePrice = price
        var changed = false
        for (period, candles) in self.candles {
            guard var last = candles.last, last.close != price else {
                continue
            }
            last.close = price
            last.high = max(last.high, price)
            last.low = min(last.low, price)
            var updated = candles
            updated[updated.count - 1] = last
            self.candles[period] = updated
            changed = changed || period == self.period
        }
        if changed {
            self.node?.marketUpdated(animated: true)
        }
    }

    public func select(period: NewsFeedMarketPeriod) {
        guard period != self.period else {
            return
        }
        self.period = period
        self.periodSelected(period)
        self.node?.marketUpdated(animated: true)
    }

    public func select(style: PriceChartStyle) {
        guard style != self.style else {
            return
        }
        self.style = style
        self.node?.marketUpdated(animated: true)
    }

    /// Debug: scrubs the shown card's chart at `fraction` of its width (nil lets go).
    public func debugScrub(at fraction: CGFloat?) {
        self.node?.debugScrub(at: fraction)
    }

    var currentCandles: [PriceCandle] {
        return self.candles[self.period] ?? []
    }
}
