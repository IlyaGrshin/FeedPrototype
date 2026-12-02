import Foundation
import UIKit
import Display

/// Fonts, colors and metrics of the feed, measured on iPhone screenshots of Telegram's News tab
/// (402pt wide, @3x). Light only, like the rest of the prototype's Telegram screens.
enum NewsFeedTheme {
    static let primaryText = UIColor.black
    /// The compact row's text, the dates and the view counts.
    static let secondaryText = UIColor(rgb: 0x8E8E93)
    static let link = UIColor(rgb: 0x3B86F7)
    static let verified = UIColor(rgb: 0x3B86F7)
    /// `list.itemPlainSeparatorColor`.
    static let separator = UIColor(rgb: 0xC8C7CB)
    static let mediaPlaceholder = UIColor(rgb: 0xEFEFF4)

    enum Compact {
        static let sideInset: CGFloat = 16
        static let avatarSize: CGFloat = 16
        static let avatarTop: CGFloat = 11
        /// Between the avatar and the name, and the name (with its badge) and the date.
        static let spacing: CGFloat = 4
        static let thumbnailSize: CGFloat = 82
        static let thumbnailInset: CGFloat = 8
        static let thumbnailCornerRadius: CGFloat = 8
        /// Between the text column and the thumbnail.
        static let thumbnailSpacing: CGFloat = 16
        static let textLines = 3

        static let titleFont = UIFont.systemFont(ofSize: 15, weight: .semibold)
        static let dateFont = UIFont.systemFont(ofSize: 14)
        static let textFont = UIFont.systemFont(ofSize: 15)
    }

    enum Expanded {
        static let avatarSize: CGFloat = 36
        static let avatarLeft: CGFloat = 8
        static let avatarTop: CGFloat = 5
        /// The column of the name, the text and the media.
        static let contentLeft: CGFloat = 54
        static let rightInset: CGFloat = 16
        /// The text is cut after this many lines, with "Show more" under it.
        static let textLines = 9
        static let mediaHeight: CGFloat = 270
        static let mediaCornerRadius: CGFloat = 6
        /// Between an album's photos.
        static let albumSpacing: CGFloat = 4
        static let bottomInset: CGFloat = 8

        static let titleFont = UIFont.systemFont(ofSize: 14, weight: .semibold)
        static let metaFont = UIFont.systemFont(ofSize: 13)
        static let textFont = UIFont.systemFont(ofSize: 17)
        static let boldTextFont = UIFont.systemFont(ofSize: 17, weight: .semibold)

        /// The link preview: a 3pt bar in the name color over a tint of it, 17pt narrower than the text.
        static let linkWidthReduction: CGFloat = 17
        static let linkBarWidth: CGFloat = 3
        static let linkInset: CGFloat = 6
        static let linkCornerRadius: CGFloat = 6
        static let linkFont = UIFont.systemFont(ofSize: 15)
        static let linkBoldFont = UIFont.systemFont(ofSize: 15, weight: .semibold)
        static let linkImageHeight: CGFloat = 161
    }
}
