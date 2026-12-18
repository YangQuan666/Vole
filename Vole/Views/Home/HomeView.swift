//
//  Home.swift
//  Vole
//
//  Created by 杨权 on 5/25/25.
//

import SwiftUI

struct HomeView: View {

    @Binding var selection: HomeFeed
    @State private var topicsByFeed: [HomeFeed: [Topic]] = [:]
    @State private var feedErrors: [HomeFeed: String] = [:]
    @State private var showProfile = false
    @State private var loadingFeeds: Set<HomeFeed> = []
    @StateObject private var latestTopics = LatestTopicsStore()

    @ObservedObject private var userManager = UserManager.shared
    @StateObject private var collectionManager = NodeCollectionManager.shared
    @EnvironmentObject var navManager: NavigationManager

    init(selection: Binding<HomeFeed> = .constant(.latest)) {
        _selection = selection
    }

    var body: some View {
        let feed = displayedFeed

        NavigationStack(path: $navManager.homePath) {
            HomeFeedPage(
                collections: collectionManager.collections,
                topics: feed == .latest ? latestTopics.topics : topicsByFeed[feed],
                isLoading: feed == .latest
                    ? latestTopics.isLoading
                    : loadingFeeds.contains(feed),
                hasMore: feed == .latest && latestTopics.hasMore,
                loadMoreID: latestTopics.contentVersion,
                errorMessage: feed == .latest
                    ? latestTopics.errorMessage
                    : feedErrors[feed],
                onLoad: {
                    await loadTopics(for: feed)
                },
                onLoadMore: {
                    await latestTopics.loadMore()
                },
                onRetry: {
                    if feed == .latest {
                        await latestTopics.retry()
                    } else {
                        await loadTopics(for: feed)
                    }
                },
                onSelectTopic: { topic in
                    openTopic(topic)
                }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle("主页")
            .modifier(HomeTitleDisplayModeModifier())
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .topicId(let topicId):
                    DetailView(topicId: topicId, path: $navManager.homePath)
                case .topic(let topic):
                    DetailView(
                        topicId: nil,
                        topic: topic,
                        path: $navManager.homePath
                    )
                case .node(let node):
                    NodeDetailView(node: node, path: $navManager.homePath)
                case .nodeName(let nodeName):
                    NodeDetailView(
                        nodeName: nodeName,
                        path: $navManager.homePath
                    )
                case .nodeCollect(let collection):
                    NodeCollectionView(
                        path: $navManager.homePath,
                        collection: collection
                    )
                default:
                    EmptyView()
                }
            }
            .toolbar {
                if #unavailable(iOS 26) {
                    ToolbarItem(placement: .topBarLeading) {
                        HomeFeedPicker(
                            selection: $selection,
                            feeds: visibleHomeFeeds
                        )
                    }
                    ToolbarItem(placement: .navigationBarTrailing) {
                        AvatarView {
                            showProfile = true
                        }
                    }
                } else {
                    ToolbarItem(placement: .topBarTrailing) {
                        AvatarView {
                            showProfile = true
                        }
                    }
                }
            }
            .sheet(isPresented: $showProfile) {
                ProfileView()
            }
            .onAppear {
                ensureVisibleSelection()
            }
            .task(id: HomeFeedLoadContext(feed: feed, token: latestToken)) {
                latestTopics.updateToken(latestToken)
                await loadTopicsIfNeeded(for: feed)
            }
            .onChange(of: collectionManager.customCollections) { _, value in
                topicsByFeed = topicsByFeed.filter { key, _ in
                    if case .collection = key { return false }
                    return true
                }
                feedErrors = feedErrors.filter { key, _ in
                    if case .collection = key { return false }
                    return true
                }

                guard case .collection(let id) = selection else { return }
                if !value.contains(where: { $0.id == id }) {
                    ensureVisibleSelection()
                } else {
                    let feed = displayedFeed
                    Task {
                        await loadTopics(for: feed)
                    }
                }
            }
            .onChange(of: collectionManager.homeFeedOrderIDs) { _, _ in
                ensureVisibleSelection()
            }
        }
    }

    private var visibleHomeFeeds: [HomeFeed] {
        HomeFeed.visibleFeeds(using: collectionManager)
    }

    private var displayedFeed: HomeFeed {
        resolvedFeed(for: selection)
    }

    private var latestToken: String? {
        guard let token = userManager.token?.token, !token.isEmpty else {
            return nil
        }
        return token
    }

    private func resolvedFeed(for feed: HomeFeed) -> HomeFeed {
        visibleHomeFeeds.contains(feed) ? feed : visibleHomeFeeds.first ?? .latest
    }

    private func ensureVisibleSelection() {
        let resolvedFeed = resolvedFeed(for: selection)
        guard selection != resolvedFeed else { return }
        selection = resolvedFeed
    }

    @MainActor
    private func loadTopicsIfNeeded(for feed: HomeFeed) async {
        if feed == .latest {
            await latestTopics.loadIfNeeded()
            return
        }
        guard topicsByFeed[feed] == nil || topicsByFeed[feed]?.isEmpty == true
        else { return }
        await loadTopics(for: feed)
    }

    @MainActor
    private func loadTopics(for feed: HomeFeed) async {
        if feed == .latest {
            await latestTopics.refresh()
            return
        }
        guard !loadingFeeds.contains(feed) else { return }
        guard let action = action(for: feed) else {
            ensureVisibleSelection()
            return
        }
        loadingFeeds.insert(feed)
        defer { loadingFeeds.remove(feed) }
        feedErrors[feed] = nil
        do {
            let result = try await action()
            topicsByFeed[feed] = result ?? []
        } catch {
            if error is CancellationError { return }
            if topicsByFeed[feed] == nil {
                topicsByFeed[feed] = []
            }
            feedErrors[feed] = error.localizedDescription
        }
    }

    private func openTopic(_ topic: Topic) {
        if userManager.token != nil {
            navManager.homePath.append(Route.topicId(topic.id))
        } else {
            navManager.homePath.append(Route.topic(topic))
        }
    }

    private func action(for feed: HomeFeed) -> (() async throws -> [Topic]?)? {
        switch feed {
        case .hot:
            return { try await V2exAPI.shared.hotTopics() }
        case .latest:
            return nil // Latest topics use the paginated loader.
        case .collection(let id):
            guard let collection = collectionManager.customCollection(id: id)
            else { return nil }
            return { try await loadCollectionTopics(collection) }
        }
    }

    private func loadCollectionTopics(_ collection: NodeCollection) async throws
        -> [Topic]
    {
        try await withThrowingTaskGroup(of: [Topic].self) { group in
            for name in collection.nodeNames {
                group.addTask {
                    let topics = try await V2exAPI.shared.topics(
                        nodeName: name
                    ) ?? []
                    return topics.map { topic in
                        var topic = topic
                        if topic.node == nil {
                            topic.node = Node.createVirtual(name: name)
                        }
                        return topic
                    }
                }
            }

            var all: [Topic] = []
            for try await list in group {
                all.append(contentsOf: list)
            }
            return all.sorted { ($0.created ?? 0) > ($1.created ?? 0) }
        }
    }
}

