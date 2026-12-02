import Foundation
import NewsFeed

/// The News tab's two feeds ("For you" / "Added"), modeled on screenshots of Telegram's News tab: tech
/// channels, posts in English, photos from Lorem Picsum (`News<id>`, shared with the Paper prototype). The
/// avatars are Telegram's letter avatars.
enum MockNewsFeed {
    enum Feed: String, CaseIterable, Hashable {
        case forYou
        case added

        var title: String {
            switch self {
            case .forYou: "For you"
            case .added: "Added"
            }
        }
    }

    static func posts(_ feed: Feed) -> [NewsFeedPost] {
        switch feed {
        case .forYou: forYou
        case .added: added
        }
    }

    /// The feed's posts in the mix's proportions: topics take turns (smooth weighted round robin), each
    /// keeping its posts' order, and a topic at 0% drops out. The standard mix keeps the curated order.
    /// A tuned "For you" also draws on `topicPosts`, so every topic's slider has posts to bring in or push
    /// out: the curated feed has none for Games, Sports and Politics, and one or none for the others.
    static func posts(_ feed: Feed, mix: NewsFeedMix) -> [NewsFeedPost] {
        guard mix != .standard else { return posts(feed) }
        let posts = feed == .forYou ? forYou + topicPosts : posts(feed)
        var queues: [Topic: [NewsFeedPost]] = [:]
        for post in posts {
            queues[topic(of: post.channel), default: []].append(post)
        }
        var credits: [Topic: Double] = [:]
        var result: [NewsFeedPost] = []
        while true {
            let topics = Topic.allCases.filter { mix.share(of: $0) > 0 && !(queues[$0]?.isEmpty ?? true) }
            guard !topics.isEmpty else { break }
            let total = topics.reduce(0) { $0 + mix.share(of: $1) }
            for topic in topics {
                credits[topic, default: 0] += mix.share(of: topic)
            }
            let next = topics.max { credits[$0, default: 0] < credits[$1, default: 0] }!
            credits[next, default: 0] -= total
            result.append(queues[next]!.removeFirst())
        }
        return result
    }

    // MARK: Topics

    /// What the feed's tuning panel (`NewsFeedTuningPanel`) mixes: each channel writes about one.
    enum Topic: CaseIterable, Sendable {
        case ai, crypto, biotech, games, sports, health, psychology, politics

        var title: String {
            switch self {
            case .ai: "AI"
            case .crypto: "Crypto"
            case .biotech: "Biotech"
            case .games: "Games"
            case .sports: "Sports"
            case .health: "Health"
            case .psychology: "Psychology"
            case .politics: "Politics"
            }
        }

        /// Filled where SF Symbols has a fill (`sparkles` and `figure.run` are solid already; there's no `dna`).
        var symbol: String {
            switch self {
            case .ai: "sparkles"
            case .crypto: "bitcoinsign.circle.fill"
            case .biotech: "microbe.fill"
            case .games: "gamecontroller.fill"
            case .sports: "figure.run"
            case .health: "heart.fill"
            case .psychology: "brain.head.profile.fill"
            case .politics: "building.columns.fill"
            }
        }
    }

    static func topic(of channel: NewsFeedChannel) -> Topic {
        switch channel.id {
        case "decenter", "durov", "whistles", "wallet", "cryptodigest", "tondev", "money", "memes", "sofa", "idea": .crypto
        case "biofrontier": .biotech
        case "pixelpress", "speedrun": .games
        case "sportspulse", "trailtrack": .sports
        case "healthyhabits": .health
        case "mindmatters": .psychology
        case "capitolbrief", "metrodesk": .politics
        // The nearest topic for the channels outside the list.
        case "space": .biotech
        case "books": .psychology
        case "travel": .health
        // "ainews", "hiai", "agents", "eyai", "nn", "techinsider", "design".
        default: .ai
        }
    }

    // MARK: Channels

    /// Telegram's peer name colors (`PeerNameColor`, day theme) and letter avatar gradients (`AvatarNode`).
    private enum Palette {
        case red, orange, violet, green, cyan, blue, pink

