import DroppyKit
//
//  ThunderstormAIMessageViews.swift
//  Droppy
//
//  A chat's transcript, drawn the same in the launcher and in the chat
//  window: what was asked (with its attachments) in a bubble on the right,
//  each reply full width with its reasoning folded away above it, its tool
//  calls inline (a spinner while one runs), the pages it cited, and why it
//  stopped when it did not finish. A tool call waiting for the user's word
//  is a card with the four answers. The reply being written follows the
//  bottom unless the user scrolled up to read.
//

import AppKit
import SwiftUI

struct ThunderstormAITranscript: View {
    @ObservedObject var session: ThunderstormAIChatSession
    var fontSize: CGFloat = 13
    var horizontalPadding: CGFloat = 20
    var bottomPadding: CGFloat = 12
    /// The column the messages keep to, centred in a wider view (the chat
    /// window's, shared with its composer). Nil fills the width.
    var maxContentWidth: CGFloat?

    @State private var isNearBottom = true

    private static let bottomID = "ai.transcript.bottom"

    var body: some View {
        let live = session.live
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: fontSize * 1.2) {
                    // One list keyed by message id, the reply being written
                    // last. When it ends it joins the messages under the
                    // same id, so its row (and what it has unfolded) stays.
                    ForEach(ThunderstormAITranscriptRows(messages: session.conversation.messages, live: live), id: \.id) { message in
                        row(for: message, streaming: message.id == live?.id)
                    }
                    if let approval = session.pendingApproval {
                        ThunderstormAIApprovalCard(approval: approval, fontSize: fontSize) { decision in
                            session.answerApproval(decision)
                        }
                    }
                    Color.clear
                        .frame(height: 1)
                        .id(Self.bottomID)
                }
                .frame(maxWidth: maxContentWidth ?? .infinity, alignment: .leading)
                .padding(.horizontal, horizontalPadding)
                .padding(.top, 12)
                .padding(.bottom, bottomPadding)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.automatic)
            // Opens at the latest message, with no jump after it appears.
            .modifier(ThunderstormAITranscriptBottomAnchor())
            .modifier(ThunderstormAINearBottomTracker(isNearBottom: $isNearBottom))
            .onChange(of: session.conversation.messages.count) { _, _ in
                // Sending starts at the new question. Finishing a reply
                // must not pull someone away from an earlier message.
                guard isNearBottom || session.conversation.messages.last?.role == .user else { return }
                withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(Self.bottomID, anchor: .bottom) }
            }
            // UTF-8 length: constant time, where counting characters walked
            // the whole reply on every streamed update. Only while the user
            // is at the bottom: scrolling up to read stops the following.
            .onChange(of: live?.text.utf8.count ?? -1) { _, _ in
                guard isNearBottom else { return }
                proxy.scrollTo(Self.bottomID, anchor: .bottom)
            }
            .onChange(of: session.pendingApproval?.id) { _, id in
                guard id != nil else { return }
                withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(Self.bottomID, anchor: .bottom) }
            }
        }
    }

    @ViewBuilder
    private func row(for message: ThunderstormAIChatMessage, streaming: Bool) -> some View {
        // Equatable: a streamed update redraws the reply being written, not
        // every message above it.
        switch message.role {
        case .user:
            ThunderstormAIUserBubble(message: message, fontSize: fontSize)
                .equatable()
        case .assistant:
            ThunderstormAIReply(message: message, isStreaming: streaming, fontSize: fontSize)
                .equatable()
        }
    }
}

/// The messages and the reply being written as one collection, without
/// copying the messages on every streamed update.
private struct ThunderstormAITranscriptRows: RandomAccessCollection {
    let messages: [ThunderstormAIChatMessage]
    let live: ThunderstormAIChatMessage?

    var startIndex: Int { 0 }
    var endIndex: Int { messages.count + (live == nil ? 0 : 1) }

    subscript(position: Int) -> ThunderstormAIChatMessage {
        position < messages.count ? messages[position] : live!
    }
}

/// Starts at the bottom. On macOS 15 and later only the first position is
/// set, so growth never moves someone who scrolled up; earlier systems keep
/// the bottom as content grows, which is how they always followed.
private struct ThunderstormAITranscriptBottomAnchor: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content.defaultScrollAnchor(.bottom, for: .initialOffset)
        } else {
            content.defaultScrollAnchor(.bottom)
        }
    }
}

/// Follows the bottom only while the user is there (macOS 15 and later can
/// tell; earlier systems always follow).
private struct ThunderstormAINearBottomTracker: ViewModifier {
    @Binding var isNearBottom: Bool

    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content.onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.y + geometry.containerSize.height >= geometry.contentSize.height - 48
            } action: { _, near in
                if isNearBottom != near { isNearBottom = near }
            }
        } else {
            content
        }
    }
}

// MARK: - What was asked

