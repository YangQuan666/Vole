import Foundation
import ImageIO
import Markdown
import UniformTypeIdentifiers

struct TopicFeedItem: Identifiable, Sendable {
    let topic: Topic
    let preview: TopicContentPreview?

    var id: Int { topic.id }

    static func prepare(
        _ topics: [Topic],
        relativeTo baseURL: URL?,
        excluding existingIDs: Set<Int> = []
    ) async throws -> [Self] {
        let task = Task.detached(priority: .userInitiated) {
            var seen = existingIDs
            var items: [Self] = []
            items.reserveCapacity(topics.count)
            for topic in topics {
                try Task.checkCancellation()
                guard seen.insert(topic.id).inserted else { continue }
                let preview = topic.content.flatMap {
                    $0.isEmpty ? nil : TopicContentPreview.parse($0, relativeTo: baseURL)
                }
                items.append(Self(topic: topic, preview: preview))
            }
            return items
        }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }
}

struct TopicContentPreview: Sendable {
    struct Media: Identifiable, Equatable, Sendable {
        enum Kind: Sendable {
            case image
            case video
        }

        let url: URL
        let kind: Kind
        let altText: String?

        var id: URL { url }
    }

    struct WebLink: Sendable {
        let url: URL
        let title: String?
    }

    struct Attachment: Equatable, Sendable {
        let url: URL
        let contentType: UTType

        var filename: String { url.lastPathComponent }
    }

    let summary: AttributedString?
    let media: Media?
    let additionalMediaCount: Int
    let attachment: Attachment?
    let webLink: WebLink?

    private static let supportedImageTypes = Set(CGImageSourceCopyTypeIdentifiers() as? [String] ?? [])

    static func parse(_ content: String, relativeTo baseURL: URL? = nil) -> Self {
        var builder = TopicPreviewBuilder(baseURL: baseURL)
        builder.visit(Document(parsing: content))
        return TopicContentPreview(
            summary: builder.summary.characters.isEmpty ? nil : builder.summary,
            media: builder.firstMedia,
            additionalMediaCount: max(0, builder.mediaURLs.count - 1),
            attachment: builder.firstMedia == nil ? builder.firstAttachment : nil,
            webLink: builder.firstMedia == nil && builder.firstAttachment == nil ? builder.firstWebLink : nil
        )
    }

    static func remoteURL(_ destination: String?, relativeTo baseURL: URL?) -> URL? {
        guard let destination, !destination.isEmpty,
            let url = URL(string: destination, relativeTo: baseURL)?.absoluteURL,
            let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
            let host = url.host, !host.isEmpty
        else { return nil }
        return url
    }

    static func isImageURL(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension.lowercased()) else { return false }
        return isSupportedImageType(type)
    }

    fileprivate static func isSupportedImageType(_ type: UTType) -> Bool {
        return type.conforms(to: .image) && supportedImageTypes.contains(type.identifier)
    }
}

private struct TopicPreviewBuilder {
    private enum LinkKind {
        case media(TopicContentPreview.Media.Kind)
        case attachment(UTType)
        case webPage
    }

    private static let linkDetector = try? NSDataDetector(
        types: NSTextCheckingResult.CheckingType.link.rawValue
    )
    private static let summaryLimit = 512

    let baseURL: URL?
    private(set) var summary = AttributedString()
    private(set) var firstMedia: TopicContentPreview.Media?
    private(set) var mediaURLs: Set<URL> = []
    private(set) var firstAttachment: TopicContentPreview.Attachment?
    private(set) var firstWebLink: TopicContentPreview.WebLink?
    private var summaryLength = 0
    private var needsSpace = false

    init(baseURL: URL?) {
        self.baseURL = baseURL
    }

