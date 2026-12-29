//
//  NotifyView.swift
//  Vole
//
//  Created by 杨权 on 8/25/25.
//

import SwiftUI

struct NotifyView: View {
    @State private var showAlert = false
    @State private var notificationFilter = NotificationFilter.all
    @ObservedObject private var userManager = UserManager.shared
    @ObservedObject private var notifyManager = NotifyManager.shared
    @EnvironmentObject var navManager: NavigationManager

    private var isLoggedIn: Bool {
        userManager.currentMember != nil
    }

    var body: some View {
        NavigationStack(path: $navManager.notifyPath) {
            content
                .navigationTitle("通知")
                .modifier(HomeTitleDisplayModeModifier())
                .navigationDestination(for: Route.self) { route in
                    switch route {
                    case .topicId(let topicId):
                        DetailView(topicId: topicId, path: $navManager.notifyPath)
                    case .nodeName(let nodeName):
                        NodeDetailView(
                            nodeName: nodeName,
                            path: $navManager.notifyPath
                        )
                    case .node(let node):
                        NodeDetailView(node: node, path: $navManager.notifyPath)
                    default:
                        EmptyView()
                    }
                }
                .toolbar {
                    if isLoggedIn && notifyManager.unreadCount > 0 {
                        ToolbarItem {
                            Button {
                                showAlert = true
                            } label: {
                                Image(systemName: "tray.and.arrow.down")
                            }
                            .accessibilityLabel("全部已读")
                        }
                    }
                    if #available(iOS 26.0, *), isLoggedIn,
                        notifyManager.unreadCount > 0
                    {
                        ToolbarSpacer(.fixed)
                    }
                    if isLoggedIn {
                        ToolbarItem {
                            notificationFilterButton
                        }
                    }
                }
                .alert("一键已读所有通知？", isPresented: $showAlert) {
                    Button("确认", role: .destructive) {
                        notifyManager.markAllRead()
                    }
                    Button("取消", role: .cancel) {}
                }
        }
    }

    private var notificationFilterButton: some View {
        Button {
            withAnimation(.snappy) {
                notificationFilter = notificationFilter == .all ? .unread : .all
            }
        } label: {
            Image(
                systemName: notificationFilter == .all
                    ? "line.3.horizontal.decrease.circle"
                    : "line.3.horizontal.decrease.circle.fill"
            )
        }
        .accessibilityLabel(
            notificationFilter == .all ? "筛选未读通知" : "显示全部通知"
        )
        .accessibilityValue(notificationFilter == .all ? "全部" : "未读")
    }

    private var filteredNotifications: [Notification] {
        switch notificationFilter {
        case .all:
            notifyManager.notifications
        case .unread:
            notifyManager.notifications.filter { !notifyManager.isRead($0.id) }
        }
    }

    private var notificationSections: [NotificationSection] {
        let now = Date()
        let calendar = Calendar.current
        var groups: [NotificationTimeGroup: [Notification]] = [:]
        var groupOrder: [NotificationTimeGroup] = []

        for notification in filteredNotifications {
            let group = NotificationTimeGroup(
                created: notification.created,
                now: now,
                calendar: calendar
            )
            if groups[group] == nil {
                groupOrder.append(group)
            }
            groups[group, default: []].append(notification)
        }

        return groupOrder.map { group in
            let notifications = groups[group] ?? []
            return NotificationSection(
                group: group,
                notifications: notifications,
                unreadCount: notifications.filter { !notifyManager.isRead($0.id) }.count
            )
        }
    }

    @ViewBuilder
    private var content: some View {
        if !isLoggedIn {
            ContentUnavailableView(
                "登录后查看通知",
                systemImage: "bell.slash",
                description: Text("回复、提到、收藏和感谢都会在这里出现")
            )
        } else {
            notificationList
        }
    }