        var nameColor: UInt32 {
            switch self {
            case .red: 0xCC5049
            case .orange: 0xD67722
            case .violet: 0x8D5ED4
            case .green: 0x40A920
            case .cyan: 0x309EBA
            case .blue: 0x368AD1
            case .pink: 0xB95789
            }
        }

        var gradient: (top: UInt32, bottom: UInt32) {
            switch self {
            case .red: (0xFF885E, 0xFF516A)
            case .orange: (0xFFCD6A, 0xFFA85C)
            case .violet: (0x82B1FF, 0x665FFF)
            case .green: (0xA0DE7E, 0x54CB68)
            case .cyan: (0x53EDD6, 0x28C9B7)
            case .blue: (0x72D5FD, 0x2A9EF1)
            case .pink: (0xE0A2F3, 0xD669ED)
            }
        }
    }

    private static func channel(_ id: String, _ title: String, _ letters: String, _ palette: Palette, verified: Bool = false) -> NewsFeedChannel {
        NewsFeedChannel(
            id: id, title: title,
            avatar: .letters(letters, top: palette.gradient.top, bottom: palette.gradient.bottom),
            nameColor: palette.nameColor, isVerified: verified
        )
    }

    private static let aiNews = channel("ainews", "AI Networks | Neural Net News", "AI", .violet)
    private static let hiAI = channel("hiai", "Hi, AI • Tech News", "HA", .red)
    private static let space = channel("space", "Space Today", "ST", .cyan, verified: true)
    private static let decenter = channel("decenter", "DeCenter — Blockchain, Bitcoin, Investing", "DC", .blue, verified: true)
    private static let agents = channel("agents", "Building Agents | Engineer's Notes", "BA", .orange)
    private static let ideaNews = channel("idea", "Idea News", "IN", .blue)
    private static let eyaiNews = channel("eyai", "eyeai news", "EN", .pink)
    private static let nn = channel("nn", "NN", "NN", .green, verified: true)
    private static let design = channel("design", "Design Code", "DC", .violet)
    private static let travel = channel("travel", "Where to Go", "WG", .green)
    private static let books = channel("books", "What to Read", "WR", .orange)
    private static let durov = NewsFeedChannel(id: "durov", title: "Pavel Durov", avatar: .image("NewsAvatarDurov"), nameColor: Palette.blue.nameColor, isVerified: true)
    private static let whistles = NewsFeedChannel(id: "whistles", title: "Whistles and Papers", avatar: .image("NewsAvatarWhistles"), nameColor: Palette.violet.nameColor, isVerified: false)

    private static let wallet = channel("wallet", "Wallet", "W", .blue, verified: true)
    private static let cryptoDigest = channel("cryptodigest", "Crypto Digest", "CD", .orange)
    private static let tonDev = channel("tondev", "Blockchain Dev", "BD", .violet)
    private static let money = channel("money", "Money, No Fluff", "MF", .green, verified: true)
    private static let memes = channel("memes", "Crypto Memes", "CM", .pink)
    private static let sofa = channel("sofa", "Couch Investing", "CI", .cyan)
    private static let techInsider = channel("techinsider", "Tech Insider", "TI", .red)

    private static let bioFrontier = channel("biofrontier", "BioFrontier", "BF", .cyan, verified: true)
    private static let pixelPress = channel("pixelpress", "Pixel Press", "PP", .violet)
    private static let speedrun = channel("speedrun", "Speedrun Daily", "SD", .red)
    private static let sportsPulse = channel("sportspulse", "Sports Pulse", "SP", .orange, verified: true)
    private static let trailTrack = channel("trailtrack", "Trail & Track", "TT", .green)
    private static let healthyHabits = channel("healthyhabits", "Healthy Habits", "HH", .green)
    private static let mindMatters = channel("mindmatters", "Mind Matters", "MM", .pink)
    private static let capitolBrief = channel("capitolbrief", "Capitol Brief", "CB", .blue, verified: true)
    private static let metroDesk = channel("metrodesk", "Metro Desk", "MD", .cyan)

    /// Both feeds and the posts only the search finds, once each: what the cashtag search looks through.
    static var allPosts: [NewsFeedPost] {
        var seen = Set<String>()
        return (forYou + added + topicPosts + gramSearchPosts).filter { seen.insert($0.id).inserted }
    }

