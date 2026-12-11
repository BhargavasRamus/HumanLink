import AppKit
import SwiftUI
import CryptoKit

@main struct JournalProductionChecks {
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("HumanTrail-production-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let keys = ProductionKeys()
        let journal = Journal(directory: root, keys: keys)
        precondition(journal.isReady && journal.issue == nil)
        var river = Entry(); river.title = "Riverbank observations"; river.question = "How does the river shape traditions?"
        river.bodyText = "A café beside the river keeps a record of every flood."
        var rain = Entry(); rain.title = "Rainfall records"; rain.question = "When does the river rise?"
        var festival = Entry(); festival.title = "The annual river festival"; festival.question = "Why do people gather after the rains?"
        journal.entries = [river, rain, festival]
        journal.save()
        let groupID = journal.addGroup("  River\n traditions  ")!
        journal.entries[0].groupID = groupID
        journal.save()
        precondition(journal.groups[0].name == "River traditions")
        precondition(journal.addGroup("RIVER TRADITIONS") == groupID && journal.groups.count == 1)
        precondition(journal.addGroup(String(repeating: "x", count: 81)) == nil)
        precondition(!journal.renameGroup(groupID, to: " \n "))
        let otherGroup = journal.addGroup("Weather")!
        precondition(!journal.renameGroup(otherGroup, to: "river traditions"))
        precondition(journal.renameGroup(otherGroup, to: "  Seasonal\t weather "))
        precondition(journal.groups[1].name == "Seasonal weather")
        precondition(JournalSearch.matches(journal.entries[0], query: "CAFE traditions", groups: journal.groups))
        precondition(JournalSearch.matches(journal.entries[0], query: "  \n ", groups: journal.groups))
        precondition(!JournalSearch.matches(journal.entries[0], query: "mountain", groups: journal.groups))
        precondition(JournalScope.group(groupID).includes(journal.entries[0]))
        precondition(!JournalScope.ungrouped.includes(journal.entries[0]) && JournalScope.ungrouped.includes(rain))

        let binding = journal.binding(for: river.id)!
        journal.entries.reverse()
        binding.wrappedValue.question = "What has changed since the last flood?"
        precondition(journal.entries.first { $0.id == river.id }?.question == "What has changed since the last flood?")
        precondition(journal.entries.first { $0.id == rain.id }?.question == rain.question,
                     "A reordered archive must not send an editor change to another note")
        journal.save()

        let location = root.appendingPathComponent("journal.vault")
        let before = try Data(contentsOf: location)
        binding.wrappedValue.bodyText = "First unsaved change"
        journal.scheduleSave()
        binding.wrappedValue.bodyText = "The latest edit survives the debounce."
        journal.scheduleSave()
        let immediatelyAfterTyping = try Data(contentsOf: location)
        precondition(journal.hasPendingSave && immediatelyAfterTyping == before,
                     "Typing must not synchronously rewrite the vault")
        try await Task.sleep(for: .milliseconds(650))
        precondition(!journal.hasPendingSave && journal.issue == nil)
        let restored = Journal(directory: root, keys: keys)
        precondition(restored.entries.first { $0.id == river.id }?.bodyText == "The latest edit survives the debounce.")
        binding.wrappedValue.bodyText = "Flush this edit before leaving the note."
        journal.scheduleSave()
        journal.flushPendingChanges()
        precondition(!journal.hasPendingSave)
        precondition(Journal(directory: root, keys: keys).entries.first { $0.id == river.id }?.bodyText == "Flush this edit before leaving the note.")

        keys.locked = true
        binding.wrappedValue.bodyText = "Keep this change in memory while locked."
        journal.save()
        precondition(journal.hasPendingSave && journal.issue != nil)
        let encrypted = try Data(contentsOf: location)
        let locked = Journal(directory: root, keys: keys)
        precondition(!locked.isReady && locked.issue != nil)
        locked.save()
        let stillEncrypted = try Data(contentsOf: location)
        precondition(stillEncrypted == encrypted)
        keys.locked = false
        locked.retryOpening()
        precondition(locked.isReady && locked.issue == nil)
        journal.flushPendingChanges()
        precondition(journal.issue == nil && !journal.hasPendingSave)
        precondition(Journal(directory: root, keys: keys).entries.first { $0.id == river.id }?.bodyText == "Keep this change in memory while locked.")
        try checkCredentials(root: root.appendingPathComponent("Credentials"))
        try checkCallbacks()

        if let index = CommandLine.arguments.firstIndex(of: "--render"), CommandLine.arguments.count > index + 1 {
            let output = URL(fileURLWithPath: CommandLine.arguments[index + 1])
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
            NSApplication.shared.appearance = NSAppearance(named: .aqua)
            let connection = ChatGPTConnection(credentials: ProductionCredentials(), legacyURL: nil)
            journal.addManualThread(sourceID: river.id, targetID: festival.id, explanation: "Shared river traditions and seasonal gatherings.")
            journal.addAIThreads(sourceID: river.id, suggestions: [AIThreadSuggestion(targetID: rain.id, explanation: "Rainfall records explain the seasonal changes at the riverbank.")])
            try render(JournalView(journal: journal, chatGPT: connection), size: CGSize(width: 1100, height: 800), to: output.appendingPathComponent("journal-library.png"))
            try render(JournalHome(entries: journal.entries, threads: journal.threads, scope: .all, groups: journal.groups,
                                   theme: .fieldJournal, newNote: {}, openNote: { _ in }, showThreads: {}, deleteNote: { _ in }),
                       size: CGSize(width: 390, height: 800), to: output.appendingPathComponent("journal-home-compact.png"))
            try render(JournalHome(entries: journal.entries, threads: journal.threads, scope: .all, groups: journal.groups,
                                   theme: .expeditionDesk, newNote: {}, openNote: { _ in }, showThreads: {}, deleteNote: { _ in }),
                       size: CGSize(width: 390, height: 800), to: output.appendingPathComponent("journal-home-expedition.png"))
            try render(ThreadBoard(journal: journal, chatGPT: connection, automaticGrouping: .constant(false),
                                   theme: .fieldJournal, initialEntryID: river.id, openEntry: { _ in }),
                       size: CGSize(width: 1100, height: 800), to: output.appendingPathComponent("journal-threads.png"))
            try render(JournalGroupManager(journal: journal), size: CGSize(width: 520, height: 600), to: output.appendingPathComponent("journal-groups.png"))
            try render(ChatGPTSettings(connection: connection, automatic: .constant(false)), size: CGSize(width: 520, height: 720), to: output.appendingPathComponent("journal-chatgpt.png"))
            if let entry = journal.binding(for: river.id) {
                entry.wrappedValue.bodyText = "Morning by the river\nThe water is quieter today. A narrow path follows the bank, shaded by the old trees.\nWhat changes when we slow down enough to notice?"
                entry.wrappedValue.bodyParagraphStyles = [.title, .body, .quote]
                let editor = EntryView(entry: entry, writing: .constant(InkAppearance()), groups: journal.groups,
                                       theme: .fieldJournal, save: journal.scheduleSave, newNote: {}, organize: {}, grouping: false, deleteNote: {})
                try render(editor, size: CGSize(width: 820, height: 880), to: output.appendingPathComponent("journal-editor.png"))
                try render(editor, size: CGSize(width: 390, height: 800), to: output.appendingPathComponent("journal-editor-compact.png"))
                let writing = EntryView(entry: entry, writing: .constant(InkAppearance()), groups: journal.groups,
                                        theme: .fieldJournal, save: journal.scheduleSave, newNote: {}, organize: {}, grouping: false,
                                        deleteNote: {}, initialInputMode: .write)
                try render(writing, size: CGSize(width: 390, height: 800), to: output.appendingPathComponent("journal-writing-compact.png"))
                try render(writing, size: CGSize(width: 320, height: 700), to: output.appendingPathComponent("journal-writing-small.png"))
                let typing = EntryView(entry: entry, writing: .constant(InkAppearance()), groups: journal.groups,
                                       theme: .fieldJournal, save: journal.scheduleSave, newNote: {}, organize: {}, grouping: false,
                                       deleteNote: {}, initialInputMode: .type)
                try render(typing, size: CGSize(width: 820, height: 880), to: output.appendingPathComponent("journal-typing.png"))
                try render(typing, size: CGSize(width: 320, height: 700), to: output.appendingPathComponent("journal-typing-small.png"))
                try render(editor, size: CGSize(width: 320, height: 700), to: output.appendingPathComponent("journal-reading-small.png"))
                let expedition = EntryView(entry: entry, writing: .constant(InkAppearance()), groups: journal.groups,
                                           theme: .expeditionDesk, save: journal.scheduleSave, newNote: {}, organize: {}, grouping: false, deleteNote: {})
                try render(expedition, size: CGSize(width: 820, height: 880), to: output.appendingPathComponent("journal-editor-expedition.png"))
                let blank = EntryView(entry: .constant(Entry()), writing: .constant(InkAppearance()), groups: journal.groups,
                                      theme: .fieldJournal, save: {}, newNote: {}, organize: {}, grouping: false, deleteNote: {})
                try render(blank, size: CGSize(width: 390, height: 800), to: output.appendingPathComponent("journal-editor-blank.png"))
            }
        }
        print("Passed: local search, group validation, stable note bindings, debounced saves, flush/retry, locked-store recovery, secure credential migration and callback validation.")
    }

