import AppKit
import CryptoKit
import SwiftUI

// Compile with -D EXPORT_CHECK and the app's Swift source files.
@main struct JournalThreadChecks {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("humantrail-thread-checks-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }
        let keys = ThreadCheckKeys()
        let journal = Journal(directory: directory, keys: keys)
        precondition(journal.issue == nil)
        var source = Entry(); source.title = "Riverbank observations"; source.question = "How does the river shape local traditions?"
        var second = Entry(); second.title = "The annual river festival"; second.question = "Why is the festival held after the rains?"
        var third = Entry(); third.title = "Rainfall records"; third.question = "When does the river rise each year?"
        var fourth = Entry(); fourth.title = "Oral histories"; fourth.question = "How do families remember the floods?"
        journal.entries = [source, second, third, fourth]
        journal.save()

        let manualID = journal.addManualThread(sourceID: source.id, targetID: second.id,
                                               explanation: "  Both describe\n traditions along the river.  ")!
        precondition(journal.threads[0].status == .manual && !journal.threads[0].status.isSuggested)
        precondition(journal.threads[0].explanation == "Both describe traditions along the river.")
        precondition(journal.threads[0].otherEntryID(from: second.id) == source.id)
        precondition(journal.addManualThread(sourceID: source.id, targetID: source.id, explanation: "Self") == nil)
        precondition(journal.addManualThread(sourceID: source.id, targetID: UUID(), explanation: "Missing") == nil)
        precondition(journal.addManualThread(sourceID: source.id, targetID: third.id, explanation: " \n\t ") == nil)
        precondition(journal.addManualThread(sourceID: source.id, targetID: third.id,
                                             explanation: String(repeating: "x", count: 141)) == nil)

        let suggestion = AIThreadSuggestion(targetID: third.id, explanation: "Rainfall explains the changing waterline.")
        precondition(journal.addAIThreads(sourceID: source.id, suggestions: [suggestion]) == 1)
        let pending = journal.threads[1]
        precondition(pending.status == .aiRecommended && pending.status.isSuggested)
        precondition(journal.addAIThreads(sourceID: third.id, suggestions: [
            AIThreadSuggestion(targetID: source.id, explanation: "Duplicate in reverse.")]) == 0)
        precondition(journal.addAIThreads(sourceID: source.id, suggestions: [
            AIThreadSuggestion(targetID: second.id, explanation: "Do not replace the manual connection.")]) == 0)
        precondition(journal.threads[0].id == manualID && journal.threads[0].status == .manual)

        let pendingReload = Journal(directory: directory, keys: keys)
        precondition(pendingReload.threads[1].id == pending.id && pendingReload.threads[1].status == .aiRecommended,
                     "Yellow recommendations must survive relaunch before approval")
        journal.approveThread(pending.id)
        precondition(journal.threads[1].id == pending.id && journal.threads[1].status == .aiApproved)
        precondition(journal.threads[1].explanation == pending.explanation && !journal.threads[1].status.isSuggested,
                     "Approval must change the same thread to red without losing its explanation")
        precondition(journal.addAIThreads(sourceID: source.id, suggestions: [suggestion]) == 0)
        precondition(journal.threads[1].status == .aiApproved, "AI must never downgrade an approved connection")
        journal.approveThread(manualID)
        precondition(journal.threads[0].status == .manual)

        precondition(journal.editThread(manualID, explanation: "Shared\t river traditions."))
        precondition(journal.threads[0].explanation == "Shared river traditions.")
        precondition(!journal.editThread(manualID, explanation: "  "))
        precondition(!journal.editThread(manualID, explanation: String(repeating: "x", count: 141)))
        journal.addAIThreads(sourceID: source.id, suggestions: [
            AIThreadSuggestion(targetID: fourth.id, explanation: "Both record memories of the river.")])
        let fourthID = journal.threads[2].id
        precondition(journal.editThread(fourthID, explanation: "Shared memories of seasonal floods."))
        precondition(journal.threads[2].status == .aiRecommended, "Editing an explanation does not approve a suggestion")
        precondition(journal.addManualThread(sourceID: fourth.id, targetID: source.id,
                                             explanation: "Both preserve the history of seasonal floods.") == fourthID)
        precondition(journal.threads[2].status == .manual && journal.threads.count == 3,
                     "Manual confirmation must reuse the existing pair and turn it red")

        let reloaded = Journal(directory: directory, keys: keys)
        precondition(reloaded.issue == nil && reloaded.threads.map(\.id) == journal.threads.map(\.id))
        precondition(reloaded.threads.map(\.status) == [.manual, .aiApproved, .manual])
        precondition(reloaded.threads.map(\.explanation) == journal.threads.map(\.explanation))
        reloaded.removeThread(fourthID)
        precondition(Journal(directory: directory, keys: keys).threads.count == 2, "Dismissal/removal must persist")

        try checkArchiveMigration(entries: [source, second])
        try checkAIValidation(source: source, target: third)
        if let index = CommandLine.arguments.firstIndex(of: "--render"), CommandLine.arguments.count > index + 1 {
            let output = URL(fileURLWithPath: CommandLine.arguments[index + 1], isDirectory: true)
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
            journal.addAIThreads(sourceID: second.id, suggestions: [
                AIThreadSuggestion(targetID: third.id, explanation: "The festival follows the seasonal rise in water.")])
            try render(journal: journal, focusedID: second.id, width: 1120, output: output.appendingPathComponent("red-threads-wide.png"))
            try render(journal: journal, focusedID: second.id, width: 390, output: output.appendingPathComponent("red-threads-compact.png"))
        }
        print("Passed: manual/red links, pending/yellow links, approval transitions, explanations, pair deduplication, encrypted persistence, legacy migration and AI validation.")
    }