    mutating func visit(
        _ markup: any Markup,
        style: InlinePresentationIntent = [],
        detectsMedia: Bool = true
    ) {
        switch markup {
        case let text as Markdown.Text:
            append(text.string, style: style)
            if detectsMedia,
                text.string.range(of: "http", options: .caseInsensitive) != nil
                    || text.string.range(of: "www.", options: .caseInsensitive) != nil,
                !isLinkLabel(text)
            {
                collectBareLinks(in: text.string)
            }
        case let code as InlineCode:
            append(code.code, style: style.union(.code))
        case let code as CodeBlock:
            needsSpace = true
            append(code.code, style: style.union(.code))
            needsSpace = true
        case is SoftBreak, is LineBreak, is ThematicBreak:
            needsSpace = true
        case is InlineHTML, is HTMLBlock:
            break
        case let image as Markdown.Image:
            if detectsMedia, let url = remoteURL(image.source) {
                let altText = image.children.compactMap { ($0 as? InlineMarkup)?.plainText }
                    .joined()
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                addMedia(url, kind: .image, altText: altText.isEmpty ? nil : altText)
            }
            visitChildren(of: image, style: style, detectsMedia: false)
        case let link as Markdown.Link:
            if detectsMedia, let destination = link.destination, !destination.hasPrefix("#"),
                let url = remoteURL(destination)
            {
                let linkKind = linkKind(for: url)
                if case let .media(kind) = linkKind, kind == .video || !containsRemoteImage(link) {
                    addMedia(url, kind: kind)
                    visitChildren(of: link, style: style, detectsMedia: false)
                    break
                }
                recordLink(url, kind: linkKind, title: link.isAutolink ? nil : link.plainText)
            }
            visitChildren(of: link, style: style, detectsMedia: detectsMedia)
        case is Strong:
            visitChildren(of: markup, style: style.union(.stronglyEmphasized), detectsMedia: detectsMedia)
        case is Emphasis:
            visitChildren(of: markup, style: style.union(.emphasized), detectsMedia: detectsMedia)
        case is Strikethrough:
            visitChildren(of: markup, style: style.union(.strikethrough), detectsMedia: detectsMedia)
        default:
            let separatesText = markup is BlockMarkup || markup is Table.Cell
            if separatesText { needsSpace = true }
            visitChildren(of: markup, style: style, detectsMedia: detectsMedia)
            if separatesText { needsSpace = true }
        }
    }

    private mutating func visitChildren(
        of markup: any Markup,
        style: InlinePresentationIntent,
        detectsMedia: Bool
    ) {
        for child in markup.children {
            visit(child, style: style, detectsMedia: detectsMedia)
        }
    }

    private mutating func append(_ text: String, style: InlinePresentationIntent) {
        guard summaryLength < Self.summaryLimit else { return }
        var run = ""
        for character in text {
            if character.isWhitespace {
                needsSpace = true
                continue
            }
            if needsSpace, summaryLength > 0, summaryLength + 1 < Self.summaryLimit {
                run.append(" ")
                summaryLength += 1
            }
            needsSpace = false
            run.append(character)
            summaryLength += 1
            if summaryLength == Self.summaryLimit { break }
        }
        guard !run.isEmpty else { return }
        var styledRun = AttributedString(run)
        if !style.isEmpty {
            styledRun.inlinePresentationIntent = style
        }
        summary += styledRun
    }

    private mutating func collectBareLinks(in text: String) {
        let matches = Self.linkDetector?.matches(in: text, range: NSRange(text.startIndex..., in: text))
        for match in matches ?? [] {
            guard let url = match.url, let remote = remoteURL(url.absoluteString) else { continue }
            let kind = linkKind(for: remote)
            if case let .media(mediaKind) = kind {
                addMedia(remote, kind: mediaKind)
                continue
            }
            recordLink(remote, kind: kind)
        }
    }

    private mutating func recordLink(_ url: URL, kind: LinkKind, title: String? = nil) {
        guard firstMedia == nil, url.user == nil, url.password == nil else { return }
        switch kind {
        case .media:
            break
        case .attachment(let contentType):
            if firstAttachment == nil {
                firstAttachment = TopicContentPreview.Attachment(url: url, contentType: contentType)
            }
        case .webPage:
            if firstWebLink == nil {
                let label = title?.trimmingCharacters(in: .whitespacesAndNewlines)
                firstWebLink = TopicContentPreview.WebLink(url: url, title: label?.isEmpty == false ? label : nil)
            }
        }
    }

    private func isLinkLabel(_ markup: any Markup) -> Bool {
        var parent = markup.parent
        while let ancestor = parent {
            if ancestor is Markdown.Link { return true }
            parent = ancestor.parent
        }
        return false
    }

    private func containsRemoteImage(_ markup: any Markup) -> Bool {
        if let image = markup as? Markdown.Image {
            return remoteURL(image.source) != nil
        }
        return markup.children.contains { containsRemoteImage($0) }
    }

    private func remoteURL(_ destination: String?) -> URL? {
        TopicContentPreview.remoteURL(destination, relativeTo: baseURL)
    }

    private func linkKind(for url: URL) -> LinkKind {
        let ext = url.pathExtension.lowercased()
        // HLS is registered as a playlist rather than a movie.
        if ext == "m3u8" { return .media(.video) }
        guard !ext.isEmpty, let type = UTType(filenameExtension: ext) else { return .webPage }
        if type == .mpeg4Movie || type == .quickTimeMovie { return .media(.video) }
        if TopicContentPreview.isSupportedImageType(type) {
            return .media(.image)
        }
        if type.conforms(to: .pdf) { return .attachment(.pdf) }
        return .webPage
    }

    private mutating func addMedia(
        _ url: URL,
        kind: TopicContentPreview.Media.Kind,
        altText: String? = nil
    ) {
        guard mediaURLs.insert(url).inserted else { return }
        if firstMedia == nil {
            firstMedia = TopicContentPreview.Media(url: url, kind: kind, altText: altText)
        }
    }
}