    /// More posts about Gram, beyond the feeds: the "$GRAM" search's results under the card.
    static let gramSearchPosts: [NewsFeedPost] = [
        NewsFeedPost(
            id: "wallet-buy", channel: wallet, date: "2h", views: "312K",
            title: "💎 Buy $GRAM right inside Telegram",
            text: "You can now buy Gram with a card or Apple Pay without leaving the chat: open Wallet, tap **Buy** and pick an amount. The coins land in your balance within seconds, and you can send them to a friend just like a sticker.",
            media: .photos(["News26"])
        ),
        NewsFeedPost(
            id: "digest-day", channel: cryptoDigest, date: "40m", views: "27.3K",
            title: "📉 $GRAM over 24 hours: −6%",
            text: "Gram slid along with the market: spot volumes rose by half, and there were no large sales from the foundation's wallets. Analysts see $1.10 as the nearest support.\n\nOther coins of the day: $BTC −2.1%, $ETH −3.4%."
        ),
        NewsFeedPost(
            id: "dev-contracts", channel: tonDev, date: "5h", views: "6.8K",
            title: "Smart contracts after the rename to Gram",
            text: "Almost nothing has changed for developers: addresses, token standards and SDKs work as before, and the libraries only renamed the units — nanoton is now nanogram.\n\nThe repository already has a migration guide and a script that updates the constants in your project.",
            media: .photos(["News60"])
        ),
        NewsFeedPost(
            id: "money-shops", channel: money, date: "8h", views: "54.1K",
            title: "Where you can pay with Gram: five services",
            text: "We rounded up places that take Gram directly: two electronics stores, a delivery service, a streaming service and a travel agency. Everywhere you pay through Wallet in Telegram, and the rate is locked for 15 minutes.",
            media: .photos(["News20", "News1067"])
        ),
        NewsFeedPost(
            id: "memes-ath", channel: memes, date: "1h", views: "88.9K",
            text: "When you bought $GRAM at the top and now you're staring at the chart 🫠🚀",
            media: .photos(["News903"])
        ),
        NewsFeedPost(
            id: "sofa-portfolio", channel: sofa, date: "1d", views: "15.2K",
            title: "Gram in your portfolio: 5% or nothing?",
            text: "Why a retail investor might hold a little Gram, how to avoid emotional buys, and why rebalancing once a quarter beats trying to catch the bottom.\n\nhttps://invest-sofa.ru/gram",
            media: .link(NewsFeedLinkPreview(
                site: "invest-sofa.ru",
                title: "Gram in your portfolio: 5% or nothing?",
                text: "How much crypto belongs in a conservative portfolio, and how to work it out.",
                image: "News0"
            ))
        ),
        NewsFeedPost(
            id: "staking", channel: decenter, date: "6h", views: "23.5K",
            title: "Staking Gram: yield and risks",
            text: "Validators pay 3–4% a year in Gram, liquid staking a little less, but you can sell the coins at any moment. The main risk isn't the rate but the price: in dollars, one bad week for $GRAM easily eats the yield.",
            media: .photos(["News1076"])
        ),
        NewsFeedPost(
            id: "insider-wallets", channel: techInsider, date: "3h", views: "41.0K",
            title: "Gram goes mainstream inside Telegram",
            text: "Since the rename, Gram has become the default way to tip creators and pay for gifts in Telegram. Sending $GRAM takes two taps from the attachment menu, and recipients don't need to set anything up first."
        ),
        NewsFeedPost(
            id: "idea-profile-rate", channel: ideaNews, date: "9h", views: "9.7K",
            text: "Wallet's profile now shows the Gram to dollar rate with a chart for the day, week and year. Tapping $GRAM in any post opens a search for the coin."
        ),
    ]

    // MARK: Topics' posts

