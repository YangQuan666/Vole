import Foundation
import Testing
@testable import Vole

struct NodeTopicPaginationTests {
    @Test func appendingOverlappingPagesKeepsOneTopicPerID() async throws {
        let firstPage = try await TopicFeedItem.prepare(
            [topic(3), topic(2, content: "已有摘要"), topic(2)], relativeTo: nil
        )
        let nextPage = [topic(2, content: "https://example.com/image.jpg"), topic(1), topic(1)]
        let newRows = try await TopicFeedItem.prepare(
            nextPage, relativeTo: nil, excluding: Set(firstPage.map(\.id))
        )
        let result = firstPage + newRows

        #expect(result.map(\.id) == [3, 2, 1])
        #expect(result[1].preview?.summary == AttributedString("已有摘要"))
    }

    @Test func firstPagePreparesPreviewOnlyForUniqueTopics() async throws {
        let rows = try await TopicFeedItem.prepare(
            [topic(1, content: "![图片](/images/one.png)"), topic(1, content: "重复")],
            relativeTo: URL(string: "https://example.com")
        )
        #expect(rows.map(\.id) == [1])
        #expect(rows.first?.preview?.media?.url.absoluteString == "https://example.com/images/one.png")
    }
}

private func topic(_ id: Int, content: String? = nil) -> Topic {
    Topic(
        id: id,
        node: nil,
        member: nil,
        title: "Topic \(id)",
        url: nil,
        created: nil,
        deleted: nil,
        content: content,
        contentRendered: nil,
        syntax: nil,
        lastModified: nil,
        replies: nil,
        stars: nil,
        thanks: nil,
        lastReplyBy: nil,
        lastTouched: nil,
        supplements: nil
    )
}
