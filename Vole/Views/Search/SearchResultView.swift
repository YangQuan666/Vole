//
//  SearchResultsView.swift
//  Vole
//
//  Created by 杨权 on 11/23/25.
//

import CryptoKit
import Kingfisher
import SwiftUI

struct SearchResultView: View {
    let query: String

    private enum SearchLoadState: Equatable {
        case idle
        case loading
        case loaded
        case failed(String)
    }

    enum SearchCategory: String, CaseIterable, Identifiable {
        case topic = "话题"
        case node = "节点"
        case user = "用户"

        var id: String { self.rawValue }
    }

    @State private var selectedCategory: SearchCategory = .topic
    @State private var results: [SoV2exHit] = []
    @State private var topicLoadState: SearchLoadState = .idle
    @State private var pagingState = SearchPagingState()
    @State private var isPagingLoading = false
    @State private var pagingErrorMessage: String?
    /// 每次重置话题搜索时递增，用于丢弃旧筛选条件下仍在途的请求结果
    @State private var topicSearchGeneration = 0

    @State private var nodes: [Node] = []
    @State private var nodeLoadState: SearchLoadState = .idle
    @State private var users: [Member] = []
    @State private var userLoadState: SearchLoadState = .idle

    @ObservedObject private var nodeManager = NodeManager.shared
    @ObservedObject private var userManager = UserManager.shared
    @ObservedObject private var blockManager = BlockManager.shared

    @State private var filterOptions = SearchFilterOptions()
    @State private var isNodeFilterPresented = false

    @Binding var path: NavigationPath

    private var currentLoadState: SearchLoadState {
        switch selectedCategory {
        case .topic: return topicLoadState
        case .node: return nodeLoadState
        case .user: return userLoadState
        }
    }

    private var isLoading: Bool {
        if case .loading = currentLoadState {
            return true
        }
        return false
    }

    private var currentErrorMessage: String? {
        if case .failed(let message) = currentLoadState {
            return message
        }
        return nil
    }

    private var shouldShowEmptyState: Bool {
        currentLoadState == .loaded && isCurrentCategoryEmpty
    }

    private var shouldShowErrorState: Bool {
        currentErrorMessage != nil
    }

    private var activeTopicFilterLabels: [String] {
        var labels: [String] = []

        if filterOptions.timeRange != .all {
            labels.append(filterOptions.timeRange.rawValue)
        }

        let nodeName = filterOptions.nodeName.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        if !nodeName.isEmpty {
            labels.append("节点: \(nodeName)")
        }

        switch filterOptions.sortType {
        case .weight:
            break
        case .timeDesc:
            labels.append("排序: 最新")
        case .timeAsc:
            labels.append("排序: 最早")
        }

        return labels
    }

    private var hasVisibleTopicFilters: Bool {
        !activeTopicFilterLabels.isEmpty
    }

    private var visibleTopicResults: [SoV2exHit] {
        results.filter {
            !blockManager.blockedTopicIds.contains($0.source.id)
                && !blockManager.isBlocked($0.source.member)
                && !blockManager.isNodeBlocked(id: $0.source.node)
        }
    }

    private var hasMoreTopicResults: Bool {
        guard let total = pagingState.totalResults else { return false }
        return pagingState.currentOffset < total
    }

    private var selectedFilterNode: Node? {
        let nodeName = filterOptions.nodeName.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        guard !nodeName.isEmpty else { return nil }
        return nodeManager.getNode(nodeName)
    }

    private var topicNodeButtonTitle: String {
        if let selectedFilterNode {
            return selectedFilterNode.title ?? selectedFilterNode.name
        }

        let nodeName = filterOptions.nodeName.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        return nodeName.isEmpty ? "节点" : nodeName
    }

