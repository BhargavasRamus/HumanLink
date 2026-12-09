import AppKit
import CryptoKit
import SwiftUI

@main struct JournalSuggestionChecks {
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        try checkImports()
        let source = JournalSuggestionSource(title: "A conversation about learning", text: "User: I want to learn to sketch the trees along the river.\n\nAssistant: Try a five-minute study each morning.", kind: .conversation)
        let group = JournalGroup(name: "Learning")
        let item: [String: Any] = ["title": "Learning to notice trees", "question": "What would a daily sketch help me notice?",
            "body": "I want to learn to sketch the trees along the river. A short daily study is one idea to try.\n\nWhat would I like to notice first?",
            "reason": "An intention worth returning to.", "group_id": group.id.uuidString,
            "evidence": [["source_id": source.id, "quote": "I want to learn to sketch the trees along the river."]]]
        func response(_ items: [[String: Any]]) throws -> String {
            String(decoding: try JSONSerialization.data(withJSONObject: ["suggestions": items]), as: UTF8.self)
        }
        let drafts = try JournalSuggestions.parse(response([item]), sources: [source], groups: [group])
        precondition(drafts.count == 1 && drafts[0].groupID == group.id)
        let empty = try JournalSuggestions.parse(response([]), sources: [source], groups: [])
        precondition(empty.isEmpty)
        var badCases: [[[String: Any]]] = [Array(repeating: item, count: 7), [item, item]]
        for (key, value) in [("title", "" as Any), ("body", String(repeating: "x", count: 4001)),
            ("group_id", UUID().uuidString), ("evidence", []),
            ("evidence", [["source_id": "invented", "quote": "A made-up citation"]]),
            ("evidence", [["source_id": source.id, "quote": "A quote that never appeared"]])] {
            var invalid = item; invalid[key] = value; badCases.append([item, invalid])
        }
        for invalid in badCases {
            try rejects { _ = try JournalSuggestions.parse(response(invalid), sources: [source], groups: [group]) }
        }
        let many = (0..<12).map { JournalSuggestionSource(title: "Source \($0)", text: String(repeating: "x", count: 8000) + "LATEST", kind: .text) }
        let context = try JournalSuggestions.context(many)
        precondition(context.reduce(0) { $0 + $1.text.count } == JournalSuggestions.maximumContextCharacters)
        precondition(context.allSatisfy { $0.text.hasSuffix("LATEST") && $0.text.count == 3000 })
        let longAssistant = JournalSuggestionSource(title: "Long response", text: "full text", kind: .conversation,
            messages: [JournalSuggestionMessage(role: "User", text: "A question"),
                       JournalSuggestionMessage(role: "Assistant", text: String(repeating: "Advice ", count: 1000))])
        let attributed = try JournalSuggestions.context([longAssistant])[0]
        precondition(attributed.text.hasPrefix("Assistant: ") && attributed.text.count == 6000,
                     "Truncation must preserve who said the remaining words")
        try rejects { _ = try JournalSuggestions.context([]) }
        try rejects { _ = try JournalSuggestions.context(many + [source]) }
        try rejects { _ = try JournalSuggestions.context([source, source]) }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("HumanTrail-suggestion-checks-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let keys = SuggestionKeys()
        let journal = Journal(directory: root, keys: keys)
        journal.groups = [group]; journal.save()
        let initial = journal.entries.count
        let session = JournalSuggestionSession(sources: [source]); session.selectedIDs = [source.id]
        precondition(journal.entries.count == initial, "Choosing material must never add journal entries")
        session.generate { _ in drafts }
        for _ in 0..<100 where session.generating { try await Task.sleep(for: .milliseconds(10)) }
        precondition(session.drafts.count == 1 && journal.entries.count == initial, "Generation is review-only")
        let id = session.add(session.drafts[0], to: journal)!
        precondition(session.add(drafts[0], to: journal) == id && journal.entries.count == initial + 1,
                     "Repeated confirmation must not duplicate an entry")
        let restored = Journal(directory: root, keys: keys)
        let saved = restored.entries.first { $0.id == id }!
        precondition(saved.title == drafts[0].title && saved.question == drafts[0].question && saved.groupID == group.id)
        precondition(saved.bodyText.contains("Sources\n") && saved.bodyText.contains(source.title) && saved.bodyText.contains(drafts[0].evidence[0].quote))
        let ciphertext = try Data(contentsOf: root.appendingPathComponent("journal.vault"))
        precondition(ciphertext.range(of: Data(saved.title.utf8)) == nil, "Added drafts use the encrypted vault")
        let retrySession = JournalSuggestionSession(sources: [source])
        var retryDraft = drafts[0]; retryDraft.title = "Keep this draft through a save failure"
        keys.locked = true
        let retryID = retrySession.add(retryDraft, to: journal)!
        precondition(journal.hasPendingSave && journal.issue != nil)
        precondition(retrySession.add(retryDraft, to: journal) == retryID && journal.entries.count == initial + 2)
        keys.locked = false; journal.save()
        precondition(!journal.hasPendingSave && Journal(directory: root, keys: keys).entries.contains { $0.id == retryID })
        var orphan = drafts[0]; orphan.groupID = UUID()
        precondition(orphan.entry(sources: [source], groups: []).groupID == nil, "A removed group cannot leave a dangling assignment")
        let starter = JournalSuggestions.starters[0]
        let prompt = starter.entry(sources: [], groups: [])
        precondition(!prompt.bodyText.contains("Drafted with AI") && prompt.bodyText.contains("What I want to explore"))
        // Simulate a transport ignoring cancellation; stale results must still be discarded.
        let cancelled = JournalSuggestionSession(sources: [source]); cancelled.selectedIDs = [source.id]
        cancelled.generate { _ in
            try? await Task.sleep(for: .milliseconds(50))
            return drafts
        }
        cancelled.cancel()
        try await Task.sleep(for: .milliseconds(100))
        precondition(!cancelled.generating && cancelled.drafts.isEmpty && journal.entries.count == initial + 2)
        let failure = JournalSuggestionSession(sources: [source]); failure.selectedIDs = [source.id]
        failure.generate { _ in throw JournalSuggestions.Failure.problem("Fixture network failure") }
        for _ in 0..<100 where failure.generating { try await Task.sleep(for: .milliseconds(10)) }
        precondition(failure.issue == "Fixture network failure" && failure.drafts.isEmpty)
        let deduplicated = JournalSuggestionSession(sources: [source]); deduplicated.append([source, source], select: true)
        precondition(deduplicated.sources.count == 1)
        if let index = CommandLine.arguments.firstIndex(of: "--render"), CommandLine.arguments.count > index + 1 {
            let output = URL(fileURLWithPath: CommandLine.arguments[index + 1])
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
            NSApplication.shared.appearance = NSAppearance(named: .aqua)
            let connection = ChatGPTConnection(credentials: SuggestionCredentials(), legacyURL: nil)
            try render(JournalSuggestionScreen(journal: journal, connection: connection, automaticGrouping: .constant(false), theme: .fieldJournal,
                session: JournalSuggestionSession(sources: [source]), openEntry: { _ in }), size: CGSize(width: 680, height: 1040), to: output.appendingPathComponent("suggestions.png"))
            try render(SuggestionDraftReview(draft: drafts[0], sources: [source], groups: [group], theme: .fieldJournal, add: { _ in true }),
                size: CGSize(width: 680, height: 800), to: output.appendingPathComponent("suggestion-review.png"))
            try render(JournalHome(entries: [], threads: [], scope: .all, groups: [], theme: .fieldJournal,
                newNote: {}, openNote: { _ in }, showThreads: {}, deleteNote: { _ in }, showSuggestions: {}),
                size: CGSize(width: 390, height: 800), to: output.appendingPathComponent("suggestion-home-compact.png"))
        }
        print("Passed: active-branch conversation imports, text imports, bounded source context, evidence and group validation, review-only generation, encrypted draft saving, duplicate prevention, offline prompts, cancellation and request failures.")
    }

