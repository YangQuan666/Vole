//
//  Home.swift
//  Vole
//
//  Created by 杨权 on 5/25/25.
//

import SwiftUI

struct HomeView: View {

    @Binding var selection: HomeFeed
    @State private var rowsByFeed: [HomeFeed: [TopicFeedItem]] = [:]
    @State private var feedErrors: [HomeFeed: String] = [:]
    @State private var showProfile = false
    @State private var feedRequests: [HomeFeed: UUID] = [:]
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
                feed: feed,
                collections: collectionManager.collections,
                rows: feed == .latest ? latestTopics.rows : rowsByFeed[feed],
                isLoading: feed == .latest
                    ? latestTopics.isLoading
                    : feedRequests[feed] != nil,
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
                onNavigate: { route in
                    navManager.homePath.append(route)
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
            .onChange(
                of: HomeFeedLoadContext(feed: feed, token: latestToken), initial: true
            ) { _, context in
                latestTopics.updateToken(context.token)
                Task { await loadTopicsIfNeeded(for: context.feed) }
            }
            .onChange(of: collectionManager.customCollections) { _, value in
                feedRequests = feedRequests.filter { key, _ in
                    if case .collection = key { return false }
                    return true
                }
                rowsByFeed = rowsByFeed.filter { key, _ in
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
        guard rowsByFeed[feed] == nil else { return }
        await loadTopics(for: feed)
    }

    @MainActor
    private func loadTopics(for feed: HomeFeed) async {
        if feed == .latest {
            await latestTopics.refresh()
            return
        }
        guard feedRequests[feed] == nil else { return }
        guard let action = action(for: feed) else {
            ensureVisibleSelection()
            return
        }
        let requestID = UUID()
        feedRequests[feed] = requestID
        defer {
            if feedRequests[feed] == requestID {
                feedRequests[feed] = nil
            }
        }
        feedErrors[feed] = nil
        do {
            let result = try await action()
            let rows = try await TopicFeedItem.prepare(
                result ?? [], relativeTo: URL(string: SiteConfiguration.selectedBaseURL)
            )
            guard feedRequests[feed] == requestID, !Task.isCancelled else { return }
            rowsByFeed[feed] = rows
        } catch {
            guard feedRequests[feed] == requestID,
                  !(error is CancellationError), !Task.isCancelled else { return }
            if rowsByFeed[feed] == nil {
                rowsByFeed[feed] = []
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
            return all.sorted {
                ($0.created ?? 0, $0.id) > ($1.created ?? 0, $1.id)
            }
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
        if feeds.count > 3 {
            Picker("category", selection: $selection) {
                ForEach(feeds) { feed in
                    Text(feed.title).tag(feed)
                }
            }
            .pickerStyle(.menu)
        } else {
            Picker("category", selection: $selection) {
                ForEach(feeds) { feed in
                    Text(feed.title).tag(feed)
                }
            }
            .pickerStyle(.segmented)
        }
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
    let feed: HomeFeed
    let collections: [NodeCollection]
    let rows: [TopicFeedItem]?
    let isLoading: Bool
    let hasMore: Bool
    let loadMoreID: Int
    let errorMessage: String?
    let onLoad: () async -> Void
    let onLoadMore: () async -> Void
    let onRetry: () async -> Void
    let onNavigate: (Route) -> Void
    let onSelectTopic: (Topic) -> Void

    @ObservedObject private var blockManager = BlockManager.shared
    @State private var scrollPosition = ScrollPosition(edge: .top)

    private var showsLoadingState: Bool {
        guard let rows else { return true }
        return rows.isEmpty && isLoading
    }

    var body: some View {
        List {
            collectionBarListRow

            if let rows, !rows.isEmpty {
                topicRows(rows)
            } else if !showsLoadingState {
                emptyStateRow
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Color(.systemGroupedBackground))
        .homeLikeListTopInset()
        .scrollPosition($scrollPosition)
        .onChange(of: feed) { _, _ in
            scrollPosition.scrollTo(edge: .top)
        }
        .refreshable {
            await onLoad()
        }
        .overlay {
            if showsLoadingState {
                ProgressView("正在加载主题")
                    .allowsHitTesting(false)
            }
        }
    }

    @ViewBuilder
    private func topicRows(_ rows: [TopicFeedItem]) -> some View {
        ForEach(rows.filter { !blockManager.isHidden($0.topic) }) { row in
            TopicRow(item: row, onNavigate: onNavigate) {
                onSelectTopic(row.topic)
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
        let hasError = errorMessage != nil
        ContentUnavailableView {
            Label(
                hasError ? "加载失败" : "暂时没有内容",
                systemImage: hasError ? "wifi.exclamationmark" : "doc.text.magnifyingglass"
            )
        } description: {
            Text(errorMessage ?? "当前列表没有加载到主题，可以稍后再试。")
        } actions: {
            Button("重新加载", systemImage: "arrow.clockwise") {
                Task {
                    await onRetry()
                }
            }
        }
        .frame(maxWidth: .infinity)
        .background(Color(.systemGroupedBackground))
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
            .onChange(of: isVisible ? contentVersion : nil) { _, visibleVersion in
                guard visibleVersion != nil else { return }
                // Once started, a page load should finish even if the footer scrolls away.
                Task { await onLoad() }
            }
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