    private var notificationList: some View {
        // 使用 List 承载通知卡片，行内的 swipeActions 才能生效。
        List {
            ForEach(notificationSections) { section in
                Section {
                    ForEach(section.notifications, id: \.id) { item in
                        NotifyRowView(item: item) { topicId in
                            navManager.notifyPath.append(Route.topicId(topicId))
                        }
                        .notificationListRow()
                        .onAppear {
                            if notificationFilter == .all,
                                item.id == notifyManager.notifications.last?.id
                            {
                                Task {
                                    await notifyManager.loadNextPage()
                                }
                            }
                        }
                    }
                } header: {
                    Text(sectionHeaderTitle(section))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .textCase(nil)
                }
            }

            if !filteredNotifications.isEmpty && showsFooter {
                footerView
                    .notificationListRow()
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Color(.systemGroupedBackground))
        .homeLikeListTopInset()
        .overlay {
            listStateOverlay
        }
        .overlay(alignment: .top) {
            if notifyManager.hasPendingRefresh {
                pendingRefreshBanner
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .refreshable {
            await notifyManager.refresh()
        }
        .animation(.snappy, value: notifyManager.hasPendingRefresh)
    }

    @ViewBuilder
    private var listStateOverlay: some View {
        if filteredNotifications.isEmpty {
            if notifyManager.notifications.isEmpty && notifyManager.isLoading {
                loadingStateView
            } else {
                emptyStateView
            }
        }
    }

    private var loadingStateView: some View {
        ContentUnavailableView {
            ProgressView()
                .controlSize(.large)
        } description: {
            Text("正在同步通知…")
            Text("稍等一下，最新互动马上出现")
        }
        .allowsHitTesting(false)
    }

    private func sectionHeaderTitle(_ section: NotificationSection) -> String {
        guard notificationFilter == .all, section.unreadCount > 0 else {
            return section.title
        }
        return "\(section.title) · \(section.unreadCount) 条未读"
    }

    private var emptyStateView: some View {
        let canLoadMore = notificationFilter == .unread
            && notifyManager.hasNextPage
            && !notifyManager.notifications.isEmpty

        return ContentUnavailableView {
            Label(
                notificationFilter.emptyTitle,
                systemImage: notificationFilter.symbol
            )
        } description: {
            if notificationFilter == .all {
                Text("有人和你互动时，这里会自动更新")
            } else if canLoadMore {
                Text("当前已加载的通知里没有未读通知。")
            } else {
                Text("当前没有未读通知")
            }
        } actions: {
            if canLoadMore {
                loadMoreButton
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(canLoadMore)
    }

    private var loadMoreButton: some View {
        Button {
            Task {
                await notifyManager.loadNextPage()
            }
        } label: {
            if notifyManager.isLoading {
                ProgressView()
                    .controlSize(.small)
            } else {
                Label("加载更多通知", systemImage: "arrow.down")
            }
        }
        .disabled(notifyManager.isLoading)
    }

    private var showsFooter: Bool {
        if notificationFilter == .all {
            if notifyManager.hasNextPage {
                return notifyManager.isLoading
            }
            return notifyManager.totalCount > 0
        }
        return notifyManager.totalCount > 0
    }

    @ViewBuilder
    private var footerView: some View {
        if notificationFilter == .all {
            if notifyManager.hasNextPage {
                if notifyManager.isLoading {
                    HStack(spacing: 10) {
                        ProgressView()
                            .controlSize(.small)
                        Text("正在加载更多通知…")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 12)
                }
            } else if notifyManager.totalCount > 0 {
                Text("已加载全部 \(notifyManager.totalCount) 条通知")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 12)
            }
        } else if notifyManager.hasNextPage {
            loadMoreButton
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 12)
        } else if notifyManager.totalCount > 0 {
            Text("已显示全部未读通知")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 12)
        }
    }

    private var pendingRefreshBanner: some View {
        HStack {
            Spacer()
            Button {
                notifyManager.applyPendingRefresh()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.down.circle.fill")
                        .imageScale(.medium)
                    Text(pendingRefreshText)
                        .lineLimit(1)
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.accentColor)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(.regularMaterial, in: Capsule())
                .overlay {
                    Capsule()
                        .stroke(Color.accentColor.opacity(0.12), lineWidth: 1)
                }
            }
            .buttonStyle(.plain)
            Spacer()
        }
        .padding(.top, 8)
    }

    private var pendingRefreshText: String {
        if notifyManager.pendingNewCount > 0 {
            return "有 \(notifyManager.pendingNewCount) 条新通知，点击更新"
        }
        return "有新通知，点击更新"
    }
}

private enum NotificationFilter: String {
    case all
    case unread

