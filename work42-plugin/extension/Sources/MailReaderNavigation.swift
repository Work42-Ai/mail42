import Foundation

/// When the reader's web view is pointed at a message, and what the extension can tell of whether the page showed up.
///
/// The host reports its tabs after every change, including the person's own (a link followed inside the message moves the
/// tab's live address). The web view is therefore pointed at a message once per *attempt* at it (`MailModel.readerAttempt`),
/// never because a later state update shows a different address: that would bounce a clicked link back to the message.
struct MailReaderNavigation: Equatable {

    /// One attempt at showing one message.
    struct Page: Equatable, Sendable {
        let id: Int64
        let url: URL
        let attempt: Int
    }

    enum Step: Equatable {
        case stay
        case navigate
    }

    /// The attempt the web view was last pointed at (or found already on).
    private(set) var applied: Page?

    /// What to do for `page` now that the host reports the tab at `tabURL`, showing `address`. Asked on every state update; only a
    /// new attempt can answer `.navigate`.
    mutating func step(for page: Page, tabURL: URL?, address: String) -> Step {
        guard applied != page else { return .stay }
        applied = page
        // A surface built on this page loads it itself (its address is empty while it does, or already the page's). Anything else
        // (another message's page, or a link the person followed in an earlier showing of this one) is navigated away from.
        if tabURL == page.url, address.isEmpty || Self.isShowing(page.url, address: address) { return .stay }
        return .navigate
    }

    /// Whether the tab's live `address` is the page at `url`. Pages have a file name of their own (`m<id>-<random>.html`), which
    /// survives the host's own spelling of the address (host name, port, fragment).
    static func isShowing(_ url: URL, address: String) -> Bool {
        let name = url.lastPathComponent
        guard !name.isEmpty, name != "/" else { return false }
        return address.contains(name)
    }

    /// How long a page may go without its address showing before the message is read as text. The extension can't see the web
    /// view's load status, only the address the host reports; a page that never gets there is the signal.
    static let loadDeadline: Duration = .seconds(15)
}
