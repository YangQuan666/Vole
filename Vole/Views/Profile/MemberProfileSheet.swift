import SwiftUI

struct MemberProfileSheet: View {
    let member: Member

    @Environment(\.dismiss) private var dismiss
    @State private var showBlockConfirmation = false

    var body: some View {
        NavigationStack {
            List {
                MemberDetailView(member: member)
            }
            .navigationTitle(member.username)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(role: .destructive) {
                        showBlockConfirmation = true
                    } label: {
                        Label("屏蔽用户", systemImage: "person.slash")
                    }
                    .labelStyle(.iconOnly)
                }

                ToolbarItem(placement: .topBarTrailing) {
                    ToolbarCloseButton()
                }
            }
            .alert("确定要屏蔽该用户吗？", isPresented: $showBlockConfirmation) {
                Button("确认屏蔽", role: .destructive) {
                    BlockManager.shared.block(member.username)
                    dismiss()
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("屏蔽后，TA 发布的话题会从列表中隐藏，TA 的评论会从主题详情中隐藏。")
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

struct ToolbarCloseButton: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Button("关闭", systemImage: "xmark", role: .cancel) {
            dismiss()
        }
        .labelStyle(.iconOnly)
    }
}