    @MainActor static func checkCredentials(root: URL) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let legacy = root.appendingPathComponent("connection.json")
        let fixture: [String: Any] = ["hostID": "fixture-host", "selectedID": "fixture-client", "registrations": [[
            "clientID": "fixture-client", "subject": "fixture-user", "email": "fixture@example.invalid",
            "tokens": ["accessToken": "fixture-access", "refreshToken": "fixture-refresh", "idToken": "fixture-identity",
                       "expiresAt": Date().addingTimeInterval(3600).timeIntervalSinceReferenceDate,
                       "scopes": ["chatgpt.tokens.use.direct"]]
        ]]]
        let data = try JSONSerialization.data(withJSONObject: fixture)
        try data.write(to: legacy)
        let credentials = ProductionCredentials()
        credentials.failWrites = true
        let failed = ChatGPTConnection(credentials: credentials, legacyURL: legacy)
        precondition(!failed.ready && failed.issue != nil && FileManager.default.fileExists(atPath: legacy.path))
        let preserved = try Data(contentsOf: legacy)
        precondition(preserved == data, "A failed migration must retain the existing connection")
        credentials.failWrites = false
        failed.reloadCredentials()
        precondition(failed.ready && failed.issue == nil && credentials.value == data)
        precondition(!FileManager.default.fileExists(atPath: legacy.path))
        let reloaded = ChatGPTConnection(credentials: credentials, legacyURL: legacy)
        precondition(reloaded.ready && reloaded.accountLabel.contains("fixture@example.invalid"))

