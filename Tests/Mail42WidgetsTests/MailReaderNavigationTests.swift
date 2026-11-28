// What the reader's web view is told to do as the host reports its tabs (the pure part of MailWebBody).

import Foundation
import Testing
@testable import Mail42MailWidget

@Suite("MailReaderNavigation: when the reader's web view is pointed at a message")
struct MailReaderNavigationTests {

    private let pageA = URL(string: "http://127.0.0.1:5000/mail42-reader/m7-aaaa1111.html")!
    private let pageB = URL(string: "http://127.0.0.1:5000/mail42-reader/m8-bbbb2222.html")!
    private let newsletterLink = "https://news.example.com/article?id=1"

    private func page(_ id: Int64, _ url: URL, attempt: Int) -> MailReaderNavigation.Page {
        .init(id: id, url: url, attempt: attempt)
    }

    @Test("the first message is loaded by the surface itself: a tab already on it, still loading, is left alone")
    func firstMessageIsNotNavigatedTwice() {
        var navigation = MailReaderNavigation()
        #expect(navigation.step(for: page(7, pageA, attempt: 1), tabURL: pageA, address: "") == .stay)
        #expect(navigation.step(for: page(7, pageA, attempt: 1), tabURL: pageA, address: pageA.absoluteString) == .stay)
    }

    @Test("a tab that is not on the message yet is navigated there once, however many state updates follow")
    func navigatesOncePerAttempt() {
        var navigation = MailReaderNavigation()
        let b = page(8, pageB, attempt: 2)
        #expect(navigation.step(for: b, tabURL: pageA, address: pageA.absoluteString) == .navigate)
        #expect(navigation.step(for: b, tabURL: pageA, address: pageA.absoluteString) == .stay, "the same attempt is not asked twice")
        #expect(navigation.step(for: b, tabURL: nil, address: "") == .stay)
    }

    @Test("a link clicked in the message (the tab's live address moves) is not bounced back to the message")
    func clickedLinkIsNotBounced() {
        var navigation = MailReaderNavigation()
        let a = page(7, pageA, attempt: 1)
        #expect(navigation.step(for: a, tabURL: pageA, address: pageA.absoluteString) == .stay)
        // the reader then reports the address of the page the link opened, and a tab url that differs from the message's
        #expect(navigation.step(for: a, tabURL: pageA, address: newsletterLink) == .stay)
        #expect(navigation.step(for: a, tabURL: URL(string: newsletterLink), address: newsletterLink) == .stay)
    }

    @Test("a new attempt at the same message (Retry, or opening it again) is shown even if the tab url is the message's")
    func newAttemptIsShown() {
        var navigation = MailReaderNavigation()
        #expect(navigation.step(for: page(7, pageA, attempt: 1), tabURL: pageA, address: pageA.absoluteString) == .stay)
        // reopened later: the tab url still says the message's page, but the web view is on a link the person followed
        #expect(navigation.step(for: page(7, pageA, attempt: 3), tabURL: pageA, address: newsletterLink) == .navigate)
    }

    @Test("a fresh reader view over a web view that is already showing this message's page doesn't reload it")
    func freshViewOnTheSamePage() {
        var navigation = MailReaderNavigation()
        #expect(navigation.step(for: page(7, pageA, attempt: 4), tabURL: pageA, address: pageA.absoluteString) == .stay)
    }

    @Test("a page counts as shown when the live address carries its unique file name; nothing else does")
    func isShowing() {
        #expect(MailReaderNavigation.isShowing(pageA, address: pageA.absoluteString))
        #expect(MailReaderNavigation.isShowing(pageA, address: "http://localhost:5000/mail42-reader/m7-aaaa1111.html#top"))
        #expect(!MailReaderNavigation.isShowing(pageA, address: ""))
        #expect(!MailReaderNavigation.isShowing(pageA, address: pageB.absoluteString))
        #expect(!MailReaderNavigation.isShowing(pageA, address: newsletterLink))
        #expect(!MailReaderNavigation.isShowing(URL(string: "http://127.0.0.1:5000/")!, address: "http://127.0.0.1:5000/"),
                "a url with no file name proves nothing")
    }

    @Test("the wait for a page to show is bounded")
    func deadlineIsBounded() {
        #expect(MailReaderNavigation.loadDeadline > .seconds(5))
        #expect(MailReaderNavigation.loadDeadline <= .seconds(30))
    }
}
