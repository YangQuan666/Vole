import Foundation
import Testing
@testable import Vole

struct TopicContentPreviewTests {
    @Test func plainTextCollapsesWhitespaceAndParagraphs() {
        let preview = TopicContentPreview.parse("第一段。  \n\n第二段。")

        #expect(plainText(preview) == "第一段。 第二段。")
        #expect(preview.media == nil)
    }

    @Test func summaryKeepsInlineStylesAndUsesLinkLabel() throws {
        let preview = TopicContentPreview.parse(
            "## 标题\n\n**粗体**、*斜体*、`code` 和 [链接](https://example.com/page)"
        )
        let summary = try #require(preview.summary)

        #expect(String(summary.characters) == "标题 粗体、斜体、code 和 链接")
        #expect(summary.runs.contains { $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true })
        #expect(summary.runs.contains { $0.inlinePresentationIntent?.contains(.emphasized) == true })
        #expect(summary.runs.contains { $0.inlinePresentationIntent?.contains(.code) == true })
        #expect(summary.runs.allSatisfy { $0.link == nil })
    }

    @Test func referenceImageResolvesAgainstSite() {
        let preview = TopicContentPreview.parse(
            """
            ![一张 **猫咪** 照片][photo]

            [photo]: /images/cat
            """,
            relativeTo: URL(string: "https://example.com")
        )

        #expect(preview.media?.kind == .image)
        #expect(preview.media?.url.absoluteString == "https://example.com/images/cat")
        #expect(preview.media?.altText == "一张 猫咪 照片")
        #expect(preview.additionalMediaCount == 0)
    }

    @Test func mediaFollowsDocumentOrderAndDeduplicatesURLs() {
        let preview = TopicContentPreview.parse(
            """
            [短片](https://example.com/intro.MOV?token=abc#t=2)

            ![封面](https://example.com/cover.jpg)

            https://example.com/cover.jpg

            <https://example.com/playlist.m3u8?quality=hd>
            """
        )

        #expect(preview.media?.kind == .video)
        #expect(preview.media?.url.absoluteString == "https://example.com/intro.MOV?token=abc#t=2")
        #expect(preview.additionalMediaCount == 2)
    }

    @Test func bareImageURLCanComeBeforeMarkdownMedia() {
        let preview = TopicContentPreview.parse(
            """
            看这个 https://example.com/picture.png

            [视频](https://example.com/clip.mp4)
            """
        )

        #expect(preview.media?.kind == .image)
        #expect(preview.media?.url.absoluteString == "https://example.com/picture.png")
        #expect(preview.additionalMediaCount == 1)
    }

    @Test func codeAndOrdinaryLinkLabelsDoNotProduceMedia() {
        let preview = TopicContentPreview.parse(
            """
            `https://example.com/inline.jpg`

            ```markdown
            ![fake](https://example.com/fenced.png)
            ```

            [**https://example.com/label.mp4**](https://example.com/page)
            [观看](https://www.youtube.com/watch?v=abc)
            """
        )

        #expect(preview.media == nil)
        #expect(plainText(preview)?.contains("https://example.com/inline.jpg") == true)
    }

    @Test func ignoresNonHTTPMediaAndKeepsImageInsideOrdinaryLink() {
        let preview = TopicContentPreview.parse(
            """
            ![本地文件](file:///sample.png)

            [![图片](//example.com/thumb.jpg)](https://example.com/page)
            """,
            relativeTo: URL(string: "https://example.com")
        )

        #expect(preview.media?.url.absoluteString == "https://example.com/thumb.jpg")
        #expect(preview.additionalMediaCount == 0)
    }

    @Test func linkedImageCountsOnlyTheEmbeddedImage() {
        let preview = TopicContentPreview.parse(
            "[![缩略图](https://example.com/thumb.jpg)](https://example.com/full.jpg)"
        )

        #expect(preview.media?.url.absoluteString == "https://example.com/thumb.jpg")
        #expect(preview.media?.altText == "缩略图")
        #expect(preview.additionalMediaCount == 0)
    }

    @Test func videoLinkWithPosterCountsOnlyTheVideo() {
        let preview = TopicContentPreview.parse(
            "[![封面](https://example.com/poster.jpg)](https://example.com/clip.mp4)"
        )

        #expect(preview.media?.kind == .video)
        #expect(preview.media?.url.absoluteString == "https://example.com/clip.mp4")
        #expect(preview.additionalMediaCount == 0)
    }

