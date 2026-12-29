import Foundation

extension Post {
    // Private commands, phone data and side conversations can never seed
    // context for another model just by opening a thread.
    var canStartThread: Bool {
        threadID == nil && partOfHistory && mail == nil && meeting == nil && !text.trimmed.isEmpty
    }
}

struct ThreadSummary: Identifiable, Equatable {
    let root: Post
    var id: UUID { root.id }
    var latest: Post?
    var replies: Int = 0
    var hasDraft: Bool = false

    var preview: String {
        if hasDraft { return "Draft" }
        if let latest {
            if latest.status == .streaming { return "Replying…" }
            if latest.text.isEmpty { return "Attachment" }
            return latest.text
        }
        return "Reply in thread"
    }
}

extension Room {
    // Only the originating room owns the thread. Mirrored copies keep
    // matching message IDs so the link back resolves to the right view.
    mutating func appendExchange(_ question: Post, _ reply: Post, in thread: UUID?, before pending: UUID? = nil)
    {
        var pair = [question, reply]
        for index in pair.indices { pair[index].threadID = thread }
        let position = pending.flatMap { id in posts.lastIndex { $0.id == id } } ?? posts.endIndex
        posts.insert(contentsOf: pair, at: position)
    }

    subscript(draftFor thread: UUID?) -> Draft {
        get {
            guard let thread else { return draft }
            return threadDrafts?[thread.uuidString] ?? Draft()
        }
        set {
            guard let thread else {
                draft = newValue
                return
            }
            guard post(thread)?.canStartThread == true else { return }
            if newValue == Draft() {
                threadDrafts?[thread.uuidString] = nil
                if threadDrafts?.isEmpty == true { threadDrafts = nil }
            } else {
                if threadDrafts == nil { threadDrafts = [:] }
                threadDrafts?[thread.uuidString] = newValue
            }
        }
    }

    /// A value snapshot for the conversation's editor. Never write this
    /// snapshot back in place of the whole room.
    func conversation(at thread: UUID?) -> Room? {
        guard let thread else { return self }
        guard let parent = post(thread), parent.canStartThread else { return nil }
        var slice = self
        slice.posts = [parent] + posts.filter { $0.threadID == thread }
        slice.draft = self[draftFor: thread]
        slice.threadDrafts = nil
        return slice
    }

    var threads: [UUID: ThreadSummary] {
        var summaries: [UUID: ThreadSummary] = [:]
        let roots = Set(posts.compactMap(\.threadID))
        guard !roots.isEmpty || threadDrafts != nil else { return [:] }
        for post in posts {
            if let root = post.threadID {
                guard summaries[root] != nil else { continue }
                summaries[root]?.latest = post
                summaries[root]?.replies += 1
            } else if (roots.contains(post.id) || threadDrafts?[post.id.uuidString] != nil)
                && post.canStartThread
            {
                summaries[post.id] = ThreadSummary(
                    root: post, hasDraft: threadDrafts?[post.id.uuidString] != nil)
            }
        }
        return summaries
    }

    var mainTranscript: Room {
        guard posts.contains(where: { $0.threadID != nil }) else { return self }
        var copy = self
        copy.posts = posts.filter { $0.threadID == nil }
        return copy
    }

    func contains(_ message: UUID?, in thread: UUID?) -> Bool {
        guard let message else { return true }
        guard let item = post(message) else { return false }
        return item.threadID == thread || item.id == thread
    }
}

extension Workshop {
    func conversation(_ id: UUID, at thread: UUID?) -> Room? {
        room(id)?.conversation(at: thread)
    }
}