        try data.write(to: legacy)
        let corrupt = ProductionCredentials(); corrupt.value = Data("invalid secure archive".utf8)
        let invalid = ChatGPTConnection(credentials: corrupt, legacyURL: legacy)
        precondition(!invalid.ready && invalid.issue != nil && FileManager.default.fileExists(atPath: legacy.path),
                     "Unreadable Keychain data must not be replaced with a new registration")
        precondition(corrupt.value == Data("invalid secure archive".utf8))
        let mismatch = ProductionCredentials(); mismatch.corruptWrites = true
        let unverified = ChatGPTConnection(credentials: mismatch, legacyURL: legacy)
        precondition(!unverified.ready && FileManager.default.fileExists(atPath: legacy.path),
                     "The legacy connection must remain until Keychain read-back verifies it")
    }

    @MainActor static func checkCallbacks() throws {
        let valid = try ChatGPTConnection.callbackValues(URL(string: "http://127.0.0.1:12345/auth/callback?state=fixture&code=example")!)
        precondition(valid["state"] == "fixture" && valid["code"] == "example")
        for raw in ["http://127.0.0.1/auth/callback?state=one&state=two", "https://example.invalid/auth/callback?state=fixture",
                    "http://127.0.0.1/wrong?state=fixture", "http://127.0.0.1/auth/callback?code=one&code=two"] {
            do { _ = try ChatGPTConnection.callbackValues(URL(string: raw)!); preconditionFailure("Invalid callback must be rejected") } catch {}
        }
    }

    @MainActor static func render<V: View>(_ content: V, size: CGSize, to output: URL) throws {
        let view = NSHostingView(rootView: content.font(TrailTypography.body).frame(width: size.width, height: size.height))
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view
        window.orderFront(nil)
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        view.layoutSubtreeIfNeeded()
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds),
              let _ = bitmap.bitmapData else { throw CocoaError(.fileReadUnknown) }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])!.write(to: output)
        window.orderOut(nil)
    }
}

private final class ProductionKeys: JournalKeyStore {
    var locked = false
    var values: [String: SymmetricKey] = [:]
    func key(id: String, synchronizable: Bool, create: Bool) throws -> SymmetricKey {
        if locked { throw JournalStorageError.problem("Fixture Keychain is locked") }
        let name = "\(synchronizable):\(id)"
        if let key = values[name] { return key }
        guard create else { throw JournalStorageError.problem("Missing fixture key") }
        let key = SymmetricKey(size: .bits256); values[name] = key; return key
    }
}

private final class ProductionCredentials: ConnectionCredentialStore {
    var value: Data?
    var failWrites = false
    var corruptWrites = false
    func read() throws -> Data? { value }
    func write(_ data: Data) throws {
        if failWrites { throw CredentialStoreError.problem("Fixture secure storage is unavailable") }
        value = corruptWrites ? Data("unverified".utf8) : data
    }
}