    var emptyTitle: String {
        switch self {
        case .all: "还没有通知"
        case .unread: "没有未读通知"
        }
    }

    var symbol: String {
        switch self {
        case .all: "tray.full"
        case .unread: "envelope.badge"
        }
    }
}

private struct NotificationSection: Identifiable {
    let group: NotificationTimeGroup
    let notifications: [Notification]
    let unreadCount: Int

    var id: NotificationTimeGroup { group }
    var title: String { group.title }
}

private enum NotificationTimeGroup: Hashable {
    case today(NotificationDayPeriod)
    case yesterday
    case dayBeforeYesterday
    case recentWeek
    case recentMonth
    case recentHalfYear
    case year(Int)
    case undated

    init(created: Int?, now: Date, calendar: Calendar) {
        guard let created else {
            self = .undated
            return
        }

        let date = Date(timeIntervalSince1970: TimeInterval(created))
        let startOfToday = calendar.startOfDay(for: now)

        if calendar.isDate(date, inSameDayAs: now) {
            self = .today(
                NotificationDayPeriod(
                    hour: calendar.component(.hour, from: date)
                )
            )
            return
        }

        if calendar.isDateInYesterday(date) {
            self = .yesterday
            return
        }

        if let dayBefore = calendar.date(
            byAdding: .day,
            value: -2,
            to: startOfToday
        ), calendar.isDate(date, inSameDayAs: dayBefore) {
            self = .dayBeforeYesterday
            return
        }

        let weekAgo = calendar.date(byAdding: .day, value: -7, to: now) ?? now
        let monthAgo = calendar.date(byAdding: .month, value: -1, to: now) ?? weekAgo
        let halfYearAgo = calendar.date(byAdding: .month, value: -6, to: now) ?? monthAgo

        if date >= weekAgo {
            self = .recentWeek
        } else if date >= monthAgo {
            self = .recentMonth
        } else if date >= halfYearAgo {
            self = .recentHalfYear
        } else {
            self = .year(calendar.component(.year, from: date))
        }
    }

    var title: String {
        switch self {
        case .today(let period):
            "今天 \(period.title)"
        case .yesterday:
            "昨天"
        case .dayBeforeYesterday:
            "前天"
        case .recentWeek:
            "近一周"
        case .recentMonth:
            "近一个月"
        case .recentHalfYear:
            "近半年"
        case .year(let year):
            "\(year) 年"
        case .undated:
            "日期未知"
        }
    }
}

private enum NotificationDayPeriod: Hashable {
    case earlyMorning
    case morning
    case afternoon
    case evening

    init(hour: Int) {
        switch hour {
        case 0..<6:
            self = .earlyMorning
        case 6..<12:
            self = .morning
        case 12..<18:
            self = .afternoon
        default:
            self = .evening
        }
    }

    var title: String {
        switch self {
        case .earlyMorning: "凌晨"
        case .morning: "上午"
        case .afternoon: "下午"
        case .evening: "晚上"
        }
    }
}

private extension View {
    /// 保持原卡片样式：去掉系统分隔线与行背景，行间距与原 LazyVStack 一致。
    func notificationListRow() -> some View {
        listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
    }
}

#Preview {
    @Previewable var navManager = NavigationManager()
    NotifyView().environmentObject(navManager)
}