    /// Three posts for each topic beyond the curated feed, only in a tuned "For you" (`posts(_:mix:)`).
    static let topicPosts: [NewsFeedPost] = [
        // Biotech
        NewsFeedPost(
            id: "crispr-sickle", channel: bioFrontier, date: "2h", views: "21.4K",
            title: "🧬 A one-time CRISPR therapy keeps patients symptom-free for three years",
            text: "Follow-up data from the first sickle cell trial show that edited blood stem cells are still producing healthy hemoglobin. None of the 44 patients has needed a transfusion since the treatment."
        ),
        NewsFeedPost(
            id: "walrus-genome", channel: bioFrontier, date: "7h", views: "8.9K",
            title: "The walrus genome is finally complete",
            text: "Researchers assembled all 16 chromosomes and found the genes behind the animal's thick blubber and its ability to hold its breath for half an hour. The data are open for anyone studying Arctic species.",
            media: .photos(["News1084"])
        ),
        NewsFeedPost(
            id: "mrna-flu", channel: bioFrontier, date: "1d", views: "15.0K",
            title: "An mRNA flu shot that covers every known strain enters final trials",
            text: "Instead of guessing next season's strains, the vaccine targets the parts of the virus that barely change. If it works, a single shot could last several years."
        ),
        // Games
        NewsFeedPost(
            id: "controller-haptics", channel: pixelPress, date: "1h", views: "33.2K",
            title: "🎮 The new controller feels the rain",
            text: "Adaptive triggers now tighten with every step through mud, and the speaker plays raindrops right in your hands. Hands-on impressions after three hours with the dev kit.",
            media: .photos(["News96"])
        ),
        NewsFeedPost(
            id: "indie-hit", channel: pixelPress, date: "6h", views: "12.7K",
            title: "A two-person studio sold a million copies in a week",
            text: "The cozy lighthouse sim was made in evenings over four years. The developers say they still answer every bug report themselves."
        ),
        NewsFeedPost(
            id: "speedrun-record", channel: speedrun, date: "3h", views: "47.5K",
            title: "⏱ The 25-year-old platformer record falls by four seconds",
            text: "A runner from Finland found a clip through the castle wall that skips the last boss's second phase. The community spent the night verifying the run frame by frame."
        ),
        // Sports
        NewsFeedPost(
            id: "marathon-record", channel: sportsPulse, date: "2h", views: "58.3K",
            title: "🏃 A new marathon world record in Berlin",
            text: "The winner crossed the line in 2:00:35, taking 11 seconds off the old mark on a cool, windless morning. Pacers held a 2:51 per kilometer rhythm up to the 35th kilometer."
        ),
        NewsFeedPost(
            id: "coast-ultra", channel: trailTrack, date: "5h", views: "7.4K",
            title: "100 km along the cliffs",
            text: "Notes from a coastal ultra: 3,200 meters of climbing, two river crossings and a sunrise over the sea stacks at kilometer 70. Gear list and splits in the comments.",
            media: .photos(["News1050"])
        ),
        NewsFeedPost(
            id: "transfer-window", channel: sportsPulse, date: "9h", views: "24.1K",
            title: "The transfer window closes with a record spend",
            text: "Clubs in the top five leagues spent €4.1 billion this summer, a third of it in the last week. Most of the money went to defenders under 23."
        ),
        // Health
        NewsFeedPost(
            id: "berries-memory", channel: healthyHabits, date: "4h", views: "19.8K",
            title: "🍓 A cup of berries a day and your memory",
            text: "In a 12-week study, older adults who ate berries daily did better on word-recall tests than those who didn't. The effect was small but held across both groups.",
            media: .photos(["News1080"])
        ),
        NewsFeedPost(
            id: "veg-plate", channel: healthyHabits, date: "1d", views: "6.2K",
            title: "Half a plate of vegetables, without forcing it",
            text: "Five tricks that make it easy: roast instead of boil, start dinner with a salad, keep cut vegetables at eye level in the fridge, add greens to what you already cook, and season generously.",
            media: .photos(["News292"])
        ),
        NewsFeedPost(
            id: "sleep-hour", channel: healthyHabits, date: "8h", views: "11.5K",
            title: "Going to bed at the same hour matters more than sleeping longer",
            text: "A study of 60,000 sleep trackers found that a regular bedtime was linked to lower heart risk even when people slept less than seven hours."
        ),
        // Psychology
        NewsFeedPost(
            id: "loneliness", channel: mindMatters, date: "3h", views: "14.6K",
            title: "Why we feel lonely in a crowded city",
            text: "Researchers asked 2,000 people to log every conversation for a week. Loneliness tracked not with how many people they spoke to, but with whether anyone asked them a follow-up question.",
            media: .photos(["News349"])
        ),
        NewsFeedPost(
            id: "music-mood", channel: mindMatters, date: "10h", views: "5.9K",
            title: "🎹 Playing music lifts your mood more than listening to it",
            text: "Even beginners who practiced the piano for 15 minutes a day reported less anxiety after a month than a group that listened to the same pieces.",
            media: .photos(["News1082"])
        ),
        NewsFeedPost(
            id: "decision-fatigue", channel: mindMatters, date: "1d", views: "9.3K",
            title: "Decision fatigue is real, but it's not what you think",
            text: "It's less about running out of willpower and more about putting things off: people facing many small choices start defaulting to whatever needs no decision at all."
        ),
        // Politics
        NewsFeedPost(
            id: "transit-bill", channel: capitolBrief, date: "1h", views: "36.8K",
            title: "🏛 The transit bill passes the Senate",
            text: "The bill funds new rail lines in 12 states and rebuilds three major bridges. It now goes back to the House, where a vote is expected next week.",
            media: .photos(["News436"])
        ),
        NewsFeedPost(
            id: "budget-deal", channel: capitolBrief, date: "6h", views: "22.0K",
            title: "A budget deal is reached hours before the deadline",
            text: "Negotiators agreed on a two-year spending plan that keeps the government open and raises research funding by 6%. Both chambers still have to approve it."
        ),
        NewsFeedPost(
            id: "car-free-avenue", channel: metroDesk, date: "4h", views: "10.4K",
            title: "The city council votes to make the avenue car-free on weekends",
            text: "Starting in spring, 20 blocks of the avenue will be open only to people and bikes from Friday evening to Sunday night. Local shops asked for the pilot after last summer's street fair.",
            media: .photos(["News522"])
        ),
    ]

