//
//  Home.swift
//  Vexer
//
//  Created by 杨权 on 5/25/25.
//

import SwiftUI

struct SearchView: View {
    let isActive: Bool
    let focusRequest: Int

    @State private var searchText = ""
    @State private var submittedQuery = ""
    @State private var showProfile = false
    @State private var showAlert = false
    @FocusState private var isSearchFocused: Bool

    @ObservedObject private var blockManager = BlockManager.shared
    @StateObject private var history = SearchHistory.shared
    @EnvironmentObject var navManager: NavigationManager
    @Environment(\.openURL) private var openURL

    init(isActive: Bool = true, focusRequest: Int = 0) {
        self.isActive = isActive
        self.focusRequest = focusRequest
    }

    var body: some View {
        NavigationStack(path: $navManager.searchPath) {
            VStack(spacing: 0) {
                if submittedQuery.isEmpty {
                    if history.keywords.isEmpty {
                        emptyStateView
                    } else {
                        SearchHistoryView(
                            onKeywordTapped: handleHistoryTap,
                            history: history
                        )
                    }
                } else {
                    SearchResultView(
                        query: submittedQuery,
                        path: $navManager.searchPath
                    )
                    .id(submittedQuery)
                }
            }
            .navigationTitle("搜索")
            .modifier(HomeTitleDisplayModeModifier())
            .navigationDestination(
                for: Route.self,
                destination: routeDestination
            )
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    AvatarView {
                        showProfile = true
                    }
                }
            }
            .sheet(isPresented: $showProfile) {
                ProfileView()
            }
            .modifier(
                SearchFieldModifier(
                    text: $searchText,
                    isFocused: $isSearchFocused
                )
            )
            .onSubmit(of: .search) {
                handleSubmit(searchText)
            }
        }
        .onChange(of: searchText) { _, newValue in
            if newValue.trimmingCharacters(
                in: .whitespacesAndNewlines
            ).isEmpty {
                if !submittedQuery.isEmpty {
                    submittedQuery = ""
                }
            }
        }
        .onChange(of: isActive) { _, active in
            if active {
                focusSearchOnActivation()
            }
        }
        .onChange(of: focusRequest) { _, _ in
            if isActive {
                focusSearchField()
            }
        }
        .onAppear {
            if isActive {
                focusSearchOnActivation()
            }
        }
    }

    // MARK: - Subviews & Helpers

    private var emptyStateView: some View {
        VStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(.tertiary)

            Text("搜索主题、节点和用户")
                .font(.headline)
                .foregroundStyle(.secondary)

            Text(
                searchText.trimmingCharacters(
                    in: .whitespacesAndNewlines
                ).isEmpty
                    ? "输入关键词，开始探索 V2EX"
                    : "点击键盘上的搜索开始查找"
            )
            .font(.subheadline)
            .foregroundStyle(.tertiary)
            .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }

    private func handleHistoryTap(keyword: String) {
        searchText = keyword
        handleSubmit(keyword)
    }

    private func handleSubmit(_ keyword: String) {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        if searchText != trimmed {
            searchText = trimmed
        }
        history.add(trimmed)
        if !navManager.searchPath.isEmpty {
            navManager.searchPath = NavigationPath()
        }
        submittedQuery = trimmed
        // 只收起键盘，保留搜索框内的关键词和当前结果页
        isSearchFocused = false
    }

    private func focusSearchOnActivation() {
        guard submittedQuery.isEmpty else { return }
        focusSearchField()
    }

    private func focusSearchField() {
        guard navManager.searchPath.isEmpty else { return }
        isSearchFocused = true
    }

    @ViewBuilder
    private func routeDestination(for route: Route) -> some View {
        switch route {
        case .topicId(let topicId):
            DetailView(topicId: topicId, path: $navManager.searchPath)
        case .nodeName(let nodeName):
            NodeDetailView(nodeName: nodeName, path: $navManager.searchPath)
        case .node(let node):
            NodeDetailView(node: node, path: $navManager.searchPath)
        case .member(let member):
            memberDetailView(for: member)
        default:
            EmptyView()
        }
    }

    @ViewBuilder
    private func memberDetailView(for member: Member) -> some View {
        let shareURL = member.url ?? ""

        List {
            MemberDetailView(member: member)
        }
        .toolbar {
            ToolbarItem {
                ShareLink(item: shareURL) {
                    Image(systemName: "square.and.arrow.up")
                }
            }

            if #available(iOS 26, *) {
                ToolbarSpacer(.fixed)
            }

            ToolbarItem {
                Menu {
                    if blockManager.isBlocked(member.username) {
                        Button("取消屏蔽用户", systemImage: "person") {
                            blockManager.unblock(member.username)
                        }
                        .tint(.red)
                    } else {
                        Button("屏蔽用户", systemImage: "person.slash") {
                            showAlert = true
                        }
                        .tint(.red)
                    }

                    Button("在浏览器中打开", systemImage: "safari") {
                        if let url = URL(string: shareURL) {
                            openURL(url)
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .alert("确定要屏蔽该用户吗？", isPresented: $showAlert) {
            Button("确认屏蔽", role: .destructive) {
                blockManager.block(member.username)
                if !navManager.searchPath.isEmpty {
                    navManager.searchPath.removeLast()
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("屏蔽后，TA 发布的话题会从列表中隐藏，TA 的评论会从主题详情中隐藏。")
        }
    }
}

private struct SearchFieldModifier: ViewModifier {
    @Binding var text: String
    var isFocused: FocusState<Bool>.Binding

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content
                .searchable(text: $text, prompt: "搜索 主题、节点、用户")
                .searchFocused(isFocused)
                .searchDictationBehavior(.inline(activation: .onSelect))
        } else {
            content
                .searchable(
                    text: $text,
                    placement: .navigationBarDrawer(displayMode: .always),
                    prompt: "搜索 主题、节点、用户"
                )
                .searchFocused(isFocused)
                .searchDictationBehavior(.inline(activation: .onSelect))
        }
    }
}

#Preview {
    SearchView()
        .environmentObject(NavigationManager())
}
