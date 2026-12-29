//
//  TopicView.swift
//  Vole
//
//  Created by 杨权 on 8/17/25.
//

import AVKit
import Combine
import Kingfisher
import QuickLook
import SwiftUI

struct TopicRow: View {
    let item: TopicFeedItem
    let onNavigate: (Route) -> Void
    let onTap: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.openURL) private var openURL
    @State private var selectedVideo: TopicContentPreview.Media?
    @State private var previewImageFileURL: URL?
    @State private var imagePreviewTask: Task<Void, Never>?
    @State private var isPreparingImagePreview = false

    private var topic: Topic { item.topic }

    var body: some View {
        let preview = item.preview
        let hasRichPreview = preview?.media != nil || preview?.attachment != nil || preview?.webLink != nil

        HStack(alignment: .top, spacing: 12) {
            topicAvatar
                .contentShape(Rectangle())
                .onTapGesture(perform: onTap)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 7) {
                Button(action: onTap) {
                    topicHeading(
                        summary: preview?.summary,
                        summaryLineLimit: hasRichPreview ? 2 : 3
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if let preview, let media = preview.media {
                    mediaButton(media, preview: preview)
                        .id(media.url)
                } else if let attachment = preview?.attachment {
                    TopicAttachmentPreviewButton(attachment: attachment)
                        .id(attachment.url)
                        .frame(maxWidth: 560, alignment: .leading)
                } else if let link = preview?.webLink {
                    MarkdownLinkPreviewCard(
                        url: link.url,
                        title: link.title,
                        onNavigate: onNavigate,
                        compact: true
                    )
                    .id(link.url)
                    .frame(maxWidth: 560, alignment: .leading)
                }

                topicFooter
                    .padding(.top, 1)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: onTap)
            }
        }
        .padding(14)
        .background {
            cardShape
                .fill(Color(.secondarySystemGroupedBackground))
                .onTapGesture(perform: onTap)
                .accessibilityHidden(true)
        }
        .overlay {
            cardShape
                .stroke(Color.primary.opacity(0.06), lineWidth: 0.5)
                .allowsHitTesting(false)
        }
        .shadow(color: Color.black.opacity(0.04), radius: 8, y: 2)
        .sheet(item: $selectedVideo) { video in
            TopicVideoPlayerSheet(url: video.url)
        }
        .quickLookPreview($previewImageFileURL)
        .onDisappear {
            imagePreviewTask?.cancel()
            imagePreviewTask = nil
            isPreparingImagePreview = false
        }
    }

    private func topicHeading(
        summary: AttributedString?,
        summaryLineLimit: Int
    ) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            topicMetaLine
            topicTitle

            if let summary {
                Text(summary)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(summaryLineLimit)
            }
        }
    }

    private func mediaButton(
        _ media: TopicContentPreview.Media,
        preview: TopicContentPreview
    ) -> some View {
        Button {
            switch media.kind {
            case .image: prepareImagePreview(for: media.url)
            case .video: selectedVideo = media
            }
        } label: {
            TopicMediaPreview(
                media: media,
                additionalMediaCount: preview.additionalMediaCount
            )
        }
        .buttonStyle(.plain)
        .overlay {
            if isPreparingImagePreview {
                ProgressView()
                    .padding(10)
                    .background(.regularMaterial, in: Circle())
                    .transition(.opacity)
                    .allowsHitTesting(false)
            }
        }
        .accessibilityLabel(mediaAccessibilityLabel(media))
        .accessibilityValue(preview.additionalMediaCount > 0
            ? Text("还有 \(preview.additionalMediaCount) 个媒体")
            : Text(""))
    }

    /// 通过详情页同一套文件准备逻辑交给系统 QuickLook：
    /// 优先复用 Kingfisher 磁盘缓存里的原图，没有缓存时再下载。
    private func prepareImagePreview(for url: URL) {
        guard imagePreviewTask == nil else { return }
        imagePreviewTask = Task {
            // 文件很快准备好时不显示加载指示，避免闪烁。
            let indicator = Task {
                try await Task.sleep(for: .milliseconds(150))
                withAnimation(.easeIn(duration: 0.15)) { isPreparingImagePreview = true }
            }
            defer {
                indicator.cancel()
                isPreparingImagePreview = false
                imagePreviewTask = nil
            }

            do {
                let fileURL = try await MarkdownImagePreviewFiles.fileURL(
                    for: url,
                    allowsDownload: true
                )
                try Task.checkCancellation()
                previewImageFileURL = fileURL
            } catch is CancellationError {
                return
            } catch {
                openURL.openPreferringInApp(url)
            }
        }
    }

    private func mediaAccessibilityLabel(_ media: TopicContentPreview.Media) -> Text {
        switch media.kind {
        case .image:
            if let altText = media.altText {
                Text("查看主题图片，\(altText)")
            } else {
                Text("查看主题图片")
            }
        case .video:
            Text("播放视频")
        }
    }

    private var cardShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 8, style: .continuous)
    }

    @ViewBuilder
    private var topicAvatar: some View {
        if let avatarURL = topic.member?.getHighestQualityAvatar(),
            let url = URL(string: avatarURL)
        {
            KFImage(url)
                .loadDiskFileSynchronously(false)
                .backgroundDecode()
                .placeholder {
                    Circle()
                        .fill(Color.gray.opacity(0.18))
                }
                .resizable()
                .scaledToFill()
                .frame(width: 34, height: 34)
                .clipShape(Circle())
        } else if topic.member == nil {
            Circle()
                .fill(Color.accentColor.opacity(0.12))
                .frame(width: 34, height: 34)
                .overlay {
                    Image(systemName: "doc.text.fill")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                }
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

    /// 元信息行：左侧作者 · 时间，右侧节点。
    /// 固定布局，避免行高随文字长度变化导致滚动时跳动。
    /// 默认单行：空间不足时先截断节点名，再截断作者名，时间始终完整显示；
    /// 仅在辅助功能字号下改为竖排（只取决于字号设置，滚动中不会切换）。
    @ViewBuilder
    private var topicMetaLine: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 6) {
                authorAndTime

                if let nodeTitle {
                    nodeLabel(nodeTitle)
                }
            }
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                authorAndTime
                    .layoutPriority(1)

                Spacer(minLength: 8)

                if let nodeTitle {
                    nodeLabel(nodeTitle)
                }
            }
        }
    }

    private var metaSeparator: some View {
        Text("·")
            .font(.caption)
            .foregroundStyle(.tertiary)
    }

    @ViewBuilder
    private var authorAndTime: some View {
        if let username = topic.member?.username, !username.isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(username)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                if topic.created != nil {
                    metaSeparator
                    topicCreatedTime
                }
            }
        } else if topic.created != nil {
            HStack(spacing: 4) {
                Image(systemName: "clock")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                topicCreatedTime
            }
        }
    }

    @ViewBuilder
    private var topicCreatedTime: some View {
        if let created = topic.created {
            RelativeTimeText(timestamp: created)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize()
        }
    }

    @ViewBuilder
    private var topicTitle: some View {
        if let title = topic.title, !title.isEmpty {
            Text(title)
                .font(.headline.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var topicFooter: some View {
        HStack(alignment: .center, spacing: 12) {
            if let lastReplyBy = topic.lastReplyBy, !lastReplyBy.isEmpty {
                Label(lastReplyBy, systemImage: "arrowshape.turn.up.left")
                    .labelStyle(.titleAndIcon)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            HStack(spacing: 12) {
                if let stars = topic.stars, stars > 0 {
                    topicMetric(
                        stars,
                        systemImage: "star",
                        color: .secondary
                    )
                }
                if let thanks = topic.thanks, thanks > 0 {
                    topicMetric(
                        thanks,
                        systemImage: "heart",
                        color: .secondary
                    )
                }
                if let replies = topic.replies, replies > 0 {
                    topicMetric(
                        replies,
                        systemImage: "bubble.left"
                    )
                }
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    private var nodeTitle: String? {
        guard let node = topic.node else { return nil }
        if let title = node.title, !title.isEmpty {
            return title
        }
        return node.name
    }

    /// 节点作为主题元信息展示，不使用按钮或标签背景。
    private func nodeLabel(_ title: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "square.stack.3d.up")
                .font(.caption2)
                .foregroundStyle(.tertiary)

            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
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
}

private struct TopicAttachmentPreviewButton: View {
    let attachment: TopicContentPreview.Attachment

    @Environment(\.openURL) private var openURL
    @State private var isPreparing = false
    @State private var previewURL: URL?
    @State private var showsDownloadError = false

    var body: some View {
        Button {
            isPreparing = true
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "doc")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(attachment.filename)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Text(attachment.contentType.localizedDescription ?? "PDF")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Group {
                    if isPreparing {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Image(systemName: "chevron.forward")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }
                }
                .frame(width: 20)
            }
            .padding(10)
            .background(
                Color(.tertiarySystemFill),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(Color.primary.opacity(0.06), lineWidth: 0.5)
                    .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isPreparing)
        .accessibilityHint("打开文件预览")
        .task(id: isPreparing) {
            guard isPreparing else { return }
            defer { isPreparing = false }

            do {
                let fileURL = try await TopicAttachmentPreviewFiles.shared.fileURL(for: attachment)
                try Task.checkCancellation()
                previewURL = fileURL
            } catch {
                if !Task.isCancelled { showsDownloadError = true }
            }
        }
        .quickLookPreview($previewURL)
        .alert("无法预览文件", isPresented: $showsDownloadError) {
            Button("打开原链接") {
                openURL.openPreferringInApp(attachment.url)
            }
            Button("取消", role: .cancel) {}
        }
    }
}

private struct TopicMediaPreview: View {
    let media: TopicContentPreview.Media
    let additionalMediaCount: Int

    @State private var videoThumbnail: UIImage?

    var body: some View {
        Rectangle()
            .fill(Color(.tertiarySystemFill))
            .aspectRatio(16.0 / 9.0, contentMode: .fit)
            .overlay {
                GeometryReader { geometry in
                    if geometry.size.width > 0, geometry.size.height > 0 {
                        switch media.kind {
                        case .image:
                            image(size: geometry.size)
                        case .video:
                            videoThumbnailView(size: geometry.size)
                        }
                    }
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if additionalMediaCount > 0 {
                    Text("+\(additionalMediaCount)")
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(.black.opacity(0.68), in: Capsule())
                        .padding(8)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(Color.primary.opacity(0.06), lineWidth: 0.5)
                    .allowsHitTesting(false)
            }
            .frame(maxWidth: 560)
            .accessibilityHidden(true)
            .task(id: media.url) {
                await loadVideoThumbnailIfNeeded()
            }
    }

    private func image(size: CGSize) -> some View {
        KFImage(media.url)
            .setProcessor(TopicImageThumbnailProcessor(url: media.url))
            .serialize(by: DefaultCacheSerializer.default)
            .cacheOriginalImage()
            .waitForCache()
            .loadDiskFileSynchronously(false)
            .cancelOnDisappear(true)
            .placeholder {
                Image(systemName: "photo")
                    .foregroundStyle(.tertiary)
            }
            .onFailureView {
                Image(systemName: "photo.badge.exclamationmark")
                    .foregroundStyle(.secondary)
            }
            .resizable()
            .scaledToFit()
            .frame(width: size.width, height: size.height)
    }

    private func videoThumbnailView(size: CGSize) -> some View {
        ZStack {
            if let videoThumbnail {
                Image(uiImage: videoThumbnail)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size.width, height: size.height)
                    .clipped()
            }

            Image(systemName: "play.circle.fill")
                .font(.system(size: 42, weight: .medium))
                .symbolRenderingMode(.palette)
                .foregroundStyle(.white, .black.opacity(0.45))
        }
    }

    @MainActor
    private func loadVideoThumbnailIfNeeded() async {
        guard media.kind == .video, videoThumbnail == nil else { return }
        if let cached = TopicVideoThumbnailCache.cachedImage(for: media.url) {
            videoThumbnail = cached
            return
        }
        let image = await TopicVideoThumbnailCache.image(for: media.url)
        guard !Task.isCancelled else { return }
        videoThumbnail = image
    }
}

@MainActor
private enum TopicVideoThumbnailCache {
    private final class Box {
        let image: UIImage

        init(_ image: UIImage) {
            self.image = image
        }
    }

    private static let cache: NSCache<NSURL, Box> = {
        let cache = NSCache<NSURL, Box>()
        cache.countLimit = 40
        return cache
    }()
    private static var inFlight: [URL: Task<UIImage?, Never>] = [:]

    static func cachedImage(for url: URL) -> UIImage? {
        cache.object(forKey: url as NSURL)?.image
    }

    static func image(for url: URL) async -> UIImage? {
        if let cached = cachedImage(for: url) { return cached }
        if let request = inFlight[url] { return await request.value }

        let request = Task<UIImage?, Never> {
            let image = await generate(for: url)
            if let image {
                cache.setObject(Box(image), forKey: url as NSURL)
            }
            inFlight[url] = nil
            return image
        }
        inFlight[url] = request
        return await request.value
    }

    private static func generate(for url: URL) async -> UIImage? {
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 640, height: 640)

        let cgImage: CGImage? = await withCheckedContinuation { continuation in
            generator.generateCGImageAsynchronously(for: .zero) { image, _, _ in
                continuation.resume(returning: image)
            }
        }
        return cgImage.map { UIImage(cgImage: $0) }
    }
}

private struct TopicVideoPlayerSheet: View {
    let url: URL

    @State private var player: AVPlayer?
    @State private var playbackFailed = false

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()

                if playbackFailed {
                    ContentUnavailableView("无法播放视频", systemImage: "play.slash")
                        .preferredColorScheme(.dark)
                } else {
                    VideoPlayer(player: player)
                }
            }
            .navigationTitle("视频")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    ToolbarCloseButton()
                }
            }
        }
        .task {
            let item = AVPlayerItem(url: url)
            let player = AVPlayer(playerItem: item)
            self.player = player
            player.play()

            for await status in item.publisher(for: \.status, options: [.initial, .new]).values {
                if status == .failed {
                    playbackFailed = true
                    break
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVPlayerItem.failedToPlayToEndTimeNotification)) {
            notification in
            if let item = notification.object as? AVPlayerItem, item === player?.currentItem {
                playbackFailed = true
            }
        }
        .onDisappear {
            player?.pause()
            player?.replaceCurrentItem(with: nil)
            player = nil
        }
    }
}
