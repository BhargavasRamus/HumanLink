import Foundation

struct JournalSuggestionSource: Identifiable, Equatable {
    enum Kind: String { case conversation = "Conversation", text = "Text", journal = "Journal note" }
    var id = UUID().uuidString
    var title: String
    var text: String
    var kind: Kind
    var messages: [JournalSuggestionMessage] = []

    func excerpt(limit: Int) -> String {
        guard kind == .conversation, !messages.isEmpty else { return String(text.suffix(limit)) }
        var parts: [String] = []
        var remaining = limit
        for message in messages.reversed() {
            let prefix = "\(message.role): "
            let separator = parts.isEmpty ? 0 : 2
            let budget = remaining - prefix.count - separator
            guard budget > 0 else { break }
            let body = String(message.text.suffix(budget))
            parts.insert(prefix + body, at: 0)
            remaining -= prefix.count + body.count + separator
            if body.count < message.text.count { break }
        }
        return parts.joined(separator: "\n\n")
    }
}

struct JournalSuggestionMessage: Equatable {
    let role: String
    let text: String
}

struct JournalSuggestionEvidence: Equatable {
    let sourceID: String
    let quote: String
}

struct JournalSuggestionDraft: Identifiable {
    let id = UUID()
    var title: String
    var question: String
    var body: String
    var groupID: UUID?
    var reason: String
    var evidence: [JournalSuggestionEvidence] = []
    var isStarter = false

    func entry(sources: [JournalSuggestionSource], groups: [JournalGroup]) -> Entry {
        var entry = Entry()
        entry.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        entry.question = question.trimmingCharacters(in: .whitespacesAndNewlines)
        entry.bodyText = body.trimmingCharacters(in: .whitespacesAndNewlines)
        let references = evidence.compactMap { item -> String? in
            guard let source = sources.first(where: { $0.id == item.sourceID }) else { return nil }
            return "\(source.title) (\(source.kind.rawValue))\n“\(item.quote)”"
        }
        if !references.isEmpty { entry.bodyText += "\n\nSources\n" + references.joined(separator: "\n\n") }
        if !isStarter { entry.bodyText += "\n\nDrafted with AI; reviewed before adding to the journal." }
        entry.groupID = groups.contains(where: { $0.id == groupID }) ? groupID : nil
        return entry
    }
}

enum JournalSuggestions {
    static let maximumFileBytes = 50 * 1024 * 1024
    static let maximumSources = 12
    static let maximumContextCharacters = 36000
    static let maximumSourceCharacters = 6000
    static let maximumDrafts = 6

    enum Failure: LocalizedError {
        case problem(String)
        var errorDescription: String? { if case .problem(let text) = self { return text }; return nil }
    }

