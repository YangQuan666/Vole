//
//  SearchRowView.swift
//  Vole
//
//  Created by 杨权 on 11/24/25.
//

import CryptoKit
import Kingfisher
import SwiftSoup
import SwiftUI

struct SearchRowView: View {
    private struct HighlightSegment {
        let text: String
        let isHighlighted: Bool
    }

    let result: SoV2exHit
    let onTap: () -> Void

    @StateObject private var nodeManager = NodeManager.shared
    @State private var resolvedAvatarURL: URL?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var topicAvatarURL: URL? {
        resolvedAvatarURL ?? result.source.memberAvatar.flatMap(makeAvatarURL(from:))
    }

    private var nodeTitle: String {
        nodeManager.getNode(result.source.node)?.title ?? "\(result.source.node)"
    }

    private var createdDate: Date? {
        DateConverter.date(isoDateString: result.source.created)
    }

    private var highlightSnippet: String? {
        result.highlight?.content?.first
            ?? result.highlight?.postscriptContent?.first
            ?? result.highlight?.replyContent?.first
    }

    var body: some View {
        Button(action: onTap) {
            HStack(alignment: .top, spacing: 12) {
                topicAvatar

                VStack(alignment: .leading, spacing: 7) {
                    topicMetaLine

                    highlightedText(
                        from: result.highlight?.title?.first,
                        fallback: result.source.title,
                        font: .headline.weight(.semibold),
                        defaultColor: .primary
                    )
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                    if let summary = highlightSnippet ?? nonemptyContent {
                        highlightedText(
                            from: highlightSnippet,
                            fallback: summary,
                            font: .subheadline,
                            defaultColor: .secondary
                        )
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    }

                    if result.source.replies > 0 {
                        topicFooter
                            .padding(.top, 1)
                    }
                }
            }
            .searchResultCardStyle()
        }
        .buttonStyle(.plain)
        .task(id: result.source.member) {
            await resolveMissingAvatar()
        }
    }

    private var nonemptyContent: String? {
        let content = result.source.content.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        return content.isEmpty ? nil : content
    }

    @ViewBuilder
    private var topicAvatar: some View {
        if let url = topicAvatarURL {
            KFImage(url)
                .placeholder {
                    Circle()
                        .fill(Color.gray.opacity(0.18))
                }
                .resizable()
                .scaledToFill()
                .frame(width: 34, height: 34)
                .clipShape(Circle())
        } else {
            Circle()
                .fill(Color.accentColor.opacity(0.14))
                .frame(width: 34, height: 34)
                .overlay {
                    Image(systemName: "person.fill")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                }
        }
    }