    var body: some View {
        List {
            Section(header: categoryPickerView, footer: footerView) {
                categoryControlsRow

                if isLoading {
                    ProgressView("搜索中…")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 40)
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                } else if shouldShowErrorState {
                    errorStateView
                } else if shouldShowEmptyState {
                    emptyStateView
                        .transition(.opacity)
                } else {
                    renderSearchResults()
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Color(.systemGroupedBackground))
        .scrollDismissesKeyboard(.immediately)
        .homeLikeListTopInset()
        .sheet(isPresented: $isNodeFilterPresented) {
            SearchNodeFilterSheet(
                nodeName: $filterOptions.nodeName,
                onConfirm: {
                    isNodeFilterPresented = false
                    applyTopicFilters()
                },
                onCancel: {
                    isNodeFilterPresented = false
                }
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .task {
            await performSearch()
        }
        .onChange(of: selectedCategory) {
            Task { await performSearch() }
        }
    }

    private func resetTopicData() {
        topicSearchGeneration += 1
        results = []
        topicLoadState = .idle
        pagingState = SearchPagingState()
        isPagingLoading = false
        pagingErrorMessage = nil
    }

    @ViewBuilder
    private func renderSearchResults() -> some View {
        switch selectedCategory {
        case .topic:
            ForEach(visibleTopicResults) { res in
                SearchRowView(result: res) {
                    path.append(Route.topicId(res.source.id))
                }
                .onAppear {
                    if res.id == visibleTopicResults.last?.id {
                        Task { await loadNextPage() }
                    }
                }
                .listRowInsets(
                    EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12)
                )
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            }

        case .node:
            ForEach(nodes) { node in
                Button {
                    path.append(Route.node(node))
                } label: {
                    NodeRowView(node: node)
                        .searchResultCardStyle()
                }
                .buttonStyle(.plain)
                .listRowInsets(
                    EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12)
                )
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            }

        case .user:
            ForEach(users) { member in
                Button {
                    path.append(Route.member(member))
                } label: {
                    SearchMemberRowView(member: member)
                        .searchResultCardStyle()
                }
                .buttonStyle(.plain)
                .listRowInsets(
                    EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12)
                )
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            }
        }
    }

    private var isCurrentCategoryEmpty: Bool {
        switch selectedCategory {
        case .topic: return visibleTopicResults.isEmpty
        case .node: return nodes.isEmpty
        case .user: return users.isEmpty
        }
    }

    private var categoryPickerView: some View {
        Picker("搜索类别", selection: $selectedCategory) {
            ForEach(SearchCategory.allCases) { category in
                Text(category.rawValue).tag(category)
            }
        }
        .pickerStyle(.segmented)
        .padding(.vertical, 4)
        .textCase(nil)
    }