struct ThunderstormAIUserBubble: View, Equatable {
    let message: ThunderstormAIChatMessage
    var fontSize: CGFloat = 13

    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            if !message.attachments.isEmpty {
                ThunderstormAIAttachmentStrip(attachments: message.attachments, fontSize: fontSize, onRemove: nil)
            }
            if !message.text.isEmpty {
                Text(verbatim: message.text)
                    .font(.system(size: fontSize))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(Color.accentColor.opacity(0.18))
                    )
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.leading, 60)
    }
}

// MARK: - A reply

struct ThunderstormAIReply: View, Equatable {
    let message: ThunderstormAIChatMessage
    let isStreaming: Bool
    var fontSize: CGFloat = 13

    @State private var showsReasoning = false
    @State private var copied = false

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.message == rhs.message && lhs.isStreaming == rhs.isStreaming && lhs.fontSize == rhs.fontSize
    }

    var body: some View {
        VStack(alignment: .leading, spacing: fontSize * 0.7) {
            if let reasoning = message.reasoning, !reasoning.isEmpty {
                reasoningBlock(reasoning)
            }
            if message.searchedWeb {
                Label(String(localized: "Searched the web"), systemImage: "globe")
                    .font(.system(size: fontSize - 2, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            ForEach(message.toolCalls) { call in
                ThunderstormAIToolCallRow(call: call, fontSize: fontSize)
            }
            if !message.text.isEmpty {
                ThunderstormAIMarkdownView(text: message.text, isStreaming: isStreaming, fontSize: fontSize)
            } else if isStreaming, message.toolCalls.isEmpty, (message.reasoning ?? "").isEmpty {
                ProgressView()
                    .controlSize(.small)
                    .padding(.vertical, 4)
            }
            if !message.sources.isEmpty {
                sources
            }
            if let error = message.error {
                Label {
                    Text(verbatim: error)
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                }
                .font(.system(size: fontSize - 1))
                .foregroundStyle(.red)
            }
            if !isStreaming {
                footer
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func reasoningBlock(_ reasoning: String) -> some View {
        let thinking = isStreaming && message.text.isEmpty && message.toolCalls.isEmpty
        return VStack(alignment: .leading, spacing: 6) {
            Button {
                showsReasoning.toggle()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: fontSize - 4, weight: .semibold))
                        .rotationEffect(.degrees(showsReasoning ? 90 : 0))
                    Text(verbatim: thinking ? String(localized: "Thinking…") : String(localized: "Reasoning"))
                        .font(.system(size: fontSize - 1, weight: .medium))
                    if thinking {
                        ProgressView().controlSize(.mini)
                    }
                }
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(showsReasoning ? String(localized: "Hide reasoning") : String(localized: "Show reasoning")))
            if showsReasoning {
                HStack(alignment: .top, spacing: 8) {
                    RoundedRectangle(cornerRadius: 1)
                        .fill(ThunderstormStyle.Ink.outline)
                        .frame(width: 2)
                    ThunderstormAIMarkdownView(text: reasoning, isStreaming: isStreaming, fontSize: fontSize - 1, secondary: true)
                }
            }
        }
    }

    private var sources: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: String(localized: "Sources"))
                .font(.system(size: fontSize - 2, weight: .semibold))
                .foregroundStyle(.secondary)
            ForEach(Array(message.sources.prefix(8).enumerated()), id: \.offset) { index, source in
                Button {
                    if let url = URL(string: source.url) { NSWorkspace.shared.open(url) }
                } label: {
                    HStack(spacing: 6) {
                        Text(verbatim: "\(index + 1)")
                            .font(.system(size: fontSize - 3, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 14)
                        Text(verbatim: source.title.isEmpty ? source.url : source.title)
                            .font(.system(size: fontSize - 2))
                            .foregroundStyle(Color.accentColor)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(source.url)
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if let name = message.modelName {
                Text(verbatim: name)
                    .font(.system(size: fontSize - 3))
                    .foregroundStyle(.tertiary)
            }
            if !message.text.isEmpty {
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(message.text, forType: .string)
                    copied = true
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 1_500_000_000)
                        copied = false
                    }
                } label: {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: fontSize - 3, weight: .medium))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .help(String(localized: "Copy reply"))
                .accessibilityLabel(Text(String(localized: "Copy reply")))
            }
        }
    }
}

// MARK: - Tool calls