    // MARK: Feeds

    static let forYou: [NewsFeedPost] = [
        // t.me/durov/551 (a video of sending Grams in a chat; its frame with the stone), "money" → "$GRAM".
        NewsFeedPost(
            id: "durov-551", channel: durov, date: "Oct 10", views: "2.1M",
            text: "💸 If your wallet doesn't look like this, don't even bother sending me $GRAM for my birthday! 🎂",
            media: .photos(["NewsDurovGram"])
        ),
        // t.me/whistles_and_papers/578, translated (a screen recording of walt.io; its first frame).
        NewsFeedPost(
            id: "whistles-578", channel: whistles, date: "Nov 2", views: "516",
            text: "Looks like my terminal is open more often than Figma now, and it's not just drawing anymore: things have to be slopped into prod too. And if you're slopping, slop it beautifully, right?\n\nWe pumped up the landing page at walt.io — the very wallet that's been sitting in your Telegram menu all these years.\n\nFrom now on you can have even more fun than before. 😀 And it has quietly started teasing an update to the visuals to come.\n\nAI now lets me do things I never got around to before.\n— A 3D model that turns and renders live as you scroll, in three.js.\n— A clip-path on hover in the header.\n— Interactive feature widgets: prices and changes come from the API, the coin follows the cursor, and the chat even pulls the real time and read status.\n— No more illustrations and cover tasks: just a randomized hand-written shader turned into an image.\n— And other small improvements.\n\nBeing amazed by this in 2026 may be odd, but the level of nerdery here is such that torturing frontend devs with it would feel odd too. Now it's enough to bring an MR cleaned up with skills and a plain /simplify.",
            media: .photos(["NewsWhistlesWalt"])
        ),
        NewsFeedPost(
            id: "claude-vaults", channel: aiNews, date: "3h", views: "395",
            title: "🧬 Claude helped scientists uncover the structure of a mysterious protein particle",
            text: "Anthropic used Claude to study **vault particles** — hollow protein structures discovered back in 1986. Their exact purpose is still unknown.\n\nThe model went through hundreds of papers, cross-checked cryo-electron microscopy data and proposed three hypotheses about what the particles carry inside the cell. The team is already testing two of them in the lab.\n\nThe scientists say a review like this would have taken them several months.",
            media: .photos(["News1020", "News1036", "News1039"])
        ),
        NewsFeedPost(
            id: "gif-bot", channel: hiAI, date: "1h", views: "19.6K",
            title: "🌀 Make GIFs with GPT Image 2.6 in @GPT4Telegrambot",
            text: "We've added a new image generator to our bot. It makes pictures twice as fast and can also animate GIFs: describe a scene, and the bot turns it into a short looping clip.\n\nYou can try it for free — your first ten GIFs are on us.",
            media: .photos(["News1025"])
        ),
        NewsFeedPost(
            id: "webb-water", channel: space, date: "2h", views: "48.2K",
            title: "The James Webb telescope found water vapor around a rocky exoplanet",
            text: "Observations of a planet 40 light-years from Earth revealed traces of water in its thin atmosphere. It's the first such case for an Earth-sized planet: until now, vapor had only been found around gas giants and mini-Neptunes."
        ),
        NewsFeedPost(
            id: "fortune", channel: hiAI, date: "4h", views: "12.3K",
            title: "🔮 AI is putting fortune tellers, psychics and tarot readers out of work",
            text: "Virtual clairvoyants lay out the cards in a couple of seconds and answer around the clock. Fortune-telling parlors complain that clients are leaving for chatbots, and the most enterprising tarot readers are already launching their own.",
            media: .photos(["News1062"])
        ),
        NewsFeedPost(
            id: "usdc", channel: decenter, date: "2h", views: "31.4K",
            title: "🇺🇸 Samsung added USDC on Solana for Galaxy users in the US — you can now buy, hold and send digital dollars right in your phone's wallet",
            text: "The feature arrives in Samsung Wallet with the next update."
        ),
        NewsFeedPost(
            id: "gram-ticker", channel: decenter, date: "1h", views: "41.7K",
            title: "💎 Toncoin is now officially Gram",
            text: "Major exchanges have moved trading to the new ticker **$GRAM**: on Binance, the TON/USDT pair is now GRAM/USDT. Balances don't need converting — it's the same coin under a new name, and the price history is kept.\n\nIn Telegram, you can already send Gram right in a chat, like a sticker."
        ),
        NewsFeedPost(
            id: "agent-loop", channel: agents, date: "6h", views: "8.1K",
            title: "How an agent works: the plan–act–check loop",
            text: "When we dug into why our agent gets stuck on long tasks last Thursday, it turned out the problem wasn't the model but the checking: without it, every next step is built on an unverified previous one.\n\nWe put together a seven-point checklist that helped us cut the number of loops in half.\n\n1. Before every action, the agent writes down what it expects to see. If the result doesn't match, it doesn't move on but goes back to the plan.\n\n2. Checking is a separate step with a separate prompt. When an agent checks itself with the same context, it almost always agrees with itself.\n\n3. Long tasks are split into stages, each with a done criterion you can check without the model: a test, a build, a file diff.\n\n4. The context is cleared between stages. Only the previous stage's result carries over, not the whole history of attempts.\n\n5. No more than three attempts per error. Then the agent stops and describes what it tried and why it didn't work.\n\n6. Tools return short answers. A thousand lines of log in the context is a sure way to lose sight of the task.\n\n7. And most importantly: a human sees the plan before the work starts. We caught half of the loops at this step alone."
        ),
        NewsFeedPost(
            id: "gifts", channel: ideaNews, date: "5h", views: "22.7K",
            title: "🎁 The gift marketplace has vanished from Telegram",
            text: "Users noticed that the tab with gifts for sale has disappeared from profiles. Support says the section is moving to a new place and will be back in the next version.",
            media: .photos(["News1060", "News1059"])
        ),
        NewsFeedPost(
            id: "kimi", channel: eyaiNews, date: "23h", views: "13.9K",
            title: "Kimi K3.1 Pro weights",
            text: "Turns out that besides the updated post-training, Moonshot also tweaked the architecture a bit, replacing Gated MLA with Gated DSA, which made the model more efficient with long contexts. Congrats to all the GPU-rich.\n\nhttps://huggingface.co/moonshotai/Kimi-K3.1-Pro",
            media: .link(NewsFeedLinkPreview(
                site: "huggingface.co",
                title: "moonshotai/Kimi-K3.1-Pro · Hugging Face",
                text: "Image-Text-to-Text model with 2.8T parameters. Download, explore files and run it on Hugging Face.",
                image: "News1048"
            ))
        ),
        NewsFeedPost(
            id: "memory", channel: nn, date: "1h", views: "64.0K",
            title: "The memory crunch is back",
            text: "DDR5 module prices rose 40% over the quarter as manufacturers move their lines to memory for AI servers. Analysts expect the shortage to last at least until the end of next year.",
            media: .photos(["News1074"])
        ),
    ]

