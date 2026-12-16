//
//  BlockManager.swift
//  Vole
//
//  Created by 杨权 on 12/24/25.
//

import Foundation

@MainActor
class BlockManager: ObservableObject {
    static let shared = BlockManager()

    @Published private(set) var blockedUsernames: Set<String> = []
    @Published private(set) var blockedTopicIds: Set<Int> = []
    @Published private(set) var blockedNodeNames: Set<String> = []
    @Published private(set) var blockedNodeIds: Set<Int> = []
    private let storageKey = "app_blocked_usernames"
    private let topicStorageKey = "app_blocked_topic_ids"
    private let nodeStorageKey = "app_blocked_node_names"
    private let nodeIDStorageKey = "app_blocked_node_ids"

    private init() {
        if let saved = UserDefaults.standard.stringArray(forKey: storageKey) {
            blockedUsernames = Set(saved)
        }
        if let saved = UserDefaults.standard.array(forKey: topicStorageKey) as? [Int] {
            blockedTopicIds = Set(saved)
        }
        if let saved = UserDefaults.standard.stringArray(forKey: nodeStorageKey) {
            blockedNodeNames = Set(saved)
        }
        if let saved = UserDefaults.standard.array(forKey: nodeIDStorageKey) as? [Int] {
            blockedNodeIds = Set(saved)
        }
    }

    func block(_ username: String) {
        blockedUsernames.insert(username)
        UserDefaults.standard.set(Array(blockedUsernames), forKey: storageKey)
    }
    func unblock(_ username: String) {
        blockedUsernames.remove(username)
        UserDefaults.standard.set(Array(blockedUsernames), forKey: storageKey)
    }
    func isBlocked(_ username: String) -> Bool {
        blockedUsernames.contains(username)
    }

    func blockTopic(_ topicId: Int) {
        blockedTopicIds.insert(topicId)
        UserDefaults.standard.set(Array(blockedTopicIds), forKey: topicStorageKey)
    }

    func blockNode(_ nodeName: String) {
        blockedNodeNames.insert(nodeName)
        UserDefaults.standard.set(Array(blockedNodeNames), forKey: nodeStorageKey)
    }

    func blockNode(_ node: Node) {
        blockNode(node.name)
        if let id = node.id {
            blockedNodeIds.insert(id)
            UserDefaults.standard.set(Array(blockedNodeIds), forKey: nodeIDStorageKey)
        }
    }

    func unblockNode(_ nodeName: String) {
        blockedNodeNames.remove(nodeName)
        UserDefaults.standard.set(Array(blockedNodeNames), forKey: nodeStorageKey)
    }

    func unblockNode(_ node: Node) {
        unblockNode(node.name)
        if let id = node.id {
            blockedNodeIds.remove(id)
            UserDefaults.standard.set(Array(blockedNodeIds), forKey: nodeIDStorageKey)
        }
    }

    func isNodeBlocked(_ node: Node) -> Bool {
        blockedNodeNames.contains(node.name)
            || (node.id.map { blockedNodeIds.contains($0) } ?? false)
    }

    func isNodeBlocked(id: Int) -> Bool {
        blockedNodeIds.contains(id)
    }

    /// 话题本身、所属节点或作者被屏蔽时隐藏该话题。
    func isHidden(_ topic: Topic) -> Bool {
        if blockedTopicIds.contains(topic.id) { return true }
        if let node = topic.node {
            if blockedNodeNames.contains(node.name)
                || (node.id.map { blockedNodeIds.contains($0) } ?? false)
            {
                return true
            }
        }
        if let username = topic.member?.username {
            return blockedUsernames.contains(username)
        }
        return false
    }

    func visible(_ topics: [Topic]) -> [Topic] {
        topics.filter { !isHidden($0) }
    }
}
