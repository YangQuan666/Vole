//
//  ImageCacheConfiguration.swift
//  Vole
//

import Foundation
import ImageIO
import Kingfisher

/// Kingfisher 图片缓存的全局配置，在 App 启动时调用一次。
enum ImageCacheConfiguration {
    /// 磁盘缓存上限：200 MB。
    ///
    /// Kingfisher 在进入后台和退出时检查上限，超出后按最近访问时间删除最旧的文件，
    /// 直到降到上限的一半。
    static let diskSizeLimit: UInt = 200 * 1024 * 1024

    static func configure() {
        let cache = ImageCache.default
        cache.diskStorage.config.sizeLimit = diskSizeLimit

        // 磁盘缓存保存服务器返回的原始文件，而不是重新编码后的数据，
        // 查看大图时可直接使用缓存文件。
        var serializer = DefaultCacheSerializer.default
        serializer.preferCacheOriginalData = true
        KingfisherManager.shared.defaultOptions.append(.cacheSerializer(serializer))

        // Kingfisher 只在进入后台和退出时清理，启动时再清理一次，
        // 避免上次异常退出后缓存超出上限。
        cache.cleanExpiredDiskCache()
        MarkdownImagePreviewFiles.removeStaleFiles()
    }
}

/// The feed stores a small processed image and Kingfisher keeps the source file under its
/// default cache key for the detail view and Quick Look.
struct TopicImageThumbnailProcessor: ImageProcessor {
    let url: URL
    private let processor = DownsamplingImageProcessor(size: CGSize(width: 1120, height: 1120))

    var identifier: String { "Vole.TopicThumbnail.\(processor.identifier)" }

    func process(item: ImageProcessItem, options: KingfisherParsedOptionsInfo) -> KFCrossPlatformImage? {
        switch item {
        case .image(let image):
            MarkdownImageMetadata.store(image.size, for: url)
        case .data(let data):
            if let source = CGImageSourceCreateWithData(data as CFData, nil),
               let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
               let width = properties[kCGImagePropertyPixelWidth] as? CGFloat,
               let height = properties[kCGImagePropertyPixelHeight] as? CGFloat {
                let orientation = properties[kCGImagePropertyOrientation] as? Int ?? 1
                let size = (5...8).contains(orientation)
                    ? CGSize(width: height, height: width)
                    : CGSize(width: width, height: height)
                MarkdownImageMetadata.store(size, for: url)
            }
        }
        return processor.process(item: item, options: options)
    }

    func cachedImage() -> KFCrossPlatformImage? {
        ImageCache.default.retrieveImageInMemoryCache(
            forKey: url.cacheKey, options: [.processor(self)]
        )
    }
}
