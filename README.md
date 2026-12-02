# Feed Prototype

An iOS 26 prototype of a News tab for Telegram: a feed of channel posts built the way Telegram builds its
lists, on Telegram-iOS's own `Display` framework (AsyncDisplayKit nodes in a `ListView`). UI only: posts
are mocked; only the `$GRAM` market card fetches live prices.

## What's in it

- **Feed**: "For you" and "Added", swiped between like Telegram's chat folders. A Compact / Expanded toggle
  morphs every post between a row with a thumbnail and a full post with an album, sticky avatars and
  "Show more" / "Show less".
- **Search**: a field over the list that filters the feed as you type.
- **Cashtags**: `$TICKER` in a post opens a search sheet with a market card (price, chart as a line or
  candles with scrubbing, periods, and a Metal stone for Gram) and a "Buy Gram" sheet.
- **Tuning panel** (the sparkles button): sliders for the feed's topic mix in Telegram's context menu,
  morphing out of the button's glass, with an "Apply" animation and a shockwave over the screen as the
  feed refreshes.
- **Tab bar**: Telegram's iOS 26 tab bar ported to UIKit. It minimizes to a circle as you scroll down.
  Chats and Settings are placeholders.

## Run

Requires Xcode 26 or later and the iOS 26 SDK. The app is iPhone-only and runs in portrait.

```sh
open FeedPrototype.xcodeproj   # scheme FeedPrototype, any iPhone simulator
```

To run on a device, pick your team under Signing & Capabilities and change the bundle identifier
(`com.example.feedprototype`).

The project is generated with [XcodeGen](https://github.com/yonaskolb/XcodeGen). After adding or removing
files, edit `project.yml` and run `xcodegen generate`.

### Launch arguments

Add these to the scheme's arguments to script a state, for example for recordings:

| Argument | Effect |
| --- | --- |
| `-newsFeedMode expanded` | Opens the feed expanded |
| `-newsFeedSearch <query>` | Opens the search with a query |
| `-newsFeedScroll "700,-200"` | Scrolls by each distance in turn, 1.5 s apart |
| `-newsFeedShowMore <post id>` | Opens a post's full text |
| `-newsFeedSwitch YES` | Flips "For you" / "Added" every 1.5 s |
| `-newsFeedRefresh YES` | Reloads the feed every 3 s |
| `-newsFeedTune YES` / `apply` / `cycle` | Opens the tuning panel (`apply` also applies a mix) |
| `-newsCashtag GRAM` | Opens the `$GRAM` sheet a second after launch |
| `-newsCashtagSheet full` | Lifts that sheet to full screen |
| `-newsCashtagBuy YES` | Opens "Buy Gram" from it |
| `-newsChartPeriod 1W`, `-newsChartStyle candles` | The chart's period and style |
| `-newsChartScrub 0.6` | Holds a finger on the chart at 60% |
| `-newsChartDemo YES` | Plays through periods and styles |

## Layout

- `FeedPrototype/`: the app. `FeedScreen` is the tab, `NewsFeedView` hosts the feed node,
  `CashtagSearchController` is the cashtag sheet, and `NewsFeedTuningPanel` is the tuning panel.
  Mock posts are in `Model/MockNewsFeed.swift`, and market data comes from `Model/GramMarket.swift`.
- `Packages/NewsFeed`: the feed, search list, cashtag card, edge effects and tab bar (Swift 5, like Display).
- `Packages/PriceChart`: the line and candlestick chart.
- `Packages/ContextMenu`: Telegram's context menu (reference-button path) with its glass and liquid-morph
  modules. Vendored, see its `VENDORED`.
- `Packages/Display`: Telegram-iOS's `Display` with AsyncDisplayKit, SwiftSignalKit and their
  dependencies, vendored unchanged by `scripts/vendor-display.sh`. See its `README.md`.
- `Packages/GramDiamond`: the Metal stone on the Gram card.

## Market data

The `$GRAM` card opens on a bundled snapshot (`FeedPrototype/Resources/GramMarketSnapshot.json`;
regenerate with `python3 scripts/gram-market-snapshot.py`). It then loads candles from Bybit's public
spot API (Binance's public market data as a fallback) and a live index price from Bybit's public ticker
stream. No keys are needed. Offline, it stays on the snapshot.

## License

GPL-2.0, see `LICENSE`. Large parts are taken from or ported from
[Telegram-iOS](https://github.com/TelegramMessenger/Telegram-iOS), which is GPL-2.0, so the whole project
is a derivative work under the same license.

Post photos come from [Lorem Picsum](https://picsum.photos) (Unsplash). Channel names and post texts are
mock content for demonstration.
