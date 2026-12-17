//
//  NodeGroupView.swift
//  Vole
//
//  Created by 杨权 on 11/13/25.
//

import Kingfisher
import SwiftUI

struct NodeCollectionView: View {
    @Binding var path: NavigationPath

    @State var collection: NodeCollection
    @State private var topics: [Topic] = []
    @State private var isLoading = true
    @State private var loadErrorMessage: String?

    @StateObject private var nodeManager = NodeManager.shared
    @ObservedObject private var userManager = UserManager.shared
    @ObservedObject private var blockManager = BlockManager.shared

    var body: some View {
        List {
            nodeSelectorHeader
                .listRowInsets(
                    EdgeInsets(
                        top: 10,
                        leading: 12,
                        bottom: 8,
                        trailing: 0
                    )
                )
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)

            if isLoading && topics.isEmpty {
                HStack {
                    Spacer()
                    ProgressView("加载中…")
                    Spacer()
                }
                .padding(.vertical, 24)
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            } else if let loadErrorMessage,
                blockManager.visible(topics).isEmpty
            {
                ContentUnavailableView {
                    Label("主题加载失败", systemImage: "wifi.exclamationmark")
                } description: {
                    Text(loadErrorMessage)
                } actions: {
                    Button("重新加载", systemImage: "arrow.clockwise") {
                        Task { await loadTopics() }
                    }
                }
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            } else if blockManager.visible(topics).isEmpty {
                ContentUnavailableView(
                    "暂无主题",
                    systemImage: "text.bubble",
                    description: Text("这些节点暂时没有可显示的主题。")
                )
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            } else {
                ForEach(blockManager.visible(topics)) { topic in
                    TopicRow(topic: topic) {
                        if userManager.token != nil {
                            path.append(Route.topicId(topic.id))
                        } else {
                            path.append(Route.topic(topic))
                        }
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

                if let loadErrorMessage {
                    ContentUnavailableView {
                        Label("主题加载失败", systemImage: "wifi.exclamationmark")
                    } description: {
                        Text(loadErrorMessage)
                    } actions: {
                        Button("重新加载", systemImage: "arrow.clockwise") {
                            Task { await loadTopics() }
                        }
                    }
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Color(.systemGroupedBackground))
        .navigationTitle(collection.name)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if topics.isEmpty {
                await loadTopics()
            }
        }
        .refreshable {
            await loadTopics()
        }
    }

    private var nodeSelectorHeader: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ForEach(collection.nodeNames, id: \.self) { nodeName in
                    let node = nodeManager.getNode(nodeName)

                    Button {
                        openNode(node, named: nodeName)
                    } label: {
                        nodeCard(node, named: nodeName)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 4)
            .padding(.trailing, 16)
        }
    }

    private func openNode(_ node: Node?, named nodeName: String) {
        if let node {
            path.append(Route.node(node))
        } else {
            path.append(Route.nodeName(nodeName))
        }
    }

    private func nodeCard(_ node: Node?, named nodeName: String) -> some View {
        HStack(spacing: 10) {
            nodeAvatar(node, named: nodeName)

            VStack(alignment: .leading, spacing: 2) {
                Text(node?.title ?? nodeName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 10)
        .background {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(collection.color.opacity(0.14))
        }
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func nodeAvatar(_ node: Node?, named nodeName: String) -> some View {
        Group {
            if let avatarPath = node?.getHighestQualityAvatar(),
                let url = nodeAvatarURL(from: avatarPath)
            {
                KFImage(url)
                    .placeholder { nodeAvatarPlaceholder(node, named: nodeName) }
                    .fade(duration: 0.15)
                    .resizable()
                    .scaledToFill()
            } else {
                nodeAvatarPlaceholder(node, named: nodeName)
            }
        }
        .frame(width: 30, height: 30)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func nodeAvatarPlaceholder(
        _ node: Node?,
        named nodeName: String
    ) -> some View {
        ZStack {
            collection.color.opacity(0.16)
            Text(String((node?.title ?? nodeName).prefix(1)))
                .font(.caption.weight(.bold))
                .foregroundStyle(collection.color)
        }
    }

    private func nodeAvatarURL(from path: String) -> URL? {
        SiteConfiguration.makeSiteURL(from: path)
    }

    // 并发加载所有节点的 topics
    private func loadTopics() async {
        isLoading = true
        defer { isLoading = false }
        loadErrorMessage = nil

        do {
            let sorted = try await withThrowingTaskGroup(of: [Topic].self) { group in
                for name in collection.nodeNames {
                    group.addTask {
                        let response = try await V2exAPI().topics(
                            nodeName: name
                        ) ?? []
                        return response.map { topic in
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
                    all += list
                }

                return all.sorted { ($0.created ?? 0) > ($1.created ?? 0) }
            }
            topics = sorted
        } catch {
            if error is CancellationError { return }
            loadErrorMessage = "加载主题失败，请检查网络连接后重试。"
        }
    }
}