    static let added: [NewsFeedPost] = [
        NewsFeedPost(
            id: "gram-transfers", channel: ideaNews, date: "3h", views: "18.4K",
            title: "Gram transfers in chats: how they work",
            text: "Paperclip → Gram, an amount — and the transfer goes to the other person with no addresses and no fees between Telegram users. The recipient sees a card with the stone, and the money lands in their wallet right away.\n\nThe $GRAM to dollar rate shows under the amount before you send.",
            media: .photos(["News160"])
        ),
        NewsFeedPost(
            id: "liquid-glass", channel: design, date: "40m", views: "5.2K",
            title: "Glass that doesn't get in the way of reading",
            text: "We collected twelve examples where translucent panels work for the content, not against it. The general rule is simple: the more motion under a panel, the denser its backing should be.\n\nDetails and sources are in the article: https://design-code.ru/glass",
            media: .link(NewsFeedLinkPreview(
                site: "design-code.ru",
                title: "Glass that doesn't get in the way of reading",
                text: "Twelve interfaces where translucency helps, and three where it hurts.",
                image: "News1018"
            ))
        ),
        NewsFeedPost(
            id: "faroe", channel: travel, date: "2h", views: "11.8K",
            title: "🏔 The Faroe Islands without a car",
            text: "Buses and ferries connect almost every village, and the timetables are built around the connections. A week on the islands came out cheaper than with a rental, and I never once had to drive through an undersea tunnel in the dark.",
            media: .photos(["News1015", "News1016", "News1022", "News1044"])
        ),
        NewsFeedPost(
            id: "books-nov", channel: books, date: "5h", views: "3.4K",
            title: "Five books for November",
            text: "A short list for dark evenings: two novels, a story collection, a book about how cities work and one about the ocean. Under each, a couple of lines on why it's worth opening."
        ),
        NewsFeedPost(
            id: "claude-vaults-added", channel: aiNews, date: "3h", views: "395",
            title: "🧬 Claude helped scientists uncover the structure of a mysterious protein particle",
            text: "Anthropic used Claude to study **vault particles** — hollow protein structures discovered back in 1986. Their exact purpose is still unknown.",
            media: .photos(["News1020"])
        ),
        NewsFeedPost(
            id: "iceland", channel: travel, date: "1d", views: "9.6K",
            title: "Where to see the northern lights in November",
            text: "Three spots a couple of hours from Reykjavík where the sky is darkest, and an app that sends a notification when activity picks up.",
            media: .photos(["News1003"])
        ),
    ]
}

/// The feed's topic shares, summing to 1. The panel shows them as whole percents.
struct NewsFeedMix: Equatable, Sendable {
    /// In `MockNewsFeed.Topic.allCases` order.
    var shares: [Double]

    /// The feed as curated: mostly AI, then crypto (32 / 24 / 10 / 6 / 6 / 8 / 8 / 6%).
    static let standard = NewsFeedMix(shares: [0.32, 0.24, 0.10, 0.06, 0.06, 0.08, 0.08, 0.06])

    func share(of topic: MockNewsFeed.Topic) -> Double {
        shares[MockNewsFeed.Topic.allCases.firstIndex(of: topic)!]
    }

    /// Whole percents summing to 100 (largest remainder), so the labels always add up.
    var percents: [Int] {
        let exact = shares.map { $0 * 100 }
        var percents = exact.map { Int($0.rounded(.down)) }
        let order = exact.indices.sorted { exact[$0] - Double(percents[$0]) > exact[$1] - Double(percents[$1]) }
        for index in order.prefix(max(0, 100 - percents.reduce(0, +))) {
            percents[index] += 1
        }
        return percents
    }
}