    @ViewBuilder
    private var categoryControlsRow: some View {
        if categorySummaryText != nil || selectedCategory == .topic {
            VStack(alignment: .leading, spacing: 10) {
                if let categorySummaryText {
                    Text(categorySummaryText)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                if selectedCategory == .topic {
                    topicFilterBar
                }
            }
            .padding(.vertical, 4)
            .listRowInsets(
                EdgeInsets(top: 2, leading: 12, bottom: 6, trailing: 12)
            )
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
        }
    }

    private var categorySummaryText: String? {
        switch selectedCategory {
        case .topic:
            if let total = pagingState.totalResults {
                let totalText = total.formattedCount
                let displayedText = visibleTopicResults.count.formattedCount
                return pagingState.currentOffset >= total
                    && total == visibleTopicResults.count
                    ? "共 \(totalText) 条结果"
                    : "共 \(totalText) 条结果，已展示 \(displayedText) 条"
            }

            if !visibleTopicResults.isEmpty {
                return "已展示 \(visibleTopicResults.count.formattedCount) 条结果"
            }

            return nil
        case .node:
            guard !nodes.isEmpty else { return nil }
            return "共 \(nodes.count.formattedCount) 个匹配节点"
        case .user:
            guard !users.isEmpty else { return nil }
            return "共 \(users.count.formattedCount) 位相关用户"
        }
    }

    private var topicFilterBar: some View {
        HStack(spacing: 10) {
            Menu {
                Picker("时间范围", selection: timeRangeSelection) {
                    ForEach(SearchTimeRange.allCases) { range in
                        Text(range.rawValue).tag(range)
                    }
                }
            } label: {
                filterControlCard(
                    heading: "时间",
                    value: filterOptions.timeRange.rawValue,
                    isActive: filterOptions.timeRange != .all
                )
            }
            .frame(maxWidth: .infinity)

            Button {
                isNodeFilterPresented = true
            } label: {
                filterControlCard(
                    heading: "节点",
                    value: filterOptions.nodeName.isEmpty
                        ? "全部"
                        : topicNodeButtonTitle,
                    isActive: !filterOptions.nodeName.trimmingCharacters(
                        in: .whitespacesAndNewlines
                    ).isEmpty
                )
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity)

            Menu {
                Picker("排序方式", selection: sortTypeSelection) {
                    ForEach(SearchSortType.allCases) { type in
                        Text(type.rawValue).tag(type)
                    }
                }
            } label: {
                filterControlCard(
                    heading: "排序",
                    value: filterOptions.sortType.rawValue,
                    isActive: filterOptions.sortType != .weight
                )
            }
            .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: 520)
        .frame(maxWidth: .infinity, alignment: .center)
    }

    private var timeRangeSelection: Binding<SearchTimeRange> {
        Binding(
            get: { filterOptions.timeRange },
            set: { setTimeRange($0) }
        )
    }

    private var sortTypeSelection: Binding<SearchSortType> {
        Binding(
            get: { filterOptions.sortType },
            set: { setSortType($0) }
        )
    }

    private func filterControlCard(
        heading: String,
        value: String,
        isActive: Bool
    ) -> some View {
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 3) {
                Text(heading)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Text(value)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(isActive ? Color.accentColor : Color.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            Spacer(minLength: 0)

            Image(systemName: "chevron.down")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(
                    isActive
                        ? Color.accentColor.opacity(0.09)
                        : Color(.secondarySystemGroupedBackground)
                )
        )
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.primary.opacity(0.06), lineWidth: 0.5)
        }
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    @ViewBuilder
    private var footerView: some View {
        if selectedCategory == .topic {
            if isPagingLoading {
                HStack(spacing: 8) {
                    Spacer()
                    ProgressView()
                        .controlSize(.small)
                    Text("正在加载更多...")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                    Spacer()
                }
                .padding(.vertical, 12)
            } else if let pagingErrorMessage, !results.isEmpty {
                VStack(spacing: 8) {
                    footerText(pagingErrorMessage)
                    Button("重试加载更多") {
                        Task { await loadNextPage() }
                    }
                    .font(.footnote)
                }
            } else if let total = pagingState.totalResults, !results.isEmpty {
                if pagingState.currentOffset >= total {
                    footerText("已加载全部 \(visibleTopicResults.count.formattedCount) 条结果")
                } else if !visibleTopicResults.isEmpty {
                    footerText(
                        "上滑加载更多 (共 \(total.formattedCount) 条，已展示 \(visibleTopicResults.count.formattedCount) 条)"
                    )
                }
            }
        }
    }