struct ThunderstormAIToolCallRow: View {
    let call: ThunderstormAIToolCallRecord
    var fontSize: CGFloat = 13

    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                expanded.toggle()
            } label: {
                HStack(spacing: 8) {
                    statusIcon
                        .frame(width: 14)
                    Text(verbatim: call.toolName)
                        .font(.system(size: fontSize - 1, weight: .medium, design: .monospaced))
                    if !call.serverName.isEmpty {
                        Text(verbatim: call.serverName)
                            .font(.system(size: fontSize - 2))
                            .foregroundStyle(.secondary)
                    }
                    Text(verbatim: statusText)
                        .font(.system(size: fontSize - 2))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.system(size: fontSize - 4, weight: .semibold))
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if expanded {
                VStack(alignment: .leading, spacing: 6) {
                    detail(String(localized: "Arguments"), call.arguments)
                    if let result = call.result, !result.isEmpty {
                        detail(String(localized: "Result"), result)
                    }
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(ThunderstormStyle.Ink.controlFill))
    }

    @ViewBuilder
    private var statusIcon: some View {
        switch call.status {
        case .waiting:
            Image(systemName: "hand.raised").foregroundStyle(.orange)
        case .running:
            ProgressView().controlSize(.mini)
        case .done:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed:
            Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
        case .denied:
            Image(systemName: "nosign").foregroundStyle(.secondary)
        }
    }

    private var statusText: String {
        switch call.status {
        case .waiting: return String(localized: "Waiting for you")
        case .running: return String(localized: "Running…")
        case .done: return ""
        case .failed: return String(localized: "Failed")
        case .denied: return String(localized: "Not allowed")
        }
    }

    private func detail(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: title)
                .font(.system(size: fontSize - 3, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(verbatim: text.count > 2000 ? String(text.prefix(2000)) + "…" : text)
                .font(.system(size: fontSize - 2, design: .monospaced))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A tool call that needs the user's word: run it once, for the rest of
/// the chat, always, or not at all.
struct ThunderstormAIApprovalCard: View {
    let approval: ThunderstormAIToolApproval
    var fontSize: CGFloat = 13
    let onAnswer: (ThunderstormAIToolDecision) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "hand.raised.fill")
                    .foregroundStyle(.orange)
                Text(verbatim: String(localized: "Run “\(approval.toolName)” from \(approval.serverName)?"))
                    .font(.system(size: fontSize, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(verbatim: approval.arguments.count > 600 ? String(approval.arguments.prefix(600)) + "…" : approval.arguments)
                .font(.system(size: fontSize - 2, design: .monospaced))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    approvalButtons
                }
                VStack(alignment: .leading, spacing: 8) {
                    approvalButtons
                }
            }
            .controlSize(.small)
        }
        .padding(12)
        // A tinted wash, no outline (Droppy draws none).
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.orange.opacity(0.12))
        )
    }

    @ViewBuilder
    private var approvalButtons: some View {
        Button(String(localized: "Allow Once")) { onAnswer(.allowOnce) }
        Button(String(localized: "Allow in This Chat")) { onAnswer(.allowInChat) }
        Button(String(localized: "Always Allow")) { onAnswer(.alwaysAllow) }
        Button(String(localized: "Don't Allow"), role: .destructive) { onAnswer(.deny) }
    }
}

// MARK: - Attachments

struct ThunderstormAIAttachmentStrip: View {
    let attachments: [ThunderstormAIAttachment]
    var fontSize: CGFloat = 13
    /// Nil for attachments already sent.
    let onRemove: ((UUID) -> Void)?

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(attachments) { attachment in
                    ThunderstormAIAttachmentPill(attachment: attachment, fontSize: fontSize, onRemove: onRemove.map { remove in { remove(attachment.id) } })
                }
            }
        }
    }
}

struct ThunderstormAIAttachmentPill: View {
    let attachment: ThunderstormAIAttachment
    var fontSize: CGFloat = 13
    let onRemove: (() -> Void)?

    var body: some View {
        HStack(spacing: 6) {
            if attachment.kind == .image, let image = ThunderstormAIAttachmentPictures.image(for: attachment) {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: fontSize + 5, height: fontSize + 5)
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            } else {
                Image(systemName: attachment.symbolName)
                    .font(.system(size: fontSize - 2, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            Text(verbatim: attachment.name)
                .font(.system(size: fontSize - 2, weight: .medium))
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 160, alignment: .leading)
            if let onRemove {
                Button(action: onRemove) {
                    Image(systemName: "xmark")
                        .font(.system(size: fontSize - 5, weight: .bold))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(String(localized: "Remove \(attachment.name)")))
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Capsule().fill(ThunderstormStyle.Ink.controlFill))
        .help(attachment.name)
    }
}

/// Attached pictures, read from disk once rather than on every redraw of
/// the strip that shows them (a streamed reply redraws the transcript
/// many times a second).
@MainActor
enum ThunderstormAIAttachmentPictures {
    private static let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 64
        return cache
    }()

    static func image(for attachment: ThunderstormAIAttachment) -> NSImage? {
        let key = attachment.storedName as NSString
        if let cached = cache.object(forKey: key) { return cached }
        guard let image = NSImage(contentsOf: attachment.fileURL) else { return nil }
        cache.setObject(image, forKey: key)
        return image
    }
}