private struct HomeFeedLoadContext: Equatable {
    let feed: HomeFeed
    let token: String?
}

struct HomeTitleDisplayModeModifier: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content
                .toolbarTitleDisplayMode(.inlineLarge)
        } else {
            content
        }
    }
}

extension View {
    @ViewBuilder
    func homeLikeListTopInset() -> some View {
        if #available(iOS 26, *) {
            self.contentMargins(.top, 0, for: .scrollContent)
        } else {
            self
        }
    }
}

struct HomeFeedPicker: View {
    @Binding var selection: HomeFeed
    let feeds: [HomeFeed]

    var body: some View {
        Picker("category", selection: $selection) {
            ForEach(feeds) { feed in
                Text(feed.title).tag(feed)
            }
        }
        .pickerStyle(.segmented)
    }
}

private struct HomeNodeCollectionBar: View {
    let collections: [NodeCollection]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 12) {
                ForEach(collections) { collection in
                    NavigationLink(value: Route.nodeCollect(collection)) {
                        HStack(spacing: 8) {
                            Image(systemName: collection.systemIcon)
                                .foregroundStyle(collection.color)
                            Text(collection.name)
                                .foregroundStyle(.primary)
                        }
                        .padding(.vertical, 8)
                        .padding(.horizontal, 12)
                        .background {
                            Capsule()
                                .fill(Color(.secondarySystemGroupedBackground))
                        }
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .scrollTargetLayout()
        }
        .padding(.vertical, 8)
    }
}

private struct HomeFeedPage: View {
    let collections: [NodeCollection]
    let topics: [Topic]?
    let isLoading: Bool
    let hasMore: Bool
    let loadMoreID: Int
    let errorMessage: String?
    let onLoad: () async -> Void
    let onLoadMore: () async -> Void
    let onRetry: () async -> Void
    let onSelectTopic: (Topic) -> Void

    @ObservedObject private var blockManager = BlockManager.shared