    static func checkImports() throws {
        func message(_ role: String, _ text: String) -> [String: Any] {
            ["author": ["role": role], "content": ["parts": [text, ["image_asset_pointer": "excluded"]]]]
        }
        let mapping: [String: Any] = [
            "root": ["parent": NSNull(), "children": ["user"], "message": message("system", "Hidden system instructions")],
            "user": ["parent": "root", "children": ["old", "active"], "message": message("user", "I want to learn to sketch trees.")],
            "old": ["parent": "user", "children": [], "message": message("assistant", "Discarded alternative")],
            "active": ["parent": "user", "children": [], "message": message("assistant", "Try a five-minute study.")]
        ]
        let conversation: [String: Any] = ["title": "Learning to sketch", "current_node": "active", "mapping": mapping]
        let data = try JSONSerialization.data(withJSONObject: [conversation])
        let imported = try JournalSuggestions.imported(data, filename: "conversations.json")
        precondition(imported.count == 1 && imported[0].text.hasPrefix("User: I want"))
        precondition(imported[0].text.contains("Assistant: Try") && !imported[0].text.contains("Discarded") && !imported[0].text.contains("Hidden"))
        let single = try JournalSuggestions.imported(JSONSerialization.data(withJSONObject: conversation), filename: "conversation.json")
        precondition(single[0].text == imported[0].text)
        let text = try JournalSuggestions.imported(Data("Notes from a book\nA question to keep.".utf8), filename: "reading.md")
        precondition(text[0].kind == .text && text[0].text.contains("A question"))
        try rejects { _ = try JournalSuggestions.imported(Data(" ".utf8), filename: "empty.txt") }
        try rejects { _ = try JournalSuggestions.imported(Data("{}".utf8), filename: "wrong.json") }
        var cycle = conversation; cycle["mapping"] = ["active": ["parent": "active", "children": [], "message": message("user", "Never follow a cycle.")]]
        try rejects { _ = try JournalSuggestions.imported(JSONSerialization.data(withJSONObject: [cycle]), filename: "conversations.json") }
        try rejects { _ = try JournalSuggestions.imported(Data(repeating: 0, count: JournalSuggestions.maximumFileBytes + 1), filename: "large.txt") }
    }

    static func rejects(_ operation: () throws -> Void) throws {
        do { try operation(); preconditionFailure("Invalid input must be rejected") } catch {}
    }

    @MainActor static func render<V: View>(_ content: V, size: CGSize, to output: URL) throws {
        let view = NSHostingView(rootView: content.font(TrailTypography.body).frame(width: size.width, height: size.height))
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view; window.orderFront(nil)
        RunLoop.current.run(until: Date().addingTimeInterval(0.4)); view.layoutSubtreeIfNeeded()
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw CocoaError(.fileReadUnknown) }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])!.write(to: output)
        window.orderOut(nil)
    }
}

private final class SuggestionKeys: JournalKeyStore {
    var locked = false
    var values: [String: SymmetricKey] = [:]
    func key(id: String, synchronizable: Bool, create: Bool) throws -> SymmetricKey {
        if locked { throw JournalStorageError.problem("Fixture Keychain is locked") }
        if let value = values[id] { return value }
        guard create else { throw JournalStorageError.problem("Missing fixture key") }
        let key = SymmetricKey(size: .bits256); values[id] = key; return key
    }
}
private final class SuggestionCredentials: ConnectionCredentialStore {
    func read() throws -> Data? { nil }
    func write(_ data: Data) throws {}
}
