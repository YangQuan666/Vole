import CoreGraphics
import CryptoKit
import Foundation

/// Downloads only the attachment the user opens and keeps its local copy for Quick Look.
actor TopicAttachmentPreviewFiles {
    static let shared = TopicAttachmentPreviewFiles()

    private let directory = URL.temporaryDirectory
        .appending(component: "VoleTopicAttachmentPreviews", directoryHint: .isDirectory)

    func fileURL(for attachment: TopicContentPreview.Attachment) async throws -> URL {
        let fileManager = FileManager.default
        let key = SHA256.hash(data: Data(attachment.url.absoluteString.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
        let folder = directory.appending(component: key, directoryHint: .isDirectory)
        let filename = Self.localFilename(for: attachment)
        let localURL = folder.appending(component: filename, directoryHint: .notDirectory)
        if fileManager.fileExists(atPath: localURL.path) { return localURL }

        let (download, response) = try await URLSession.shared.download(from: attachment.url)
        defer { try? fileManager.removeItem(at: download) }
        try Task.checkCancellation()
        // Another request may have cached the same attachment while this one was downloading.
        if fileManager.fileExists(atPath: localURL.path) { return localURL }

        try Self.validate(download, response: response, for: attachment)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        try fileManager.moveItem(at: download, to: localURL)
        return localURL
    }

    static func localFilename(for attachment: TopicContentPreview.Attachment) -> String {
        let filename = attachment.filename
        guard !filename.isEmpty, filename.utf8.count <= 240,
            !filename.contains("/"), !filename.contains("\\"),
            !filename.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
        else {
            return "Document.\(attachment.contentType.preferredFilenameExtension ?? "pdf")"
        }
        return filename
    }

    static func validate(
        _ file: URL,
        response: URLResponse,
        for attachment: TopicContentPreview.Attachment
    ) throws {
        guard let response = response as? HTTPURLResponse,
            (200..<300).contains(response.statusCode)
        else { throw URLError(.badServerResponse) }

        // Servers can omit or mislabel Content-Type. Validate the file itself before opening it.
        guard attachment.contentType == .pdf, CGPDFDocument(file as CFURL) != nil else {
            throw URLError(.cannotDecodeContentData)
        }
    }
}
