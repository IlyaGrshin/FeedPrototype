import UIKit
import SafariServices

/// What the asset card's "Buy Gram" opens: where Gram can be bought — Telegram's own products first, then the
/// exchanges that list GRAM/USDT. A system sheet (medium, then large) with an inset grouped list, UIKit by the
/// prototype's rule.
///
/// The products are mock (nothing behind them yet); an exchange opens its GRAM/USDT spot page in Safari.
final class BuyGramSheetController: UIViewController {
    private struct Option: Hashable {
        let id: String
        let title: String
        let subtitle: String
        /// An asset (the onramp's 30pt squared icons) for products; nil draws the exchange's monogram.
        let icon: String?
        let monogram: Monogram?
        let url: URL?
    }

    /// An exchange's tile: its initials on its color, at the products' icons' size and corners.
    private struct Monogram: Hashable {
        let text: String
        let background: UInt32
        let foreground: UInt32
    }

    private enum Section: Int, CaseIterable {
        case telegram
        case exchanges

        var title: String {
            switch self {
            case .telegram:
                return "In Telegram"
            case .exchanges:
                return "Exchanges"
            }
        }
    }

    private static let products: [Option] = [
        Option(id: "wallet", title: "Wallet", subtitle: "Bank card or Apple Pay, in seconds", icon: "MethodBankCard", monogram: nil, url: nil),
        Option(id: "p2p", title: "P2P Market", subtitle: "From other users, local payment methods", icon: "MethodP2P", monogram: nil, url: nil),
        Option(id: "swap", title: "Swap", subtitle: "Any crypto in your wallet for Gram", icon: "MethodCrypto", monogram: nil, url: nil),
        Option(id: "walt", title: "Walt", subtitle: "Buy and keep Grams in your own wallet", icon: "MethodWalt", monogram: nil, url: nil),
    ]

    private static func exchange(_ id: String, _ title: String, _ monogram: String, _ background: UInt32, _ foreground: UInt32 = 0xFFFFFF, url: String) -> Option {
        Option(id: id, title: title, subtitle: "GRAM/USDT", icon: nil, monogram: Monogram(text: monogram, background: background, foreground: foreground), url: URL(string: url))
    }

    /// The exchanges GramMarket reads (Bybit, Binance) and the others GRAM trades on.
    private static let exchanges: [Option] = [
        exchange("bybit", "Bybit", "B", 0x17181E, 0xF7A600, url: "https://www.bybit.com/en/trade/spot/GRAM/USDT"),
        exchange("binance", "Binance", "B", 0xF0B90B, 0x1E2026, url: "https://www.binance.com/en/trade/GRAM_USDT?type=spot"),
        exchange("okx", "OKX", "OKX", 0x000000, url: "https://www.okx.com/trade-spot/gram-usdt"),
        exchange("kucoin", "KuCoin", "K", 0x01BC8D, url: "https://www.kucoin.com/trade/GRAM-USDT"),
        exchange("bitget", "Bitget", "BG", 0x00B8C4, url: "https://www.bitget.com/spot/GRAMUSDT"),
        exchange("gate", "Gate", "G", 0x2354E6, url: "https://www.gate.io/trade/GRAM_USDT"),
        exchange("mexc", "MEXC", "M", 0x1D6CF2, url: "https://www.mexc.com/exchange/GRAM_USDT"),
        exchange("htx", "HTX", "HTX", 0x0B1B33, url: "https://www.htx.com/trade/gram_usdt"),
    ]

    private static let iconSize: CGFloat = 30
    /// The squared icons' corner (`rx="9"` in MethodBankCard.svg).
    private static let iconCornerRadius: CGFloat = 9

    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Section, Option>!

