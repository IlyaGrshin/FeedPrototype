#!/usr/bin/env python3
"""Records the $GRAM card's bundled market snapshot (FeedPrototype/Resources/GramMarketSnapshot.json).

The app shows this snapshot at once and replaces it with live data from the same API as soon as it
arrives (`GramMarket`), so the card works offline and opens without a loading state. Re-run it to
freshen the snapshot:

    python3 scripts/gram-market-snapshot.py

Binance's public market data API (no key, no geo-blocking: data-api.binance.vision). Toncoin was
renamed to Gram: GRAMUSDT trades since 2026-07-02, and the history before it is TONUSDT's, stitched
under it. The periods and intervals match `GramMarket.Period` in the app.
"""
import json
import os
import sys
import time
import urllib.request

API = "https://data-api.binance.vision/api/v3"
# Period → (interval, candle count): 7–8pt per candle on the card's chart.
PERIODS = {
    "1D": ("30m", 48),
    "1W": ("4h", 42),
    "1M": ("12h", 60),
    "1Y": ("1w", 52),
    "All": ("1M", 1000),
}
INTERVAL_SECONDS = {"30m": 1800, "4h": 14400, "12h": 43200, "1w": 604800, "1M": 2592000}


def get(path):
    with urllib.request.urlopen(API + path, timeout=20) as response:
        return json.load(response)


def klines(symbol, interval, limit, start=None):
    query = f"/klines?symbol={symbol}&interval={interval}&limit={limit}"
    if start is not None:
        query += f"&startTime={start}"
    return [[k[0] // 1000, float(k[1]), float(k[2]), float(k[3]), float(k[4])] for k in get(query)]


def period(interval, count):
    gram = klines("GRAMUSDT", interval, count)
    first = gram[0][0] if gram else int(time.time())
    if interval == "1M":
        start = 0
    else:
        start = (int(time.time()) - count * INTERVAL_SECONDS[interval]) * 1000
    if gram and len(gram) < count:
        ton = [k for k in klines("TONUSDT", interval, 1000, start) if k[0] < first]
        gram = ton[-(count - len(gram)):] + gram if interval != "1M" else ton + gram
    return gram


def circulating_supply():
    """CoinGecko's circulating supply for Gram (the-open-network): the card's market cap is it times the
    live price."""
    url = "https://api.coingecko.com/api/v3/coins/markets?vs_currency=usd&ids=the-open-network"
    with urllib.request.urlopen(url, timeout=20) as response:
        return float(json.load(response)[0]["circulating_supply"])


def main():
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    path = os.path.join(root, "FeedPrototype", "Resources", "GramMarketSnapshot.json")
    snapshot = {
        "generated": int(time.time()),
        "price": float(get("/ticker/price?symbol=GRAMUSDT")["price"]),
        "circulatingSupply": circulating_supply(),
        "periods": {name: period(*spec) for name, spec in PERIODS.items()},
    }
    with open(path, "w") as file:
        json.dump(snapshot, file, separators=(",", ":"))
    for name, candles in snapshot["periods"].items():
        print(name, len(candles), "candles", file=sys.stderr)
    print("price", snapshot["price"], "→", path, file=sys.stderr)


if __name__ == "__main__":
    main()
