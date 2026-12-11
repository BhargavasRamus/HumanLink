import AppKit
import SwiftUI
import CryptoKit

@main struct JournalArchiveChecks {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("HumanTrail-archive-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let keys = ArchiveKeys()
        let journal = Journal(directory: root, keys: keys)
        let group = JournalGroup(name: "River traditions")
        var note = Entry()
        note.title = "Riverbank observations"
        note.question = "How does the river shape traditions?"
        note.groupID = group.id
        note.bodyText = "An earlier observation beside the river."
        note.bodyParagraphStyles = [.quote]
        note.desktopInk = [InkStroke(points: [InkPoint(x: 80, y: 100), InkPoint(x: 150, y: 110)])]
        note.images = [JournalImage(data: Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aJ1kAAAAASUVORK5CYII=")!)]
        let pageID = note.addPage()!
        var page = note.page(id: pageID)!
        page.bodyText = "The café keeps a record of every flood."
        note.updatePage(page)
        var active = Entry(); active.title = "Today's rainfall"; active.bodyText = "A quiet morning by the river."
        let thread = JournalThread(sourceID: note.id, targetID: active.id, explanation: "The river across seasons", status: .manual)
        journal.entries = [note, active]
        journal.groups = [group]
        journal.threads = [thread]
        journal.save()
        precondition(journal.issue == nil)

        // Missing metadata must decode as Active and preserve the original encoded shape/digest.
        let original = try JSONEncoder().encode(note)
        let legacyObject = try JSONSerialization.jsonObject(with: original) as! [String: Any]
        precondition(legacyObject["archivedAt"] == nil)
        let legacy = try JSONDecoder().decode(Entry.self, from: original)
        precondition(!legacy.isArchived && JournalShelf.active.includes(legacy) && !JournalShelf.archive.includes(legacy))
        let legacyArchive = try JournalArchive.load(JSONEncoder().encode([legacy]))
        precondition(legacyArchive.entries.count == 1 && !legacyArchive.entries[0].isArchived)

        journal.setArchived(note.id, archived: true)
        let archived = journal.entries.first { $0.id == note.id }!
        precondition(archived.isArchived && journal.issue == nil && journal.offlineCount == 2)
        precondition(!JournalShelf.active.includes(archived) && JournalShelf.archive.includes(archived) && JournalShelf.all.includes(archived))
        var content = archived; content.archivedAt = nil
        let originalDigest = try JournalVaultState.digest(note)
        let archivedContentDigest = try JournalVaultState.digest(content)
        precondition(archivedContentDigest == originalDigest,
                     "Archiving must preserve every page, attachment, stroke and group")
        precondition(journal.threads.count == 1 && journal.threads[0].id == thread.id)
        journal.setArchived(note.id, archived: true)
        precondition(journal.entries.first { $0.id == note.id }?.archivedAt == archived.archivedAt,
                     "Repeating Archive must not change its date")
        let reopened = Journal(directory: root, keys: keys)
        precondition(reopened.entries.first { $0.id == note.id }?.archivedAt == archived.archivedAt)
        precondition(reopened.threads.count == 1 && reopened.offlineCount == 2)

        // Search must cover continuation pages, accents and group names within both filters.
        let query = "CAFE traditions flood"
        precondition(JournalSearch.results(in: journal.entries, query: query, groups: journal.groups, shelf: .active).isEmpty)
        precondition(JournalSearch.results(in: journal.entries, query: query, groups: journal.groups, shelf: .archive).map(\.id) == [note.id])
        precondition(JournalSearch.results(in: journal.entries, query: query, groups: journal.groups, shelf: .all).map(\.id) == [note.id])
        precondition(JournalSearch.results(in: journal.entries, query: query, groups: journal.groups, shelf: .archive, scope: .group(group.id)).count == 1)
        precondition(JournalSearch.results(in: journal.entries, query: query, groups: journal.groups, shelf: .all, scope: .ungrouped).isEmpty)
        precondition(JournalSearch.results(in: journal.entries, query: " \n ", groups: journal.groups, shelf: .all).count == 2)

        // Archive and restore travel in the existing encrypted note payload, retaining its ID.
        var sender = JournalVaultState(archive: JournalArchive(entries: [note, active], groups: [group], threads: [thread]))
        try sender.reconcile()
        var receiver = JournalVaultState()
        for name in sender.stamps.keys.sorted() {
            let payload = sender.payload(name: name)!
            _ = try receiver.merge(payload)
            sender.acknowledge(payload)
        }
        sender.archive.entries[0] = archived
        try sender.reconcile()
        let archivePayload = sender.payload(name: "entry.\(note.id.uuidString)")!
        let decodedPayload = try JSONDecoder().decode(JournalSyncPayload.self, from: JSONEncoder().encode(archivePayload))
        _ = try receiver.merge(decodedPayload)
        sender.acknowledge(archivePayload)
        precondition(receiver.archive.entries.first { $0.id == note.id }?.isArchived == true)
        precondition(receiver.archive.threads.count == 1 && receiver.archive.entries.count == 2)
        sender.archive.entries[0].setArchived(false)
        try sender.reconcile()
        _ = try receiver.merge(sender.payload(name: "entry.\(note.id.uuidString)")!)
        precondition(receiver.archive.entries.first { $0.id == note.id }?.isArchived == false)
        precondition(receiver.archive.entries.count == 2 && receiver.archive.threads.count == 1)

        journal.setArchived(note.id, archived: false)
        let restoredDigest = try JournalVaultState.digest(journal.entries.first { $0.id == note.id }!)
        precondition(restoredDigest == originalDigest)
        precondition(Journal(directory: root, keys: keys).entries.allSatisfy { !$0.isArchived })
        keys.locked = true
        journal.setArchived(note.id, archived: true)
        precondition(journal.hasPendingSave && journal.issue != nil && journal.entries.first { $0.id == note.id }!.isArchived)
        keys.locked = false
        journal.flushPendingChanges()
        precondition(!journal.hasPendingSave && journal.issue == nil)
        precondition(Journal(directory: root, keys: keys).entries.first { $0.id == note.id }!.isArchived)
        journal.setArchived(UUID(), archived: true)
        precondition(journal.entries.count == 2)

        if let index = CommandLine.arguments.firstIndex(of: "--render"), CommandLine.arguments.count > index + 1 {
            let output = URL(fileURLWithPath: CommandLine.arguments[index + 1])
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
            NSApplication.shared.appearance = NSAppearance(named: .aqua)
            for shelf in JournalShelf.allCases {
                let library = JournalLibrary(journal: journal, selected: .constant(nil), scope: .constant(.all), search: .constant(""),
                                             theme: .fieldJournal, newNote: {}, manageGroups: {}, showThreads: {}, showChatGPT: {},
                                             showStorage: {}, deleteNote: { _ in }, shelf: .constant(shelf))
                try render(library, size: CGSize(width: 280, height: 850), to: output.appendingPathComponent("library-\(shelf.rawValue).png"))
            }
            let search = JournalLibrary(journal: journal, selected: .constant(nil), scope: .constant(.all), search: .constant("flood"),
                                        theme: .fieldJournal, newNote: {}, manageGroups: {}, showThreads: {}, showChatGPT: {},
                                        showStorage: {}, deleteNote: { _ in }, shelf: .constant(.active))
            try render(search, size: CGSize(width: 320, height: 800), to: output.appendingPathComponent("library-search.png"))
            try render(JournalHome(entries: journal.entries, threads: journal.threads, scope: .all, groups: journal.groups,
                                   theme: .fieldJournal, newNote: {}, openNote: { _ in }, showThreads: {}, deleteNote: { _ in }, shelf: .archive),
                       size: CGSize(width: 390, height: 800), to: output.appendingPathComponent("archive-home.png"))
        }
        print("Passed: legacy Active defaults, lossless archive/restore, offline persistence, filtered full-text search, sync payloads, connections and failed-save recovery.")
    }

    @MainActor private static func render<V: View>(_ content: V, size: CGSize, to output: URL) throws {
        let view = NSHostingView(rootView: content.font(TrailTypography.body).frame(width: size.width, height: size.height))
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view
        window.orderFront(nil)
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        view.layoutSubtreeIfNeeded()
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw CocoaError(.fileReadUnknown) }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])!.write(to: output)
        window.orderOut(nil)
    }
}

private final class ArchiveKeys: JournalKeyStore {
    var locked = false
    private var values: [String: SymmetricKey] = [:]
    func key(id: String, synchronizable: Bool, create: Bool) throws -> SymmetricKey {
        if locked { throw JournalStorageError.problem("Fixture Keychain is locked") }
        let name = "\(synchronizable):\(id)"
        if let key = values[name] { return key }
        guard create else { throw JournalStorageError.problem("Missing fixture key") }
        let key = SymmetricKey(size: .bits256)
        values[name] = key
        return key
    }
}