    /// The sheet in its navigation controller, ready to present.
    /// `expanded` opens it at the large detent (`-newsCashtagBuy large`, debug).
    static func makePresentable(expanded: Bool = false) -> UIViewController {
        let navigation = UINavigationController(rootViewController: BuyGramSheetController())
        navigation.modalPresentationStyle = .pageSheet
        if let sheet = navigation.sheetPresentationController {
            sheet.detents = [.medium(), .large()]
            sheet.prefersGrabberVisible = true
            sheet.prefersScrollingExpandsWhenScrolledToEdge = true
            if expanded {
                sheet.selectedDetentIdentifier = .large
            }
        }
        return navigation
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Buy Gram"
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in
            self?.dismiss(animated: true)
        })

        var configuration = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
        configuration.headerMode = .supplementary
        configuration.footerMode = .supplementary
        let layout = UICollectionViewCompositionalLayout.list(using: configuration)
        collectionView = UICollectionView(frame: view.bounds, collectionViewLayout: layout)
        collectionView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        collectionView.delegate = self
        // No focus ring: with a hardware keyboard the first row came up highlighted blue.
        collectionView.allowsFocus = false
        view.addSubview(collectionView)

        let cell = UICollectionView.CellRegistration<UICollectionViewListCell, Option> { cell, _, option in
            var content = UIListContentConfiguration.subtitleCell()
            content.text = option.title
            content.textProperties.font = .systemFont(ofSize: 17, weight: .semibold)
            content.secondaryText = option.subtitle
            content.secondaryTextProperties.font = .systemFont(ofSize: 14)
            content.secondaryTextProperties.color = UIColor(rgb: 0x8E8E93)
            content.textToSecondaryTextVerticalPadding = 1
            content.image = option.icon.flatMap { UIImage(named: $0) } ?? option.monogram.map(Self.image(for:))
            content.imageProperties.maximumSize = CGSize(width: Self.iconSize, height: Self.iconSize)
            content.imageToTextPadding = 15
            content.directionalLayoutMargins.top = 10
            content.directionalLayoutMargins.bottom = 9
            cell.contentConfiguration = content
            cell.accessories = [.disclosureIndicator()]
        }
        let header = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(elementKind: UICollectionView.elementKindSectionHeader) { header, _, indexPath in
            var content = UIListContentConfiguration.header()
            content.text = Section(rawValue: indexPath.section)?.title
            header.contentConfiguration = content
        }
        let footer = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(elementKind: UICollectionView.elementKindSectionFooter) { footer, _, indexPath in
            var content = UIListContentConfiguration.footer()
            switch Section(rawValue: indexPath.section) {
            case .telegram:
                content.text = "Grams bought in Telegram land in your balance right away."
            case .exchanges:
                content.text = "Opens the exchange's GRAM/USDT market. Withdraw to your Telegram address to send Grams in chats."
            case nil:
                break
            }
            footer.contentConfiguration = content
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { collectionView, indexPath, option in
            collectionView.dequeueConfiguredReusableCell(using: cell, for: indexPath, item: option)
        }
        dataSource.supplementaryViewProvider = { collectionView, kind, indexPath in
            if kind == UICollectionView.elementKindSectionHeader {
                return collectionView.dequeueConfiguredReusableSupplementary(using: header, for: indexPath)
            }
            return collectionView.dequeueConfiguredReusableSupplementary(using: footer, for: indexPath)
        }

        var snapshot = NSDiffableDataSourceSnapshot<Section, Option>()
        snapshot.appendSections(Section.allCases)
        snapshot.appendItems(Self.products, toSection: .telegram)
        snapshot.appendItems(Self.exchanges, toSection: .exchanges)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    /// The exchange's initials centered on its color, in the products' squircle; drawn once per row.
    private static func image(for monogram: Monogram) -> UIImage {
        let size = CGSize(width: iconSize, height: iconSize)
        return UIGraphicsImageRenderer(size: size).image { _ in
            let rect = CGRect(origin: .zero, size: size)
            UIColor(rgb: monogram.background).setFill()
            UIBezierPath(roundedRect: rect, cornerRadius: iconCornerRadius).fill()
            // Three letters get a smaller size so "OKX"/"HTX" fit the tile.
            let fontSize: CGFloat = monogram.text.count > 2 ? 9.5 : (monogram.text.count > 1 ? 12 : 16)
            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: fontSize, weight: .heavy),
                .foregroundColor: UIColor(rgb: monogram.foreground),
            ]
            let text = monogram.text as NSString
            let textSize = text.size(withAttributes: attributes)
            text.draw(at: CGPoint(x: (size.width - textSize.width) / 2, y: (size.height - textSize.height) / 2), withAttributes: attributes)
        }
    }
}

extension BuyGramSheetController: UICollectionViewDelegate {
    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard let url = dataSource.itemIdentifier(for: indexPath)?.url else {
            return
        }
        present(SFSafariViewController(url: url), animated: true)
    }
}
