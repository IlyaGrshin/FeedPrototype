import Foundation
import UIKit
import NewsFeed
import PriceChart

/// $GRAM's market for the cashtag card: candles for each period and the live price, from Binance's public
/// market data API (data-api.binance.vision: free, no key, not geo-blocked); the live price is Bybit's
/// GRAM index from its public ticker stream. Toncoin was renamed to Gram:
/// GRAMUSDT trades since 2026-07-02, so periods reaching further back are stitched onto TONUSDT's history.
///
/// The card opens on the bundled snapshot (`GramMarketSnapshot.json`, `scripts/gram-market-snapshot.py`)
/// at once and morphs to the live data when it arrives; offline it stays on the snapshot.
@MainActor
final class GramMarket {
    let market: NewsFeedMarket
    private var tasks: [Task<Void, Never>] = []

    /// The live price reaches the card at most once a second, the latest one: the index sometimes sends a few
    /// within a fraction of a second ($1.0968 → $1.0978 → $1.0971), and each started a new roll of the digits
    /// over the last. Held back until the shown period's fresh candles are in: measured against the bundled
    /// snapshot's open, the first live price showed a change that the fresh candles corrected half a second
    /// later (−7.30% → −5.14%).
    private static let priceInterval: Duration = .seconds(1)
    private var pendingPrice: Double?
    private var lastPricePush: ContinuousClock.Instant?
    private var pricePushTask: Task<Void, Never>?
    private var hasFreshCandles = false

    init() {
        // `-newsChartPeriod 1W` / `-newsChartStyle candles` open the card that way.
        let defaults = UserDefaults.standard
        let period = defaults.string(forKey: "newsChartPeriod").flatMap(NewsFeedMarketPeriod.init(rawValue:)) ?? .day
        let style: PriceChartStyle = defaults.string(forKey: "newsChartStyle") == "candles" ? .candles : .line
        self.market = NewsFeedMarket(ticker: "GRAM", name: "Gram", icon: Self.icon, period: period, style: style)
        // Gram's card shows the live stone instead of its flat badge (only Gram has one).
        self.market.makeIconView = { GramCardStone.makeView() }
        let snapshot = Self.snapshot()
        for (period, candles) in snapshot.periods {
            self.market.update(candles: candles, for: period)
        }
        if let supply = snapshot.circulatingSupply {
            self.market.update(circulatingSupply: supply)
        }
        self.market.periodSelected = { [weak self] period in
            MainActor.assumeIsolated {
                self?.load(period)
            }
        }
    }

