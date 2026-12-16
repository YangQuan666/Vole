//
//  NodeRowView.swift
//  Vole
//
//  Created by 杨权 on 10/19/25.
//

import Kingfisher
import SwiftUI

struct NodeRowView: View {
    let node: Node

    var body: some View {
        HStack(spacing: 12) {
            nodeAvatar

            VStack(alignment: .leading, spacing: 3) {
                Text(node.title ?? node.name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Text(node.displaySubtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private var nodeAvatar: some View {
        Group {
            if let avatarURL = node.getHighestQualityAvatar(),
                let url = makeFullURL(from: avatarURL)
            {
                KFImage(url)
                    .placeholder {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.secondary.opacity(0.12))
                    }
                    .resizable()
                    .scaledToFill()
            } else {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.secondary.opacity(0.12))
            }
        }
        .frame(width: 44, height: 44)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.primary.opacity(0.05), lineWidth: 0.5)
        }
    }

    /// 构建完整 URL（支持相对路径）
    private func makeFullURL(from path: String) -> URL? {
        SiteConfiguration.makeSiteURL(from: path)
    }
}

#Preview {
    //    if let node = ModelData().topics[0].node {
    //        NodeRowView(node: node)
    //    }
}