    @Test func emptyMarkupHasNoPreview() {
        let preview = TopicContentPreview.parse("  \n\n---\n")

        #expect(preview.summary == nil)
        #expect(preview.media == nil)
        #expect(preview.additionalMediaCount == 0)
        #expect(preview.attachment == nil)
        #expect(preview.webLink == nil)
    }

    @Test func webLinkUsesTheFirstMarkdownDestinationAndLabel() {
        let preview = TopicContentPreview.parse(
            """
            看这个 [**网站**][site]，另一个是 https://example.com/other

            [site]: https://example.com/article
            """
        )

        #expect(preview.webLink?.url.absoluteString == "https://example.com/article")
        #expect(preview.webLink?.title == "网站")
    }

    @Test func bareURLKeepsItsPlaceBeforeMarkdownLinks() {
        let preview = TopicContentPreview.parse(
            "https://example.com/first 然后是 [第二个](https://example.com/second)"
        )

        #expect(preview.webLink?.url.absoluteString == "https://example.com/first")
        #expect(preview.webLink?.title == nil)
    }

    @Test func mediaTakesPriorityOverEarlierWebLink() {
        let preview = TopicContentPreview.parse(
            "[网站](https://example.com/page) ![图片](https://example.com/photo.webp)"
        )

        #expect(preview.media?.kind == .image)
        #expect(preview.additionalMediaCount == 0)
        #expect(preview.webLink == nil)
    }

    @Test func webLinksSkipCodeAnchorsAndNonWebDestinations() {
        let preview = TopicContentPreview.parse(
            """
            `https://example.com/code` [邮箱](mailto:hello@example.com) [小节](#heading)

            <https://example.com/page>
            """,
            relativeTo: URL(string: "https://example.com")
        )

        #expect(preview.webLink?.url.absoluteString == "https://example.com/page")
        #expect(preview.webLink?.title == nil)
    }

    @Test func webLinkResolvesRelativeSiteLinks() {
        let preview = TopicContentPreview.parse(
            "[节点](/go/swift)",
            relativeTo: URL(string: "https://example.com")
        )

        #expect(preview.webLink?.url.absoluteString == "https://example.com/go/swift")
        #expect(preview.webLink?.title == "节点")
    }

    @Test func mediaIsStillDiscoveredAfterTheSummaryLimit() {
        let preview = TopicContentPreview.parse(
            String(repeating: "长", count: 1000) + "\n\n![照片](https://example.com/photo.webp)"
        )

        #expect(preview.summary?.characters.count == 512)
        #expect(preview.media?.kind == .image)
    }

    @Test func pdfReferenceLinkTakesPriorityOverAnEarlierWebPage() {
        let preview = TopicContentPreview.parse(
            """
            [网站](https://example.com/article) [手册][file]

            [file]: /docs/Guide.PDF?token=abc#page=2
            """,
            relativeTo: URL(string: "https://example.com")
        )

        #expect(preview.media == nil)
        #expect(preview.attachment?.contentType.identifier == "com.adobe.pdf")
        #expect(preview.attachment?.filename == "Guide.PDF")
        #expect(preview.attachment?.url.absoluteString == "https://example.com/docs/Guide.PDF?token=abc#page=2")
        #expect(preview.webLink == nil)
    }

    @Test func firstBarePDFIsSelectedAndCodeIsIgnored() {
        let preview = TopicContentPreview.parse(
            "`https://example.com/example.pdf` https://example.com/first.pdf [第二个](https://example.com/second.pdf)"
        )

        #expect(preview.attachment?.filename == "first.pdf")
        #expect(preview.additionalMediaCount == 0)
    }

    @Test func pdfDoesNotReplaceOrCountAsImageAndVideoMedia() {
        let preview = TopicContentPreview.parse(
            """
            [附件](https://example.com/manual.pdf) [视频](https://example.com/clip.mp4)
            ![图片](https://example.com/preview.png)
            """
        )

        #expect(preview.media?.kind == .video)
        #expect(preview.additionalMediaCount == 1)
        #expect(preview.attachment == nil)
        #expect(preview.webLink == nil)
    }

    @Test func otherFileFormatsContinueToUseWebPreview() {
        let preview = TopicContentPreview.parse("[文档](https://example.com/document.docx)")

        #expect(preview.media == nil)
        #expect(preview.attachment == nil)
        #expect(preview.webLink?.url.lastPathComponent == "document.docx")
    }

    private func plainText(_ preview: TopicContentPreview) -> String? {
        preview.summary.map { String($0.characters) }
    }
}