    private func footerText(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundColor(.secondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .listRowSeparator(.hidden)
    }

    private var emptyStateView: some View {
        ContentUnavailableView {
            Label(
                emptyStateTitle,
                systemImage: selectedCategory == .user
                    ? "person.slash" : "magnifyingglass"
            )
        } description: {
            Text(
                selectedCategory == .topic
                    && !results.isEmpty
                    && visibleTopicResults.isEmpty
                    ? "当前已加载的话题都被屏蔽设置隐藏了。"
                    : emptyStateDescription
            )
        } actions: {
            if selectedCategory == .topic {
                if hasVisibleTopicFilters {
                    Button("清除所有筛选", systemImage: "line.3.horizontal.decrease.circle") {
                        resetFilters()
                    }
                }

                if !results.isEmpty && hasMoreTopicResults && !isPagingLoading {
                    Button("继续查找", systemImage: "arrow.down") {
                        Task { await loadNextPage() }
                    }
                }
            }
        }
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
    }

    private var emptyStateTitle: String {
        switch selectedCategory {
        case .topic:
            return !results.isEmpty && visibleTopicResults.isEmpty
                ? "没有可显示的话题"
                : "没有找到相关话题"
        case .node: return "没有找到匹配的节点"
        case .user: return "没有找到匹配的用户"
        }
    }

    private var emptyStateDescription: String {
        "尝试更换关键词，或者确认\n拼写是否正确"
    }

    private var errorStateView: some View {
        ContentUnavailableView {
            Label("搜索失败", systemImage: "wifi.exclamationmark")
        } description: {
            Text(currentErrorMessage ?? "请稍后重试")
        } actions: {
            Button("重新搜索", systemImage: "arrow.clockwise") {
                retryCurrentSearch()
            }
        }
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
    }

    private func resetFilters() {
        filterOptions = SearchFilterOptions()
        applyTopicFilters()
    }

    private func retryCurrentSearch() {
        switch selectedCategory {
        case .topic:
            resetTopicData()
        case .node:
            nodes = []
            nodeLoadState = .idle
        case .user:
            users = []
            userLoadState = .idle
        }

        Task { await performSearch() }
    }

    private func performSearch() async {
        guard !query.isEmpty else { return }
        if currentLoadState != .idle {
            return
        }

        await MainActor.run { setCurrentLoadState(.loading) }

        switch selectedCategory {
        case .topic:
            await performTopicSearch()
        case .node:
            await performNodeSearch()
        case .user:
            await performUserSearch()
        }
    }

    private func performTopicSearch() async {
        let generation = topicSearchGeneration
        let req = buildRequest(from: 0)
        do {
            let res = try await SoV2exService.shared.search(req)
            if Task.isCancelled {
                await MainActor.run {
                    guard generation == self.topicSearchGeneration else { return }
                    if case .loading = self.topicLoadState {
                        self.topicLoadState = .idle
                    }
                }
                return
            }

            await MainActor.run {
                guard generation == self.topicSearchGeneration else { return }
                self.pagingErrorMessage = nil
                self.pagingState.totalResults = res.total
                self.results = SearchPagination.appendingUnique(res.hits, to: [])
                self.pagingState.currentOffset = res.hits.count
                self.topicLoadState = .loaded
            }
        } catch {
            let wasCancelled = error is CancellationError || Task.isCancelled
            await MainActor.run {
                guard generation == self.topicSearchGeneration else { return }
                if wasCancelled {
                    if case .loading = self.topicLoadState {
                        self.topicLoadState = .idle
                    }
                } else {
                    self.topicLoadState = .failed("话题搜索请求失败，请检查网络后重试")
                }
            }
        }
    }

    private func performNodeSearch() async {
        do {
            let list = try await nodeManager.search(name: query)
            if Task.isCancelled {
                await MainActor.run {
                    if case .loading = self.nodeLoadState {
                        self.nodeLoadState = .idle
                    }
                }
                return
            }
            await MainActor.run {
                self.nodes = list
                self.nodeLoadState = .loaded
            }
        } catch {
            let wasCancelled = error is CancellationError || Task.isCancelled
            await MainActor.run {
                if wasCancelled {
                    if case .loading = self.nodeLoadState {
                        self.nodeLoadState = .idle
                    }
                } else {
                    self.nodeLoadState = .failed("节点搜索失败，请检查网络后重试")
                }
            }
        }
    }

    private func performUserSearch() async {
        do {
            let members = try await userManager.search(name: query)
            if Task.isCancelled {
                await MainActor.run {
                    if case .loading = self.userLoadState {
                        self.userLoadState = .idle
                    }
                }
                return
            }
            await MainActor.run {
                self.users = members
                self.userLoadState = .loaded
            }
        } catch {
            let wasCancelled = error is CancellationError || Task.isCancelled
            await MainActor.run {
                if wasCancelled {
                    if case .loading = self.userLoadState {
                        self.userLoadState = .idle
                    }
                } else {
                    self.userLoadState = .failed("用户搜索失败，请检查网络后重试")
                }
            }
        }
    }

    private func loadNextPage() async {
        guard !isPagingLoading,
            let total = pagingState.totalResults,
            pagingState.currentOffset < total
        else { return }

        await MainActor.run {
            isPagingLoading = true
        }
        let generation = topicSearchGeneration
        let req = buildRequest(from: pagingState.currentOffset)

        do {
            let res = try await SoV2exService.shared.search(req)
            if Task.isCancelled {
                await MainActor.run {
                    guard generation == self.topicSearchGeneration else { return }
                    self.isPagingLoading = false
                }
                return
            }

            await MainActor.run {
                guard generation == self.topicSearchGeneration else { return }
                self.pagingErrorMessage = nil
                self.results = SearchPagination.appendingUnique(
                    res.hits,
                    to: self.results
                )
                self.pagingState.totalResults = res.total
                self.pagingState.currentOffset = SearchPagination.nextOffset(
                    currentOffset: self.pagingState.currentOffset,
                    fetchedCount: res.hits.count,
                    totalCount: res.total
                )
                self.isPagingLoading = false
            }
        } catch {
            let wasCancelled = error is CancellationError || Task.isCancelled
            await MainActor.run {
                guard generation == self.topicSearchGeneration else { return }
                self.isPagingLoading = false
                if !wasCancelled {
                    self.pagingErrorMessage = "加载更多失败，请稍后重试"
                }
            }
        }
    }

    private func buildRequest(from: Int) -> SoV2exSearchRequest {
        var req = SoV2exSearchRequest(
            q: query,
            from: from,
            size: pagingState.pageSize
        )

        if let startTime = filterOptions.timeRange.startTimeStamp {
            req.gte = startTime
        }

        let nodeName = filterOptions.nodeName.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        if !nodeName.isEmpty {
            req.node = nodeName
        }

        switch filterOptions.sortType {
        case .weight:
            req.sort = .sumup
            req.order = nil
        case .timeDesc:
            req.sort = .created
            req.order = .descending
        case .timeAsc:
            req.sort = .created
            req.order = .ascending
        }

        return req
    }
    private func setTimeRange(_ range: SearchTimeRange) {
        guard filterOptions.timeRange != range else { return }
        filterOptions.timeRange = range
        applyTopicFilters()
    }

    private func setSortType(_ sortType: SearchSortType) {
        guard filterOptions.sortType != sortType else { return }
        filterOptions.sortType = sortType
        applyTopicFilters()
    }

    private func applyTopicFilters() {
        resetTopicData()
        Task { await performSearch() }
    }

    @MainActor
    private func setCurrentLoadState(_ state: SearchLoadState) {
        switch selectedCategory {
        case .topic:
            topicLoadState = state
        case .node:
            nodeLoadState = state
        case .user:
            userLoadState = state
        }
    }
}

private struct SearchMemberRowView: View {
    let member: Member

