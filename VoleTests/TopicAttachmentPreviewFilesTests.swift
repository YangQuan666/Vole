import CoreGraphics
import Foundation
import Testing
import UniformTypeIdentifiers
@testable import Vole

struct TopicAttachmentPreviewFilesTests {
    @Test func validPDFIsAcceptedWithGenericMIMEType() throws {
        try withTemporaryFile { file in
            var page = CGRect(x: 0, y: 0, width: 100, height: 100)
            let context = try #require(CGContext(file as CFURL, mediaBox: &page, nil))
            context.beginPDFPage(nil)
            context.endPDFPage()
            context.closePDF()

            let attachment = try sampleAttachment()
            let response = try httpResponse(for: attachment.url, status: 200, mime: "application/octet-stream")
            try TopicAttachmentPreviewFiles.validate(file, response: response, for: attachment)
        }
    }

    @Test func HTMLPageIsRejectedEvenWhenReportedAsPDF() throws {
        try withTemporaryFile { file in
            try Data("<html>Missing file</html>".utf8).write(to: file)

            let attachment = try sampleAttachment()
            let response = try httpResponse(for: attachment.url, status: 200, mime: "application/pdf")
            #expect(throws: URLError.self) {
                try TopicAttachmentPreviewFiles.validate(file, response: response, for: attachment)
            }
        }
    }

    @Test func unsuccessfulResponseIsRejected() throws {
        let attachment = try sampleAttachment()
        let response = try httpResponse(for: attachment.url, status: 404, mime: "application/pdf")

        do {
            try TopicAttachmentPreviewFiles.validate(URL(fileURLWithPath: "/unused"), response: response, for: attachment)
            Issue.record("Expected the HTTP error to prevent preview")
        } catch let error as URLError {
            #expect(error.code == .badServerResponse)
        }
    }

    @Test func localNameKeepsFilenameWithoutQuery() throws {
        let attachment = try sampleAttachment()
        #expect(TopicAttachmentPreviewFiles.localFilename(for: attachment) == "Guide.PDF")
    }

    private func sampleAttachment() throws -> TopicContentPreview.Attachment {
        let url = try #require(URL(string: "https://example.com/Guide.PDF?token=abc"))
        return TopicContentPreview.Attachment(url: url, contentType: .pdf)
    }

    private func httpResponse(for url: URL, status: Int, mime: String) throws -> HTTPURLResponse {
        try #require(HTTPURLResponse(
            url: url,
            statusCode: status,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": mime]
        ))
    }

    private func withTemporaryFile(_ operation: (URL) throws -> Void) throws {
        let file = URL.temporaryDirectory.appending(path: UUID().uuidString).appendingPathExtension("pdf")
        defer { try? FileManager.default.removeItem(at: file) }
        try operation(file)
    }
}
