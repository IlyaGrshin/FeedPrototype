import Foundation
import UIKit

/// A channel a post comes from.
public struct NewsFeedChannel: Equatable, Sendable {
    public enum Avatar: Equatable, Sendable {
        /// An asset in the app's bundle.
        case image(String)
        /// Telegram's letter avatar: initials on a top-to-bottom gradient (`AvatarNode`'s peer colors).
        case letters(String, top: UInt32, bottom: UInt32)
    }

    public var id: String
    public var title: String
    public var avatar: Avatar
    /// The peer's name color (`PeerNameColor`, day theme): the expanded post's channel name, and the
    /// link preview's bar, background tint and site name.
    public var nameColor: UInt32
    public var isVerified: Bool

    public init(id: String, title: String, avatar: Avatar, nameColor: UInt32, isVerified: Bool = false) {
        self.id = id
        self.title = title
        self.avatar = avatar
        self.nameColor = nameColor
        self.isVerified = isVerified
    }
}

/// A link preview under a post (Telegram's webpage attachment).
public struct NewsFeedLinkPreview: Equatable, Sendable {
    public var site: String
    public var title: String
    public var text: String
    /// An asset in the app's bundle.
    public var image: String?

    public init(site: String, title: String, text: String, image: String? = nil) {
        self.site = site
        self.title = title
        self.text = text
        self.image = image
    }
}

public struct NewsFeedPost: Equatable, Sendable, Identifiable {
    public enum Media: Equatable, Sendable {
        /// An album: the first photo is the compact row's thumbnail; expanded, they scroll sideways.
        case photos([String])
        case link(NewsFeedLinkPreview)
    }

    public var id: String
    public var channel: NewsFeedChannel
    /// "3h".
    public var date: String
    /// "13.9K".
    public var views: String
    /// The post's bold first paragraph, if it has one.
    public var title: String?
    /// The rest of the text. `**bold**` spans are bold; URLs and `@mentions` are links.
    public var text: String
    public var media: Media?

    public init(id: String, channel: NewsFeedChannel, date: String, views: String, title: String? = nil, text: String, media: Media? = nil) {
        self.id = id
        self.channel = channel
        self.date = date
        self.views = views
        self.title = title
        self.text = text
        self.media = media
    }

    /// The image the compact row shows on the right.
    var thumbnail: String? {
        switch self.media {
        case let .photos(photos):
            return photos.first
        case let .link(link):
            return link.image
        case .none:
            return nil
        }
    }
}

/// The feed's two layouts (the bar's Compact / Expanded toggle).
public enum NewsFeedMode: Equatable, Sendable {
    /// Rows like the chat list's: a small avatar and the name on the first line, three gray lines of
    /// text, the photo as a square thumbnail on the right.
    case compact
    /// Posts as in a channel: a 36pt avatar that sticks to the top while its post scrolls, the text with
    /// its bold title, "Show more", and the media full width.
    case expanded
}