    @MainActor static func checkArchiveMigration(entries: [Entry]) throws {
        var legacy = try JSONSerialization.jsonObject(with: JSONEncoder().encode(JournalArchive(entries: entries, groups: []))) as! [String: Any]
        legacy.removeValue(forKey: "threads")
        let legacyArchive = try JournalArchive.load(JSONSerialization.data(withJSONObject: legacy))
        let legacyList = try JournalArchive.load(JSONEncoder().encode(entries))
        precondition(legacyArchive.threads.isEmpty && legacyList.threads.isEmpty)
        let pending = JournalThread(sourceID: entries[0].id, targetID: entries[1].id, explanation: "Shared topic.", status: .aiRecommended)
        let confirmed = JournalThread(sourceID: entries[1].id, targetID: entries[0].id, explanation: "Verified shared topic.", status: .manual)
        let broken = JournalThread(sourceID: entries[0].id, targetID: UUID(), explanation: "Missing note.", status: .manual)
        let selfLink = JournalThread(sourceID: entries[0].id, targetID: entries[0].id, explanation: "Self link.", status: .manual)
        let cleaned = JournalArchive(entries: entries, groups: [], threads: [pending, confirmed, broken, selfLink])
        let restored = try JournalArchive.load(JSONEncoder().encode(cleaned))
        precondition(restored.threads.count == 1 && restored.threads[0].status == .manual)
    }

    @MainActor static func checkAIValidation(source: Entry, target: Entry) throws {
        func response(_ connections: [[String: Any]]) throws -> String {
            String(decoding: try JSONSerialization.data(withJSONObject: ["connections": connections]), as: UTF8.self)
        }
        let valid: [String: Any] = ["note_id": target.id.uuidString, "reason": "Rainfall\n links both notes."]
        let parsed = try ChatGPTConnection.parseThreadSuggestions(response([valid]), sourceID: source.id, candidates: [target])
        precondition(parsed.count == 1 && parsed[0].targetID == target.id && parsed[0].explanation == "Rainfall links both notes.")
        let empty = try ChatGPTConnection.parseThreadSuggestions(response([]), sourceID: source.id, candidates: [target])
        precondition(empty.isEmpty)
        let invalidResponses: [[[String: Any]]] = [
            [valid, valid],
            [["note_id": source.id.uuidString, "reason": "Self link."]],
            [["note_id": UUID().uuidString, "reason": "Unknown note."]],
            [["note_id": "not-a-uuid", "reason": "Invalid identifier."]],
            [["note_id": target.id.uuidString, "reason": " \n "]],
            [["note_id": target.id.uuidString, "reason": String(repeating: "x", count: 141)]],
            [["note_id": target.id.uuidString]],
            Array(repeating: valid, count: 6)
        ]
        for invalid in invalidResponses {
            do {
                _ = try ChatGPTConnection.parseThreadSuggestions(response(invalid), sourceID: source.id, candidates: [source, target])
                preconditionFailure("Invalid AI connections must be rejected as a batch")
            } catch {}
        }
    }

    @MainActor static func render(journal: Journal, focusedID: UUID, width: CGFloat, output: URL) throws {
        let board = ThreadBoard(journal: journal, chatGPT: ChatGPTConnection(), automaticGrouping: .constant(false),
                                theme: .fieldJournal, initialEntryID: focusedID, openEntry: { _ in })
        let view = NSHostingView(rootView: board.frame(width: width, height: 760))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 760),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view
        window.orderFront(nil)
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        view.layoutSubtreeIfNeeded()
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { preconditionFailure("Could not render the thread board") }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])!.write(to: output)
        window.orderOut(nil)
    }
}

private final class ThreadCheckKeys: JournalKeyStore {
    private var stored: [String: SymmetricKey] = [:]
    func key(id: String, synchronizable: Bool, create: Bool) throws -> SymmetricKey {
        let name = "\(synchronizable):\(id)"
        if let key = stored[name] { return key }
        guard create else { throw JournalStorageError.problem("Missing fixture key") }
        let key = SymmetricKey(size: .bits256)
        stored[name] = key
        return key
    }
}
