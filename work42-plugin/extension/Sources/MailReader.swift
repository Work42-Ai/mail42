// MailReader.swift — the right-hand pane: a bar (aligned with the search field on the left), then a conversation as a
// stack of messages that open and close like an accordion (click a message to read it, click it again to fold it),
// or, with nothing selected, a quiet empty state.
//
// The body is the sanitised HTML `mail42 message read --html --out` wrote, put in Work42's theme (MailBodyTheme) and
// shown by the SDK's BrowserSurface with its chrome hidden. The surface owns highlight-to-comment; the resolver below
// only labels the comment so an agent can find the message again.

import SwiftUI
import Work42PluginKit
import Work42UI
#if os(iOS)
import UIKit
import WebKit
#endif

/// The height of the bar above the list (the search field) and above the reader. They are the same, so the line
/// under them is one straight line across the tile.
let mailBarHeight: CGFloat = 58

struct MailReaderPane: View {
    let model: MailModel
    let services: SessionServices

    var body: some View {
        // Back and search live in the tile's header, so the reader has no bar of its own.
        Group {
            if model.missingMessage {
                MailPlaceholder(
                    symbol: "tray", title: "This message is no longer in Mail",
                    text: "It may have been deleted, or it is in an account that isn\u{2019}t set up on this Mac.")
            } else if model.selectedEnvelope != nil {
                // A different conversation fades in; Back fades it out.
                MailThread(model: model, services: services)
                    .id(model.selectedEnvelope?.id)
                    .transition(.opacity)
            } else {
                MailEmptyReader(model: model)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Fade only between "nothing selected" and a conversation. Between two conversations the old web view is
        // replaced at once: fading one out while the next fades in leaves two web views alive together, and the
        // outgoing one's teardown switched highlight-to-comment off for the new one.
        .animation(.easeInOut(duration: 0.25), value: model.selectedEnvelope == nil)
        .animation(.easeInOut(duration: 0.25), value: model.missingMessage)
    }
}

// MARK: - Nothing selected

private struct MailEmptyReader: View {
    let model: MailModel

    var body: some View {
        VStack(spacing: DT.s12) {
            ZStack {
                RoundedRectangle(cornerRadius: 22, style: .continuous).fill(DT.systemAccent.opacity(0.12))
                Image(systemName: "envelope.open.fill")
                    .font(.system(size: 34, weight: .regular))
                    .foregroundStyle(DT.systemAccent)
            }
            .frame(width: 84, height: 84)
            Text("No message selected").font(.system(size: DT.f15, weight: .semibold))
            Text(summary)
                .font(.system(size: DT.f12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            HStack(spacing: DT.s12) {
                hint("\u{2191} \u{2193}", "move")
                hint("\u{21A9}", "open")
                hint("\u{2318}N", "new message")
                hint("\u{238B}", "back")
            }
            .padding(.top, DT.s8)
        }
        .padding(DT.s20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var summary: String {
        let unread = model.unreadInView
        if model.envelopes.isEmpty { return "Nothing in \(model.title) yet." }
        return unread > 0
            ? "\(unread.formatted()) unread in \(model.title).\nPick a conversation on the left to read it here."
            : "You\u{2019}re all caught up in \(model.title).\nPick a conversation on the left to read it here."
    }

    private func hint(_ keys: String, _ label: String) -> some View {
        HStack(spacing: 6) {
            Text(keys)
                .font(.system(size: DT.f10, weight: .medium, design: .rounded))
                .padding(.horizontal, 7).padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(DT.chipFill))
            Text(label).font(.system(size: DT.f11)).foregroundStyle(.secondary)
        }
    }
}

// MARK: - The conversation

/// Every message of the conversation as a row; the open one shows its header and body in place.
private struct MailThread: View {
    let model: MailModel
    let services: SessionServices

    var body: some View {
        let messages = model.thread.isEmpty ? (model.selectedEnvelope.map { [$0] } ?? []) : model.thread
        let openIndex = messages.firstIndex { $0.id == model.expandedID }

        if let openIndex {
            VStack(spacing: 0) {
                if openIndex > 0 { folded(Array(messages[..<openIndex])) }
                MailOpenMessage(model: model, services: services, envelope: messages[openIndex])
                    .frame(maxHeight: .infinity)
                if openIndex < messages.count - 1 { folded(Array(messages[(openIndex + 1)...])) }
            }
            // No animation here: opening another message swaps the web view, and two alive at once break the
            // highlight-to-comment pipeline (see MailReaderPane).
        } else {
            // Everything folded: the whole conversation as rows.
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(messages) { message in
                        MailCollapsedRow(model: model, envelope: message)
                        Divider().opacity(0.3)
                    }
                }
            }
        }
    }

    /// Folded messages above or below the open one; they scroll when there are many, so the open one keeps its room.
    private func folded(_ messages: [MailEnvelope]) -> some View {
        ScrollView {
            VStack(spacing: 0) {
                ForEach(messages) { message in
                    VStack(spacing: 0) {
                        MailCollapsedRow(model: model, envelope: message)
                        Divider().opacity(0.3)
                    }
                    .transition(.opacity)
                }
            }
        }
        .frame(maxHeight: 136)
        .fixedSize(horizontal: false, vertical: messages.count <= 3)
    }
}

/// A message of the conversation as one line. Clicking opens it.
private struct MailCollapsedRow: View {
    let model: MailModel
    let envelope: MailEnvelope

    var body: some View {
        Button { model.toggle(envelope.id) } label: {
            HStack(spacing: 10) {
                Image(systemName: "chevron.right")
                    .font(.system(size: DT.f10, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .frame(width: 10)
                    .modifier(MailHoverNudge())
                Circle()
                    .fill(envelope.isRead ? Color.clear : DT.systemAccent)
                    .frame(width: 7, height: 7)
                MailAvatar(person: envelope.from, size: 26, isMe: model.isMine(envelope), mine: model.me)
                Text(model.senderName(envelope))
                    .font(.system(size: DT.f12, weight: .medium))
                    .lineLimit(1)
                if model.isMine(envelope) {
                    Text("Sent")
                        .font(.system(size: DT.f9, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6).padding(.vertical, 1)
                        .background(Capsule().fill(DT.chipFill))
                }
                Text(envelope.snippet ?? envelope.subject)
                    .font(.system(size: DT.f11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text(MailDates.short(envelope.date)).font(.system(size: DT.f11)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, DT.s20)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - The open message

private struct MailOpenMessage: View {
    let model: MailModel
    let services: SessionServices
    let envelope: MailEnvelope

    var body: some View {
        VStack(spacing: 0) {
            MailMessageHeader(model: model, envelope: envelope)
            if !model.attachments.isEmpty {
                MailAttachmentCards(model: model, attachments: model.attachments)
            }
            if model.readerTruncated {
                // The paired Mac cut a very long body: never show it as the whole message.
                HStack(spacing: DT.s8) {
                    Image(systemName: "text.append").foregroundStyle(.secondary)
                    Text(MailModel.truncatedNotice).font(.callout).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Button("Open in Mail") { Task { await model.openExpandedInMail() } }.glassPlainCapsule()
                }
                .padding(.horizontal, DT.s12)
                .padding(.vertical, DT.s8)
            }
            Divider().opacity(0.4)
            MailBodyView(model: model, services: services)
        }
    }
}

private struct MailMessageHeader: View {
    let model: MailModel
    let envelope: MailEnvelope

    var body: some View {
        HStack(alignment: .top, spacing: DT.s12) {
            MailAvatar(person: envelope.from, size: 40, isMe: model.isMine(envelope), mine: model.me)
            VStack(alignment: .leading, spacing: 4) {
                // The top line folds the message again.
                HStack(spacing: DT.s8) {
                    Text(model.senderName(envelope))
                        .font(.system(size: DT.f13, weight: .semibold))
                        .textSelection(.enabled)
                    if let addr = envelope.from.addr, addr != envelope.from.display {
                        Text(addr).font(.system(size: DT.f11)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: DT.s8)
                    Label("\(envelope.mailbox.name) \u{00B7} \(envelope.account.name)", systemImage: "tray")
                        .font(.system(size: DT.f11)).foregroundStyle(.secondary).lineLimit(1)
                    Text(MailDates.full.string(from: envelope.date))
                        .font(.system(size: DT.f11)).foregroundStyle(.secondary)
                    Image(systemName: "chevron.up")
                        .font(.system(size: DT.f10, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
                .onTapGesture { model.toggle(envelope.id) }
                .help("Fold this message")

                Text(envelope.subject.isEmpty ? "(no subject)" : envelope.subject)
                    .font(.system(size: DT.f15, weight: .semibold))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(alignment: .firstTextBaseline, spacing: DT.s8) {
                    recipients
                    Spacer(minLength: 0)
                    Button(model.showDetails ? "Hide" : "Details") { model.showDetails.toggle() }
                        .buttonStyle(.plain)
                        .font(.system(size: DT.f11, weight: .medium))
                        .foregroundStyle(DT.systemAccent)
                }
                if model.showDetails { details }
            }
        }
        .padding(.horizontal, DT.s20)
        .padding(.vertical, DT.s12)
    }

    /// `To: Danny, Cc: Anthony, Trev` on one line.
    private var recipients: some View {
        var parts: [String] = []
        if !envelope.to.isEmpty { parts.append("To: " + envelope.to.map { model.name(of: $0, in: envelope) }.joined(separator: ", ")) }
        if !envelope.cc.isEmpty { parts.append("Cc: " + envelope.cc.map { model.name(of: $0, in: envelope) }.joined(separator: ", ")) }
        return Text(parts.joined(separator: "   "))
            .font(.system(size: DT.f11)).foregroundStyle(.secondary).lineLimit(1)
    }

    /// Every address, and the full date.
    private var details: some View {
        VStack(alignment: .leading, spacing: 4) {
            row("From", envelope.from.full)
            if !envelope.to.isEmpty { row("To", envelope.to.map(\.full).joined(separator: ", ")) }
            if !envelope.cc.isEmpty { row("Cc", envelope.cc.map(\.full).joined(separator: ", ")) }
            row("Date", MailDates.full.string(from: envelope.date))
        }
        .padding(DT.s8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(DT.chipFill))
        .textSelection(.enabled)
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: DT.s8) {
            Text(label).font(.system(size: DT.f11)).foregroundStyle(.tertiary).frame(width: 36, alignment: .trailing)
            Text(value).font(.system(size: DT.f11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Attachments

private struct MailAttachmentCards: View {
    let model: MailModel
    let attachments: [MailAttachment]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: DT.s8) {
                ForEach(attachments) { attachment in
                    MailAttachmentCard(model: model, attachment: attachment)
                }
            }
            .padding(.horizontal, DT.s20)
            .padding(.bottom, DT.s12)
        }
    }
}

private struct MailAttachmentCard: View {
    let model: MailModel
    let attachment: MailAttachment

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol.name)
                .font(.system(size: 22))
                .foregroundStyle(symbol.color)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(attachment.filename.isEmpty ? "Attachment" : attachment.filename)
                    .font(.system(size: DT.f12, weight: .medium))
                    .lineLimit(1)
                Text(detail).font(.system(size: DT.f11)).foregroundStyle(.secondary).lineLimit(1)
            }
            MailIconButton(symbol: "eye", help: "Quick Look") { Task { await model.quickLook(attachment) } }
            MailIconButton(symbol: "arrow.down.circle", help: "Save to Downloads") { Task { await model.saveAttachment(attachment) } }
        }
        .padding(.leading, 12)
        .padding(.trailing, 6)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(DT.chipFill))
    }

    private var detail: String {
        let size = attachment.size > 0 ? ByteCountFormatter.string(fromByteCount: attachment.size, countStyle: .file) : nil
        return [size, kind].compactMap { $0 }.joined(separator: " \u{00B7} ")
    }

    private var ext: String { (attachment.filename as NSString).pathExtension.lowercased() }

    private var kind: String? {
        switch ext {
        case "pdf": return "PDF"
        case "png", "jpg", "jpeg", "gif", "heic", "webp": return "Image"
        case "xls", "xlsx", "csv", "numbers": return "Spreadsheet"
        case "doc", "docx", "pages", "rtf", "txt": return "Document"
        case "ppt", "pptx", "key": return "Presentation"
        case "zip", "gz", "tar", "7z": return "Archive"
        case "ics": return "Calendar event"
        default: return ext.isEmpty ? nil : ext.uppercased()
        }
    }

    private var symbol: (name: String, color: Color) {
        switch ext {
        case "pdf": return ("doc.richtext.fill", .red)
        case "png", "jpg", "jpeg", "gif", "heic", "webp": return ("photo.fill", .purple)
        case "xls", "xlsx", "csv", "numbers": return ("tablecells.fill", .green)
        case "doc", "docx", "pages", "rtf", "txt": return ("doc.text.fill", .blue)
        case "ppt", "pptx", "key": return ("rectangle.on.rectangle.angled.fill", .orange)
        case "zip", "gz", "tar", "7z": return ("doc.zipper", .gray)
        case "ics": return ("calendar", .red)
        default: return ("doc.fill", .secondary)
        }
    }
}

// MARK: - The message

private struct MailBodyView: View {
    let model: MailModel
    let services: SessionServices

    var body: some View {
        switch model.reader {
        case .none:
            Color.clear
        case .loading:
            ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
        case .ready(let id, let url, _):
            MailWebBody(model: model, services: services, id: id, url: url, attempt: model.readerAttempt)
        case .readyText(_, let text, let key):
            // The Mac shows text only when this message's HTML couldn't be prepared or shown: say so, with Retry.
            // Keyed by the message: opening another one makes a new reader, so nothing of the last one can show under it.
            VStack(spacing: 0) {
                if model.readerIsTextFallback { MailTextNotice(retry: { model.retryReader() }) }
                MailTextBody(text: text)
            }
            .id(key)
        #if os(iOS)
        case .readyHTML(_, let html, let key):
            MailHTMLBody(html: html).id(key)
        #endif
        case .unavailable:
            MailPlaceholder(
                symbol: "arrow.down.circle", title: "This message isn\u{2019}t downloaded",
                text: "Apple Mail hasn\u{2019}t fetched its body yet. Open it in Mail to download it.")
        case .needsAccess:
            MailPlaceholder(
                symbol: "lock.shield", title: "Mail can\u{2019}t read this message",
                text: "Full Disk Access isn\u{2019}t granted to Work 42.")
        case .failed(_, let message):
            VStack(spacing: DT.s8) {
                MailPlaceholder(symbol: "exclamationmark.triangle", title: "Couldn\u{2019}t open the message", text: message)
                Button("Try again") { model.retryReader() }.glassPlainCapsule()
            }
        }
    }
}

/// The one web view a Mail tile reads messages in. Its cache key is the same for every message (the host scopes it to the
/// widget instance), so opening another message navigates this web view instead of making a new one with its own
/// web-content process; `MailWidget.deactivate` tears it down.
enum MailReaderSurface {
    static let cacheKey = "mail42-reader"

}

/// "Showing text": above a message whose HTML couldn't be prepared or shown, with Retry (HTML is the reader; this is its fallback).
private struct MailTextNotice: View {
    let retry: () -> Void

    var body: some View {
        HStack(spacing: DT.s8) {
            Text("Showing text").font(.system(size: DT.f10)).foregroundStyle(.secondary)
            Button("Retry", action: retry).buttonStyle(.plain).font(.system(size: DT.f10, weight: .medium))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
        .background(DT.chipFill)
    }
}

/// A message as text, already read and cut by the model (`MailModel.prepareText`): its text part, or its HTML as text with the
/// links' addresses kept (`Join meeting (https://…)`), selectable so they can be copied. No web view, no fetch.
private struct MailTextBody: View {
    let text: String

    var body: some View {
        ScrollView {
            Text(verbatim: text)
                .font(.system(size: DT.f12))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(DT.s20)
        }
    }
}

private struct MailWebBody: View {
    let model: MailModel
    let services: SessionServices
    let id: Int64
    let url: URL
    /// Which showing of the message this is (`MailModel.readerAttempt`); a failure is reported against it.
    let attempt: Int
    /// The reader's tabs as they are now, from `services.browser.tabs`; nil until the surface exists.
    @State private var browser: BrowserTabsState?
    @State private var navigation = MailReaderNavigation()
    /// The attempt whose page was seen at the tab's live address.
    @State private var seen: MailReaderNavigation.Page?

    private var page: MailReaderNavigation.Page { .init(id: id, url: url, attempt: attempt) }

    var body: some View {
        BrowserSurface(
            // `url` loads the first message; a later one is shown by `observe` below.
            spec: BrowserSurfaceSpec(url: url, dataStoreKey: "mail42-reader", title: "Mail42", icon: "envelope"),
            cacheKey: MailReaderSurface.cacheKey,
            services: services,
            selectionResolver: { [weak model] _ in
                guard let envelope = model?.expandedEnvelope else { return nil }
                let subject = envelope.subject.isEmpty ? "(no subject)" : envelope.subject
                let link = envelope.link ?? "mail42://message/\(envelope.id)"
                return ResolvedAnnotation(sourceLabel: "Mail42 \u{00B7} \(subject) \u{00B7} \(envelope.from.display) (\(link))")
            }
        )
        .browserChromeHostOwned(true)
        // The loop only keeps the latest state: this view's `id`, `url` and `attempt` change while the loop runs, and a closure
        // started earlier would act on the ones it began with. What to do about a state is decided in `observe`, on the current view.
        .task {
            for await state in services.browser.tabs { browser = state }
        }
        .onChange(of: browser) { observe() }
        .onChange(of: page) { observe() }
        .onAppear { observe() }
        // A page whose address never shows (it didn't load, or the host never took it) is read as text, once the wait is over.
        .task(id: page) { await watchLoad(of: page) }
    }

    /// Points the live web view at this message, once per attempt (`MailReaderNavigation`): a link the person follows in the
    /// message moves the tab's address and must not send it back. A web view that doesn't exist yet is built on `url`.
    private func observe() {
        guard let browser else { return }
        if MailReaderNavigation.isShowing(url, address: browser.address) { seen = page }
        guard let tab = browser.activeTabId ?? browser.tabs.first?.id else { return }
        let tabURL = browser.tabs.first(where: { $0.id == tab })?.url
        guard navigation.step(for: page, tabURL: tabURL, address: browser.address) == .navigate else { return }
        let attempt = page
        Task {
            // The host refusing to point the web view at the page is a rendering failure: this message falls back to text.
            do { try await services.browser.updateTab(tab, title: nil, url: attempt.url, icon: nil) }
            catch { model.readerRenderingFailed(id: attempt.id, attempt: attempt.attempt) }
        }
    }

    /// The extension can't see the web view's load status (`services.browser` reports tabs and their live address, nothing
    /// about loading or failing); what it can see is whether the address ever became this page's.
    private func watchLoad(of watched: MailReaderNavigation.Page) async {
        try? await Task.sleep(for: MailReaderNavigation.loadDeadline)
        guard !Task.isCancelled, seen != watched else { return }
        if MailReaderNavigation.isShowing(watched.url, address: browser?.address ?? "") { return }
        model.readerRenderingFailed(id: watched.id, attempt: watched.attempt)
    }
}

#if os(iOS)
/// The message on an iPad: the Mac's sanitised HTML (no scripts, `cid:` images inlined), shown from memory. A link
/// opens in Safari, never inside the message.
private struct MailHTMLBody: UIViewRepresentable {
    let html: String

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.isOpaque = false
        view.backgroundColor = .clear
        view.scrollView.backgroundColor = .clear
        view.navigationDelegate = context.coordinator
        view.loadHTMLString(html, baseURL: nil)
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
        func webView(
            _ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
            decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
        ) {
            guard action.navigationType == .linkActivated, let url = action.request.url else {
                decisionHandler(.allow)
                return
            }
            UIApplication.shared.open(url)
            decisionHandler(.cancel)
        }
    }
}
#endif

// MARK: - Small shared pieces

struct MailPlaceholder: View {
    let symbol: String
    let title: String
    let text: String

    var body: some View {
        VStack(spacing: DT.s8) {
            Image(systemName: symbol)
                .font(.system(size: 22))
                .foregroundStyle(.secondary)
                .frame(width: 44, height: 44)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(DT.chipFill))
            Text(title).font(.system(size: DT.f12, weight: .semibold))
            Text(text)
                .font(.system(size: DT.f11))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 320)
        }
        .padding(DT.s20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
