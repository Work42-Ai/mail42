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
            #if os(macOS)
            if MailReaderSurface.rendersWebView {
                MailWebBody(model: model, services: services, id: id, url: url)
            } else {
                MailTextBody(url: url)
            }
            #else
            MailWebBody(model: model, services: services, id: id, url: url)
            #endif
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

    /// Whether the Mac shows a message in a web view (`BrowserSurface`, a WKWebView) or as plain text. The extension is a
    /// sandboxed ExtensionKit process: opening the first message there crashed it (a missing Work42UI resource bundle, then
    /// an XPC fault from the system's BoardServices while the web view started). Plain text needs no WebKit, so it is the
    /// default until a web view is known to run in the extension; set this to true to bring the web reader back.
    static let rendersWebView = false
}

/// A message as text: the written page fetched from the artifact server, reduced by `MailBodyHTMLText`. No web view.
private struct MailTextBody: View {
    let url: URL
    @State private var text: String?
    @State private var failed = false

    /// A newsletter can be megabytes of text; a Text view that long stalls.
    private static let maxCharacters = 200_000

    var body: some View {
        Group {
            if let text {
                ScrollView {
                    Text(text)
                        .font(.system(size: DT.f12))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(DT.s20)
                }
            } else if failed {
                MailPlaceholder(
                    symbol: "exclamationmark.triangle", title: "Couldn\u{2019}t show the message",
                    text: "Open it in Mail to read it.")
            } else {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: url) {
            text = nil
            failed = false
            do {
                let (data, _) = try await URLSession.shared.data(from: url)
                let html = String(decoding: data, as: UTF8.self)
                let plain = await Task.detached(priority: .userInitiated) { MailBodyHTMLText.plain(from: html) }.value
                text = MailBodyHTMLText.clipped(plain, to: Self.maxCharacters)
            } catch is CancellationError {
                return
            } catch {
                failed = true
            }
        }
    }
}

private struct MailWebBody: View {
    let model: MailModel
    let services: SessionServices
    let id: Int64
    let url: URL
    /// The reader's tabs as they are now, from `services.browser.tabs`; nil until the surface exists.
    @State private var browser: BrowserTabsState?

    var body: some View {
        BrowserSurface(
            // `url` loads the first message; a later one is shown by `showCurrent` below.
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
        .task {
            for await state in services.browser.tabs {
                browser = state
                showCurrent()
            }
        }
        .onAppear { showCurrent() }
        .onChange(of: url) { showCurrent() }
    }

    /// Points the live web view at this message. A web view that doesn't exist yet is built on `url`; one already on it is left alone.
    private func showCurrent() {
        guard let browser, let tab = browser.activeTabId ?? browser.tabs.first?.id,
              browser.tabs.first(where: { $0.id == tab })?.url != url
        else { return }
        Task { try? await services.browser.updateTab(tab, title: nil, url: url, icon: nil) }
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