    var body: some View {
        List {
            collectionBarListRow

            if let topics, !topics.isEmpty {
                topicRows(topics)
            } else {
                emptyStateRow
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Color(.systemGroupedBackground))
        .homeLikeListTopInset()
        .refreshable {
            await onLoad()
        }
    }

    @ViewBuilder
    private func topicRows(_ topics: [Topic]) -> some View {
        ForEach(blockManager.visible(topics)) { topic in
            TopicRow(topic: topic) {
                onSelectTopic(topic)
            }
            .listRowInsets(
                EdgeInsets(
                    top: 6,
                    leading: 12,
                    bottom: 6,
                    trailing: 12
                )
            )
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
        }

        if let errorMessage {
            VStack(spacing: 8) {
                Text(errorMessage)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Button("重新加载") {
                    Task {
                        await onRetry()
                    }
                }
                .disabled(isLoading)
            }
            .frame(maxWidth: .infinity)
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
        } else if hasMore {
            HomeFeedLoadMore(contentVersion: loadMoreID, onLoad: onLoadMore)
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
        }
    }

    @ViewBuilder
    private var emptyStateRow: some View {
        let showLoading = topics == nil || isLoading
        let hasError = errorMessage != nil
        HomeFeedStateView(
            systemImage: showLoading
                ? "arrow.triangle.2.circlepath"
                : hasError
                    ? "wifi.exclamationmark"
                    : "doc.text.magnifyingglass",
            title: showLoading
                ? "正在加载主题"
                : hasError ? "加载失败" : "暂时没有内容",
            message: showLoading
                ? "稍等片刻，内容马上回来。"
                : errorMessage ?? "当前列表没有加载到主题，可以稍后再试。",
            isLoading: showLoading
        ) {
            Task {
                await onRetry()
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
    }

    @ViewBuilder
    private var collectionBarListRow: some View {
        if !collections.isEmpty {
            collectionBar
                .listRowInsets(
                    EdgeInsets(top: 10, leading: 0, bottom: 8, trailing: 0)
                )
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
        }
    }

    @ViewBuilder
    private var collectionBar: some View {
        if !collections.isEmpty {
            HomeNodeCollectionBar(collections: collections)
        }
    }
}

private struct HomeFeedLoadMore: View {
    let contentVersion: Int
    let onLoad: () async -> Void
    @State private var isVisible = false

    var body: some View {
        ProgressView()
            .frame(maxWidth: .infinity)
            .onScrollVisibilityChange { isVisible = $0 }
            .task(id: isVisible ? contentVersion : nil) {
                guard isVisible else { return }
                await onLoad()
            }
    }
}

private struct HomeFeedStateView: View {
    let systemImage: String
    let title: String
    let message: String
    let isLoading: Bool
    let retryAction: (() -> Void)?

    var body: some View {
        Group {
            if isLoading {
                ProgressView(title)
            } else {
                ContentUnavailableView {
                    Label(title, systemImage: systemImage)
                } description: {
                    Text(message)
                } actions: {
                    if let retryAction {
                        Button(
                            "重新加载",
                            systemImage: "arrow.clockwise",
                            action: retryAction
                        )
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
        .background(Color(.systemGroupedBackground))
    }
}

enum HomeFeed: Hashable, Identifiable {
    case latest
    case hot
    case collection(UUID)

    static let builtInFeeds: [HomeFeed] = [.latest, .hot]

    var id: String {
        switch self {
        case .latest:
            return "latest"
        case .hot:
            return "hot"
        case .collection(let id):
            return id.uuidString
        }
    }

    @MainActor
    var title: String {
        switch self {
        case .latest:
            return "最新"
        case .hot:
            return "热门"
        case .collection(let id):
            return NodeCollectionManager.shared.customCollection(id: id)?.name ?? ""
        }
    }
}

extension HomeFeed {
    @MainActor
    static func orderedFeeds(
        using collectionManager: NodeCollectionManager
    ) -> [HomeFeed] {
        collectionManager.homeFeedOrderIDs.compactMap {
            HomeFeed(id: $0, collectionManager: collectionManager)
        }
    }

    @MainActor
    static func visibleFeeds(
        using collectionManager: NodeCollectionManager
    ) -> [HomeFeed] {
        Array(orderedFeeds(using: collectionManager).prefix(3))
    }

    @MainActor
    init?(id: String, collectionManager: NodeCollectionManager) {
        if id == NodeCollectionManager.latestFeedID {
            self = .latest
            return
        }
        if id == NodeCollectionManager.hotFeedID {
            self = .hot
            return
        }

        let prefix = "collection:"
        guard id.hasPrefix(prefix) else { return nil }
        let rawID = String(id.dropFirst(prefix.count))
        guard let uuid = UUID(uuidString: rawID),
            collectionManager.customCollection(id: uuid) != nil
        else { return nil }
        self = .collection(uuid)
    }

    var feedID: String {
        switch self {
        case .latest:
            return NodeCollectionManager.latestFeedID
        case .hot:
            return NodeCollectionManager.hotFeedID
        case .collection(let id):
            return NodeCollectionManager.collectionFeedID(id)
        }
    }
}

#Preview {
    HomeView()
}