    @ViewBuilder
    private var topicMetaLine: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 6) {
                authorAndTime
                nodeLabel
            }
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                authorAndTime
                    .layoutPriority(1)

                Spacer(minLength: 8)
                nodeLabel
            }
        }
    }

    private var authorAndTime: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(result.source.member)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)

            if let createdDate {
                Text("·")
                    .font(.caption)
                    .foregroundStyle(.tertiary)

                RelativeTimeText(date: createdDate)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
        }
    }

    private var nodeLabel: some View {
        HStack(spacing: 4) {
            Image(systemName: "square.stack.3d.up")
                .font(.caption2)
                .foregroundStyle(.tertiary)

            Text(nodeTitle)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    private var topicFooter: some View {
        HStack {
            Spacer(minLength: 8)
            topicMetric(result.source.replies, systemImage: "bubble.left")
        }
    }

    private func makeAvatarURL(from path: String) -> URL? {
        if path.hasPrefix("//") {
            return URL(string: "https:\(path)")
        }

        if let url = URL(string: path), url.scheme != nil {
            return url
        }

        return SiteConfiguration.makeSiteURL(from: path)
    }

    @MainActor
    private func resolveMissingAvatar() async {
        guard topicAvatarURL == nil else { return }

        do {
            guard let member = try await V2exAPI.shared.memberShow(
                username: result.source.member
            ), !Task.isCancelled else { return }

            if let avatar = member.getHighestQualityAvatar(),
                let url = makeAvatarURL(from: avatar)
            {
                resolvedAvatarURL = url
                return
            }

            guard let memberID = member.id else { return }
            resolvedAvatarURL = avatarURL(for: memberID)
        } catch {
            // Keep the standard placeholder when the member lookup fails.
        }
    }

    private func avatarURL(for memberID: Int) -> URL? {
        let identifier = String(memberID)
        let digest = Insecure.MD5.hash(data: Data(identifier.utf8))
        let hash = digest.map { String(format: "%02x", Int($0)) }.joined()
        let firstHashSegment = hash.prefix(4)
        let secondHashSegment = hash.dropFirst(4).prefix(4)
        let path =
            "https://cdn.v2ex.com/avatar/\(firstHashSegment)/\(secondHashSegment)/\(identifier)_large.png"
        return URL(string: path)
    }

    private func topicMetric(
        _ value: Int,
        systemImage: String,
        color: Color = .secondary
    ) -> some View {
        HStack(spacing: 4) {
            Image(systemName: systemImage)
                .foregroundStyle(color)
            Text(value.formattedCount)
                .foregroundStyle(.secondary)
        }
        .font(.caption.weight(.medium))
    }

    private func highlightedText(
        from html: String?,
        fallback: String,
        font: Font,
        defaultColor: Color
    ) -> Text {
        let segments = highlightSegments(from: html)
        guard !segments.isEmpty else {
            return Text(fallback).font(font).foregroundColor(defaultColor)
        }

        let text = segments.reduce(Text("")) { partial, segment in
            partial + segmentText(segment, defaultColor: defaultColor)
        }
        return text.font(font)
    }

    private func segmentText(
        _ segment: HighlightSegment,
        defaultColor: Color
    ) -> Text {
        let text = Text(segment.text)
        if segment.isHighlighted {
            return text.foregroundColor(.accentColor)
        }
        return text.foregroundColor(defaultColor)
    }

    private func highlightSegments(from html: String?) -> [HighlightSegment] {
        guard let html, !html.isEmpty else { return [] }

        do {
            let document = try SwiftSoup.parseBodyFragment(html)
            guard let body = document.body() else { return [] }

            var segments: [HighlightSegment] = []
            for child in body.getChildNodes() {
                collectHighlightSegments(
                    from: child,
                    isHighlighted: false,
                    segments: &segments
                )
            }
            return segments
        } catch {
            let plainText = decodeHTMLText(html)
            guard !plainText.isEmpty else { return [] }
            return [HighlightSegment(text: plainText, isHighlighted: false)]
        }
    }

    private func collectHighlightSegments(
        from node: SwiftSoup.Node,
        isHighlighted: Bool,
        segments: inout [HighlightSegment]
    ) {
        if let textNode = node as? SwiftSoup.TextNode {
            appendSegment(
                textNode.getWholeText(),
                isHighlighted: isHighlighted,
                segments: &segments
            )
            return
        }

        guard let element = node as? SwiftSoup.Element else { return }

        let childIsHighlighted = isHighlighted || element.tagNameNormal() == "em"
        for child in element.getChildNodes() {
            collectHighlightSegments(
                from: child,
                isHighlighted: childIsHighlighted,
                segments: &segments
            )
        }
    }

    private func appendSegment(
        _ text: String,
        isHighlighted: Bool,
        segments: inout [HighlightSegment]
    ) {
        guard !text.isEmpty else { return }

        if let last = segments.last, last.isHighlighted == isHighlighted {
            segments[segments.count - 1] = HighlightSegment(
                text: last.text + text,
                isHighlighted: isHighlighted
            )
            return
        }

        segments.append(
            HighlightSegment(text: text, isHighlighted: isHighlighted)
        )
    }

    private func decodeHTMLText(_ html: String) -> String {
        guard !html.isEmpty else { return "" }

        do {
            return try SwiftSoup.parseBodyFragment(html).text()
        } catch {
            return html
        }
    }
}

struct SearchResultCardStyle: ViewModifier {
    private var cardShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 8, style: .continuous)
    }

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(
                cardShape.fill(Color(.secondarySystemGroupedBackground))
            )
            .overlay {
                cardShape
                    .stroke(Color.primary.opacity(0.06), lineWidth: 0.5)
            }
            .shadow(color: Color.black.opacity(0.04), radius: 8, y: 2)
            .contentShape(cardShape)
    }
}

extension View {
    func searchResultCardStyle() -> some View {
        modifier(SearchResultCardStyle())
    }
}

#Preview {
    let mockResult = SoV2exHit(
        source: SoV2exTopic(
            id: 100000,
            title: "请教一个关于 Swift 结构化并发的问题",
            content: "最近在尝试使用 Actor 隔离状态，但在跨 Actor 调用时遇到了死锁问题，有大佬能提供一些调试思路吗？",
            member: "Swift_Coder",
            created: "2025-11-24T09:00:00Z",
            replies: 12,
            node: 56
        ),
        highlight: SoV2exHighlight(
            title: ["请教一个关于 <em>Swift</em> 结构化并发的问题"],
            content: ["最近在尝试使用 Actor 隔离状态，但在跨 Actor 调用时遇到了死锁问题，有大佬能提供一些调试 <em>Swift</em> 思路吗？"],
            postscriptContent: nil,
            replyContent: nil
        ),
        id: "100000"
    )

    SearchRowView(result: mockResult) {}
}
