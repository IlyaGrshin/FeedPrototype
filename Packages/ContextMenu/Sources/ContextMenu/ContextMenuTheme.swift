import UIKit
import Display

/// What the menu reads of Telegram's `PresentationData`: the `contextMenu` colors of `PresentationTheme`, the
/// list accent and check colors (links, badges), `overallDarkAppearance` (glass and highlight) and the lists'
/// font size. Values from Telegram's default themes (`TelegramPresentationData/Sources/DefaultDayPresentationTheme
/// .swift`, `DefaultDarkPresentationTheme.swift`). A class, as Telegram compares themes by identity.
public final class ContextMenuTheme {
    /// How action rows are laid out (not in Telegram).
    public enum ItemLayout {
        /// Telegram's: icon column on the left (centered at 36pt), title at 60pt, 220pt minimum width, 20pt
        /// separators inset 18pt.
        case telegram
        /// The system iOS 26 `UIMenu`'s, measured on a SwiftUI `Menu` in the simulator: a checkmark column
        /// (`ContextMenuActionItem.isChecked`) centered at 27.67pt, icons centered at 55.17pt, titles at 79pt,
        /// 250pt minimum width, 21pt separators inset 24pt.
        case system
    }

    public let itemLayout: ItemLayout
    public let overallDarkAppearance: Bool
    public let dimColor: UIColor
    public let itemSeparatorColor: UIColor
    public let sectionSeparatorColor: UIColor
    public let primaryColor: UIColor
    public let secondaryColor: UIColor
    public let destructiveColor: UIColor
    /// `theme.list.itemAccentColor`.
    public let accentColor: UIColor
    /// `theme.list.itemCheckColors.fillColor` / `.foregroundColor` (badges).
    public let badgeFillColor: UIColor
    public let badgeForegroundColor: UIColor
    /// `presentationData.listsFontSize.baseDisplaySize` at the default text size.
    public let baseFontSize: CGFloat

    public init(
        itemLayout: ItemLayout = .telegram,
        overallDarkAppearance: Bool,
        dimColor: UIColor,
        itemSeparatorColor: UIColor,
        sectionSeparatorColor: UIColor,
        primaryColor: UIColor,
        secondaryColor: UIColor,
        destructiveColor: UIColor,
        accentColor: UIColor,
        badgeFillColor: UIColor,
        badgeForegroundColor: UIColor,
        baseFontSize: CGFloat = 17.0
    ) {
        self.itemLayout = itemLayout
        self.overallDarkAppearance = overallDarkAppearance
        self.dimColor = dimColor
        self.itemSeparatorColor = itemSeparatorColor
        self.sectionSeparatorColor = sectionSeparatorColor
        self.primaryColor = primaryColor
        self.secondaryColor = secondaryColor
        self.destructiveColor = destructiveColor
        self.accentColor = accentColor
        self.badgeFillColor = badgeFillColor
        self.badgeForegroundColor = badgeForegroundColor
        self.baseFontSize = baseFontSize
    }

    /// Telegram's default day theme.
    public static let day = ContextMenuTheme(
        overallDarkAppearance: false,
        dimColor: UIColor(rgb: 0x000a26, alpha: 0.2),
        itemSeparatorColor: UIColor(rgb: 0x3c3c43, alpha: 0.2),
        sectionSeparatorColor: UIColor(rgb: 0x8a8a8a, alpha: 0.2),
        primaryColor: UIColor(rgb: 0x000000),
        secondaryColor: UIColor(rgb: 0x000000, alpha: 0.5),
        destructiveColor: UIColor(rgb: 0xff3b30),
        accentColor: UIColor(rgb: 0x0088ff),
        badgeFillColor: UIColor(rgb: 0x0088ff),
        badgeForegroundColor: UIColor(rgb: 0xffffff)
    )

    /// The day theme with the system menu's row layout and separator (black at 8%: the line measured
    /// rgb(231, 232, 233) over the glass's rgb(251, 252, 253)).
    public static let systemDay = ContextMenuTheme(
        itemLayout: .system,
        overallDarkAppearance: false,
        dimColor: UIColor(rgb: 0x000a26, alpha: 0.2),
        itemSeparatorColor: UIColor(rgb: 0x000000, alpha: 0.08),
        sectionSeparatorColor: UIColor(rgb: 0x8a8a8a, alpha: 0.2),
        primaryColor: UIColor(rgb: 0x000000),
        secondaryColor: UIColor(rgb: 0x000000, alpha: 0.5),
        destructiveColor: UIColor(rgb: 0xff3b30),
        accentColor: UIColor(rgb: 0x0088ff),
        badgeFillColor: UIColor(rgb: 0x0088ff),
        badgeForegroundColor: UIColor(rgb: 0xffffff)
    )

    /// Telegram's default dark (night) theme.
    public static let night = ContextMenuTheme(
        overallDarkAppearance: true,
        dimColor: UIColor(rgb: 0x000000, alpha: 0.6),
        itemSeparatorColor: UIColor(rgb: 0xffffff, alpha: 0.15),
        sectionSeparatorColor: UIColor(rgb: 0x000000, alpha: 0.2),
        primaryColor: UIColor(rgb: 0xffffff),
        secondaryColor: UIColor(rgb: 0xffffff, alpha: 0.5),
        destructiveColor: UIColor(rgb: 0xeb5545),
        accentColor: UIColor(rgb: 0xffffff),
        badgeFillColor: UIColor(rgb: 0xffffff),
        badgeForegroundColor: UIColor(rgb: 0x000000)
    )
}