    /// Loads every period (the shown one first), follows the trades live and refreshes the shown period's
    /// candles every minute (so a new candle starts when the last one's interval is over).
    func start() {
        guard self.tasks.isEmpty else {
            return
        }
        let first = self.market.period
        self.load(first)
        for period in NewsFeedMarketPeriod.allCases where period != first {
            self.load(period)
        }
        self.streamIndexPrice()
        // Should the shown period's candles not come, the live price goes through anyway.
        self.tasks.append(Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard let self, !self.hasFreshCandles else { return }
            self.hasFreshCandles = true
            self.pushPendingPrice()
        })
        self.tasks.append(Task { [weak self] in
            if let supply = try? await Self.fetchCirculatingSupply() {
                self?.market.update(circulatingSupply: supply)
            }
        })
        self.tasks.append(Task { [weak self] in
            while !Task.isCancelled, self != nil {
                try? await Task.sleep(for: .seconds(60))
                guard let period = self?.market.period, let candles = try? await Self.fetchCandles(period), !candles.isEmpty else {
                    continue
                }
                self?.market.update(candles: candles, for: period)
            }
        })
    }

    /// The live price: Bybit's USD index for GRAM (`usdIndexPrice`, averaged across exchanges, six decimals)
    /// from its ticker stream, about once a second. Trades themselves move in $0.001 steps on every
    /// exchange and GRAM trades every few seconds, mostly at the same price, so a trade feed hardly moved.
    /// Dropped, it reconnects after 1, 2, 4… up to 30 s, polling the index once meanwhile.
    private func streamIndexPrice() {
        self.tasks.append(Task { [weak self] in
            var delay: Double = 1
            // Until stopped, or until the sheet that owns the market is gone.
            while !Task.isCancelled, self != nil {
                let socket = URLSession.shared.webSocketTask(with: URL(string: "wss://stream.bybit.com/v5/public/spot")!)
                socket.resume()
                // Bybit drops a connection without a ping for 20 s.
                let ping = Task {
                    while !Task.isCancelled {
                        try? await Task.sleep(for: .seconds(15))
                        try? await socket.send(.string(#"{"op":"ping"}"#))
                    }
                }
                do {
                    try await socket.send(.string(#"{"op":"subscribe","args":["tickers.GRAMUSDT"]}"#))
                    while !Task.isCancelled {
                        let message = try await withTaskCancellationHandler {
                            try await socket.receive()
                        } onCancel: {
                            socket.cancel(with: .goingAway, reason: nil)
                        }
                        guard case let .string(text) = message, let price = Self.indexPrice(text) else { continue }
                        self?.receive(price: price)
                        delay = 1
                    }
                } catch {}
                ping.cancel()
                socket.cancel(with: .goingAway, reason: nil)
                if let price = try? await Self.fetchPrice() {
                    self?.receive(price: price)
                }
                try? await Task.sleep(for: .seconds(delay))
                delay = min(delay * 2, 30)
            }
        })
    }

    private func receive(price: Double) {
        pendingPrice = price
        guard hasFreshCandles, pricePushTask == nil else { return }
        let clock = ContinuousClock()
        if let last = lastPricePush, clock.now - last < Self.priceInterval {
            // The latest price, once the interval is over.
            pricePushTask = Task { [weak self] in
                try? await Task.sleep(until: last + Self.priceInterval, clock: clock)
                guard let self else { return }
                self.pricePushTask = nil
                self.pushPendingPrice()
            }
        } else {
            pushPendingPrice()
        }
    }

    private func pushPendingPrice() {
        guard let price = pendingPrice else { return }
        pendingPrice = nil
        lastPricePush = ContinuousClock().now
        market.update(price: price)
    }

    /// `{"topic":"tickers.GRAMUSDT","data":{"usdIndexPrice":"1.115357",…}}`.
    private nonisolated static func indexPrice(_ text: String) -> Double? {
        guard let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let ticker = object["data"] as? [String: Any] else { return nil }
        return (ticker["usdIndexPrice"] as? String).flatMap(Double.init)
    }

    func stop() {
        for task in self.tasks {
            task.cancel()
        }
        self.tasks = []
        self.pricePushTask?.cancel()
        self.pricePushTask = nil
    }

    private func load(_ period: NewsFeedMarketPeriod) {
        self.tasks.append(Task { [weak self] in
            guard let candles = try? await Self.fetchCandles(period), !candles.isEmpty, let self else {
                return
            }
            self.market.update(candles: candles, for: period)
            // The shown period's fresh candles let the live price through; it's applied in the same pass, so the
            // card rolls once from the snapshot to both.
            if !self.hasFreshCandles && period == self.market.period {
                self.hasFreshCandles = true
                self.pushPendingPrice()
            }
        })
    }

    private nonisolated static let api = "https://data-api.binance.vision/api/v3"

    /// Each period's interval and candle count: 7–8pt per candle on the card's chart (~5pt bodies). At ~3pt
    /// (96 quarter hours a day) the candles read as specks, many of them flat, GRAM moving in $0.001 steps.
    private nonisolated static func interval(_ period: NewsFeedMarketPeriod) -> (name: String, seconds: Double, count: Int) {
        switch period {
        case .day: ("30m", 1_800, 48)
        case .week: ("4h", 14_400, 42)
        case .month: ("12h", 43_200, 60)
        case .year: ("1w", 604_800, 52)
        case .all: ("1M", 2_592_000, 1000)
        }
    }

    private nonisolated static func fetchPrice() async throws -> Double {
        let url = URL(string: "https://api.bybit.com/v5/market/tickers?category=spot&symbol=GRAMUSDT")!
        let (data, _) = try await URLSession.shared.data(from: url)
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let result = object["result"] as? [String: Any], let list = result["list"] as? [[String: Any]],
              let price = (list.first?["usdIndexPrice"] as? String).flatMap(Double.init) else {
            throw URLError(.cannotParseResponse)
        }
        return price
    }

    /// CoinGecko's circulating supply (free, no key): the card's market cap is it times the live price.
    private nonisolated static func fetchCirculatingSupply() async throws -> Double {
        let url = URL(string: "https://api.coingecko.com/api/v3/coins/markets?vs_currency=usd&ids=the-open-network")!
        let (data, _) = try await URLSession.shared.data(from: url)
        guard let rows = try JSONSerialization.jsonObject(with: data) as? [[String: Any]],
              let supply = (rows.first?["circulating_supply"] as? NSNumber)?.doubleValue else {
            throw URLError(.cannotParseResponse)
        }
        return supply
    }

    /// Bybit first: it's reachable where Binance isn't (on the iPhone the card stayed on the bundled snapshot,
    /// the live price stretching its stale last candle from $1.120 to $1.096 and the axis spanning the snapshot's
    /// day), the live price comes from it too, and its GRAMUSDT carries Toncoin's history from before the rename.
    /// Binance, with a short timeout, if it fails.
    private nonisolated static func fetchCandles(_ period: NewsFeedMarketPeriod) async throws -> [PriceCandle] {
        if let candles = try? await bybitCandles(period), !candles.isEmpty {
            return candles
        }
        return try await binanceCandles(period)
    }

    // MARK: Bybit

    /// Bybit's spot klines for each period, the same intervals as Binance's (`interval(_:)`) in its names.
    private nonisolated static func bybitInterval(_ period: NewsFeedMarketPeriod) -> (name: String, count: Int) {
        switch period {
        case .day: ("30", 48)
        case .week: ("240", 42)
        case .month: ("720", 60)
        case .year: ("W", 52)
        case .all: ("M", 1000)
        }
    }

    private nonisolated static func bybitCandles(_ period: NewsFeedMarketPeriod) async throws -> [PriceCandle] {
        let interval = bybitInterval(period)
        let url = URL(string: "https://api.bybit.com/v5/market/kline?category=spot&symbol=GRAMUSDT&interval=\(interval.name)&limit=\(interval.count)")!
        let (data, _) = try await URLSession.shared.data(from: url)
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let result = object["result"] as? [String: Any], let list = result["list"] as? [[String]] else {
            throw URLError(.cannotParseResponse)
        }
        // `[start ms, open, high, low, close, volume, turnover]`, newest first.
        let candles: [PriceCandle] = list.reversed().compactMap { row in
            guard row.count >= 5, let time = Double(row[0]), let open = Double(row[1]), let high = Double(row[2]),
                  let low = Double(row[3]), let close = Double(row[4]) else {
                return nil
            }
            return PriceCandle(time: time / 1000, open: open, high: high, low: low, close: close)
        }
        return candles
    }

    // MARK: Binance

    /// Blocked networks hold a request until it times out; the fallback shouldn't keep the card waiting.
    private nonisolated static let binanceSession: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 5
        return URLSession(configuration: configuration)
    }()

    private nonisolated static func binanceCandles(_ period: NewsFeedMarketPeriod) async throws -> [PriceCandle] {
        let interval = interval(period)
        var candles = try await klines(symbol: "GRAMUSDT", interval: interval.name, limit: interval.count, start: nil)
        guard let first = candles.first, candles.count < interval.count else {
            return candles
        }
        // Before the rename: Toncoin's candles up to Gram's first one.
        let start = period == .all ? 0 : Date().timeIntervalSince1970 - Double(interval.count) * interval.seconds
        let ton = try await klines(symbol: "TONUSDT", interval: interval.name, limit: 1000, start: start).filter { $0.time < first.time }
        candles = (period == .all ? ton : Array(ton.suffix(interval.count - candles.count))) + candles
        return candles
    }

    private nonisolated static func klines(symbol: String, interval: String, limit: Int, start: Double?) async throws -> [PriceCandle] {
        var query = "\(api)/klines?symbol=\(symbol)&interval=\(interval)&limit=\(limit)"
        if let start {
            query += "&startTime=\(Int64(start * 1000))"
        }
        let (data, _) = try await binanceSession.data(from: URL(string: query)!)
        guard let rows = try JSONSerialization.jsonObject(with: data) as? [[Any]] else {
            throw URLError(.cannotParseResponse)
        }
        return rows.compactMap { row in
            guard row.count >= 5, let time = (row[0] as? NSNumber)?.doubleValue,
                  let open = (row[1] as? String).flatMap(Double.init), let high = (row[2] as? String).flatMap(Double.init),
                  let low = (row[3] as? String).flatMap(Double.init), let close = (row[4] as? String).flatMap(Double.init) else {
                return nil
            }
            return PriceCandle(time: time / 1000, open: open, high: high, low: low, close: close)
        }
    }

    // MARK: Snapshot

    /// `{"circulatingSupply": 2851636003.6, "periods": {"1D": [[time, open, high, low, close], …], …}}`.
    private static func snapshot() -> (periods: [NewsFeedMarketPeriod: [PriceCandle]], circulatingSupply: Double?) {
        guard let url = Bundle.main.url(forResource: "GramMarketSnapshot", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let periods = object["periods"] as? [String: [[Double]]] else {
            return ([:], nil)
        }
        var result: [NewsFeedMarketPeriod: [PriceCandle]] = [:]
        for (name, rows) in periods {
            guard let period = NewsFeedMarketPeriod(rawValue: name) else { continue }
            result[period] = rows.filter { $0.count >= 5 }.map { PriceCandle(time: $0[0], open: $0[1], high: $0[2], low: $0[3], close: $0[4]) }
        }
        return (result, object["circulatingSupply"] as? Double)
    }

    // MARK: Icon

    /// Gram's logo as CoinGecko and the exchanges show it ("Gram_Circular_Badge"): the white diamond
    /// (`GramIcon`, its star cut out) on a flat #30A1F5 disc, the diamond 60% of the disc's width, 40pt.
    private static let icon: UIImage = {
        let size = CGSize(width: 40, height: 40)
        return UIGraphicsImageRenderer(size: size).image { context in
            let bounds = CGRect(origin: .zero, size: size)
            UIColor(red: 0x30 / 255, green: 0xA1 / 255, blue: 0xF5 / 255, alpha: 1).setFill()
            context.cgContext.fillEllipse(in: bounds)
            // The glyph spans 13 of its 18pt viewBox: a 33pt box makes it 24pt.
            let side: CGFloat = 33
            UIImage(named: "GramIcon")?.withTintColor(.white, renderingMode: .alwaysOriginal)
                .draw(in: CGRect(x: (size.width - side) / 2, y: (size.height - side) / 2 + 0.5, width: side, height: side))
        }
    }()
}