    // Every selected source gets an equal share. The screen previews these exact excerpts.
    static func context(_ sources: [JournalSuggestionSource]) throws -> [JournalSuggestionSource] {
        guard !sources.isEmpty, sources.count <= maximumSources,
              Set(sources.map(\.id)).count == sources.count else {
            throw Failure.problem("Choose between 1 and \(maximumSources) sources to find topics.")
        }
        let limit = min(maximumSourceCharacters, maximumContextCharacters / sources.count)
        return try sources.map { source in
            guard !source.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw Failure.problem("One of the selected sources has no readable text.")
            }
            var excerpt = source
            excerpt.title = String(source.title.prefix(200))
            excerpt.text = source.excerpt(limit: limit)
            excerpt.messages = [] // The request and validation share this exact prepared text.
            return excerpt
        }
    }

    static func read(_ url: URL) throws -> [JournalSuggestionSource] {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let data = try file.read(upToCount: maximumFileBytes + 1) ?? Data()
        return try imported(data, filename: url.lastPathComponent)
    }

    static func imported(_ data: Data, filename: String) throws -> [JournalSuggestionSource] {
        guard data.count <= maximumFileBytes else { throw Failure.problem("Choose a text or JSON file smaller than 50 MB. You can also paste individual conversations.") }
        if (filename as NSString).pathExtension.lowercased() != "json" {
            guard let text = String(data: data, encoding: .utf8), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw Failure.problem("This file has no readable UTF-8 text. Choose a TXT, Markdown or conversations.json file.")
            }
            return [JournalSuggestionSource(title: String(filename.prefix(200)), text: text, kind: .text)]
        }
        let value = try JSONSerialization.jsonObject(with: data)
        let conversations: [[String: Any]]
        if let array = value as? [[String: Any]] { conversations = array }
        else if let object = value as? [String: Any], object["mapping"] != nil { conversations = [object] }
        else { throw Failure.problem("Choose conversations.json from an extracted ChatGPT export, or paste a conversation as text.") }
        guard conversations.count <= 2000 else { throw Failure.problem("This export contains more than 2,000 conversations. Import a smaller export or paste the conversations you want to explore.") }
        let sources = try conversations.compactMap { conversation -> JournalSuggestionSource? in
            guard let mapping = conversation["mapping"] as? [String: [String: Any]], !mapping.isEmpty else { return nil }
            guard mapping.count <= 20000 else { throw Failure.problem("A conversation is too large to import. Paste the part you want to explore.") }
            // Follow the active branch; discarded alternatives must not become evidence.
            let fallback = mapping.keys.filter { (mapping[$0]?["children"] as? [String] ?? []).isEmpty }.sorted {
                let left = (mapping[$0]?["message"] as? [String: Any])?["create_time"] as? Double ?? 0
                let right = (mapping[$1]?["message"] as? [String: Any])?["create_time"] as? Double ?? 0
                return left == right ? $0 < $1 : left < right
            }.last
            var cursor = conversation["current_node"] as? String ?? fallback
            var visited = Set<String>(), messages: [JournalSuggestionMessage] = []
            while let id = cursor {
                guard visited.insert(id).inserted, let node = mapping[id] else {
                    throw Failure.problem("A conversation has a broken message history. Paste its text instead.")
                }
                if let message = node["message"] as? [String: Any],
                   (message["metadata"] as? [String: Any])?["is_visually_hidden_from_conversation"] as? Bool != true,
                   message["channel"] as? String != "analysis",
                   message["recipient"] as? String == nil || message["recipient"] as? String == "all",
                   let role = (message["author"] as? [String: Any])?["role"] as? String,
                   role == "user" || role == "assistant",
                   let parts = (message["content"] as? [String: Any])?["parts"] as? [Any] {
                    let text = parts.compactMap { $0 as? String }.joined(separator: "\n")
                    if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        messages.append(JournalSuggestionMessage(role: role == "user" ? "User" : "Assistant", text: text))
                    }
                }
                cursor = node["parent"] as? String
            }
            guard !messages.isEmpty else { return nil }
            let title = JournalThread.oneLine(conversation["title"] as? String ?? "Imported conversation")
            return JournalSuggestionSource(title: String((title.isEmpty ? "Imported conversation" : title).prefix(200)),
                                           text: messages.reversed().map { "\($0.role): \($0.text)" }.joined(separator: "\n\n"),
                                           kind: .conversation, messages: Array(messages.reversed()))
        }
        guard !sources.isEmpty else { throw Failure.problem("No conversation text was found. Choose conversations.json from an extracted ChatGPT export, or paste text.") }
        return sources
    }

    static func parse(_ text: String, sources: [JournalSuggestionSource], groups: [JournalGroup]) throws -> [JournalSuggestionDraft] {
        func invalid() -> Failure { .problem("ChatGPT returned suggestions that could not be verified. Your journal is unchanged. Try again with fewer sources.") }
        guard text.utf8.count <= 32768, let data = text.data(using: .utf8),
              let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let drafts = object["suggestions"] as? [[String: Any]], drafts.count <= maximumDrafts else { throw invalid() }
        var titles = Set<String>()
        return try drafts.map { item in
            func field(_ key: String, maximum: Int) throws -> String {
                guard let raw = item[key] as? String else { throw invalid() }
                let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !clean.isEmpty, clean.count <= maximum else { throw invalid() }
                return clean
            }
            let title = JournalThread.oneLine(try field("title", maximum: 120))
            guard titles.insert(title.lowercased()).inserted else { throw invalid() }
            let question = JournalThread.oneLine(try field("question", maximum: 400))
            let body = try field("body", maximum: 4000)
            let reason = try field("reason", maximum: 400)
            guard let rawGroup = item["group_id"], rawGroup is NSNull || rawGroup is String else { throw invalid() }
            var groupID: UUID?
            if let rawID = rawGroup as? String {
                guard let id = UUID(uuidString: rawID), groups.contains(where: { $0.id == id }) else { throw invalid() }
                groupID = id
            }
            guard let rawEvidence = item["evidence"] as? [[String: Any]], (1...3).contains(rawEvidence.count) else { throw invalid() }
            var seen = Set<String>()
            let evidence = try rawEvidence.map { reference -> JournalSuggestionEvidence in
                guard let sourceID = reference["source_id"] as? String, seen.insert(sourceID).inserted,
                      let source = sources.first(where: { $0.id == sourceID }),
                      let quote = reference["quote"] as? String, (10...240).contains(quote.count),
                      !quote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      source.text.contains(quote) else { throw invalid() }
                return JournalSuggestionEvidence(sourceID: sourceID, quote: quote)
            }
            return JournalSuggestionDraft(title: title, question: question, body: body, groupID: groupID, reason: reason, evidence: evidence)
        }
    }

    static let starters: [JournalSuggestionDraft] = {
        [
            JournalSuggestionDraft(title: "An idea I keep returning to", question: "What keeps drawing my attention, and why?",
                body: "An idea on my mind:\n\nWhat first sparked it:\n\nWhat I want to explore next:", reason: "Follow a recurring curiosity.", isStarter: true),
            JournalSuggestionDraft(title: "A decision taking shape", question: "What do I know, and what would help me decide?",
                body: "The decision:\n\nOptions I am considering:\n\nWhat matters to me:\n\nWhat I still need to learn:", reason: "Make room for the choices ahead.", isStarter: true),
            JournalSuggestionDraft(title: "Something I learned", question: "What changed my understanding today?",
                body: "What I learned:\n\nWhere it came from:\n\nHow it connects to my life:\n\nA question to follow:", reason: "Keep an insight from a book, conversation or ordinary day.", isStarter: true),
            JournalSuggestionDraft(title: "A small step forward", question: "What could I try next?",
                body: "Something I want to move forward:\n\nOne small experiment:\n\nWhat I will pay attention to:\n\nWhen I want to reflect again:", reason: "Turn an intention into an experiment.", isStarter: true)
        ]
    }()
}

@MainActor extension Journal {
    @discardableResult func addSuggestion(_ draft: JournalSuggestionDraft, sources: [JournalSuggestionSource]) -> UUID? {
        guard isReady, !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              draft.title.count <= 120, draft.question.count <= 400, draft.body.count <= 4000 else { return nil }
        flushPendingChanges()
        let entry = draft.entry(sources: sources, groups: groups)
        entries.append(entry)
        save()
        return entry.id
    }
}