    private var avatarURL: URL? {
        if let avatarPath = member.getHighestQualityAvatar() {
            if avatarPath.hasPrefix("//") {
                return URL(string: "https:\(avatarPath)")
            }

            if let url = URL(string: avatarPath), url.scheme != nil {
                return url
            }

            if let url = SiteConfiguration.makeSiteURL(from: avatarPath) {
                return url
            }
        }

        guard let memberID = member.id else { return nil }

        let identifier = String(memberID)
        let digest = Insecure.MD5.hash(data: Data(identifier.utf8))
        let hash = digest.map { String(format: "%02x", Int($0)) }.joined()
        let firstHashSegment = hash.prefix(4)
        let secondHashSegment = hash.dropFirst(4).prefix(4)
        let avatarPath =
            "avatar/\(firstHashSegment)/\(secondHashSegment)/\(identifier)_large.png"

        return URL(string: "https://cdn.v2ex.com/\(avatarPath)")
    }

    private var subtitle: String? {
        let memberNumber = member.id.map { "第 \($0.formatted()) 位会员" }
        let tagline = member.tagline?.trimmingCharacters(
            in: .whitespacesAndNewlines
        )

        var parts: [String] = []
        if let memberNumber {
            parts.append(memberNumber)
        }
        if let tagline, !tagline.isEmpty {
            parts.append(tagline)
        }

        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if let avatarURL {
                    KFImage(avatarURL)
                        .placeholder {
                            Circle()
                                .fill(Color.secondary.opacity(0.15))
                        }
                        .resizable()
                        .scaledToFill()
                } else {
                    Circle()
                        .fill(Color.secondary.opacity(0.15))
                        .overlay {
                            Image(systemName: "person.fill")
                                .foregroundStyle(.secondary)
                        }
                }
            }
            .frame(width: 44, height: 44)
            .clipShape(Circle())

            VStack(alignment: .leading, spacing: 4) {
                Text(member.username)
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                if let subtitle {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

#Preview {
    //    SearchResultsView()
}
