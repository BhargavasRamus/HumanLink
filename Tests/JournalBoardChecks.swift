import AppKit
import SwiftUI
import CryptoKit

@main struct JournalBoardChecks {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("HumanTrail-board-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let keys = BoardCheckKeys()
        let journal = Journal(directory: root, keys: keys)
        let group = JournalGroup(name: "The river remembers")
        let titles = ["At the riverbank", "The rainfall ledger", "A festival returns", "The old bridge", "The flood of '86", "Grandmother's story", "A map from the archive", "What returns each season?"]
        let questions = ["What changes when the rains return?", "Three days of rain, then the river rises.", "Why does the gathering follow the rains?", "A crossing that held the village together.", "How does a place remember a flood?", "The river was our calendar.", "The same bend appears on an older map.", "The water, the gathering, the stories."]
        var entries = zip(titles, questions).map { title, question in
            var entry = Entry(); entry.title = title; entry.question = question; entry.groupID = group.id
            entry.bodyText = "Sample field note for the evidence-board check. " + question
            return entry
        }
        let photo = try landscape()
        entries[0].images = [JournalImage(data: photo)]
        entries[3].images = [JournalImage(data: photo)]
        entries[6].images = [JournalImage(data: photo)]
        let pairs: [(Int, Int, String, JournalThreadStatus)] = [
            (0, 1, "Rainfall explains the changing waterline.", .aiRecommended),
            (0, 2, "The gathering follows the river's seasonal rise.", .manual),
            (0, 3, "The bridge connects both riverbanks.", .aiApproved),
            (1, 4, "The ledger records the rain before the flood.", .manual),
            (3, 4, "The bridge remained a crossing after the flood.", .manual),
            (2, 5, "The festival carries memories between generations.", .manual),
            (5, 4, "The oral history remembers the same flood.", .aiRecommended),
            (6, 3, "The old map shows the original bridge crossing.", .manual),
            (6, 5, "The map places the story along the same bend.", .manual),
            (7, 0, "The riverbank is where this question began.", .manual),
            (7, 2, "The annual gathering gives the question a rhythm.", .aiApproved)
        ]
        let threads = pairs.map { source, target, reason, status in
            JournalThread(sourceID: entries[source].id, targetID: entries[target].id, explanation: reason, status: status)
        }
        journal.entries = entries; journal.groups = [group]; journal.threads = threads; journal.save()

        let positions = EvidenceLayout.arrange(entries: entries, threads: threads)
        precondition(positions.count == entries.count && positions.values.allSatisfy(\.isValid))
        let reordered = EvidenceLayout.arrange(entries: Array(entries.reversed()), threads: Array(threads.reversed()))
        precondition(positions == reordered, "Loading the same graph in a different order must retain its initial layout")
        let routes = EvidenceLayout.routes(entries: entries, threads: threads, placements: positions)
        precondition(routes.count == threads.count, "The web must include every cross-connection, not only a selected note's neighbors")
        for route in routes {
            let source = entries.first { $0.id == route.thread.sourceID }!
            let target = entries.first { $0.id == route.thread.targetID }!
            precondition(EvidenceLayout.cardRect(source, at: positions[source.id]!).insetBy(dx: -50, dy: -50).contains(route.start))
            precondition(EvidenceLayout.cardRect(target, at: positions[target.id]!).insetBy(dx: -50, dy: -50).contains(route.end))
            precondition(route.label.x.isFinite && route.label.y.isFinite && route.angle.isFinite)
            precondition(abs(route.angle) <= 90, "Labels must remain upright")
        }
        let box = EvidenceLayout.bounds(entries: entries, placements: positions)
        precondition(entries.allSatisfy { box.contains(EvidenceLayout.cardRect($0, at: positions[$0.id]!)) })
        let vault = JournalVault(directory: root, cipher: JournalCipher(keys: keys))
        let before = try vault.load()
        let moved = BoardPlacement(x: 375, y: -240, rotation: -2)
        precondition(journal.placeBoardNote(entries[2].id, at: moved))
        precondition(!journal.placeBoardNote(UUID(), at: moved))
        precondition(!journal.placeBoardNote(entries[0].id, at: BoardPlacement(x: .nan, y: 0, rotation: 0)))
        let restored = Journal(directory: root, keys: keys)
        precondition(restored.boardPlacements[entries[2].id] == moved, "Dragged card positions must survive relaunch")
        let after = try vault.load()
        precondition(before.stamps["links"]?.revision == after.stamps["links"]?.revision,
                     "Rearranging the board must not change the connection graph")
        var oldState = try JSONSerialization.jsonObject(with: JSONEncoder().encode(after)) as! [String: Any]
        oldState.removeValue(forKey: "boardPlacements")
        let migrated = try JSONDecoder().decode(JournalVaultState.self, from: JSONSerialization.data(withJSONObject: oldState))
        precondition(migrated.boardPlacements.isEmpty && migrated.archive.threads.count == threads.count)
        restored.arrangeBoardNotes([entries[2].id])
        precondition(Journal(directory: root, keys: keys).boardPlacements.isEmpty)
        let suggestion = threads[0]
        journal.approveThread(suggestion.id)
        let approved = journal.threads.first { $0.id == suggestion.id }!
        precondition(approved.status == .aiApproved && approved.explanation == suggestion.explanation)
        precondition(EvidenceLayout.arrange(entries: entries, threads: journal.threads) == positions,
                     "Approval changes thread color without rearranging the story")

        if let index = CommandLine.arguments.firstIndex(of: "--render"), CommandLine.arguments.count > index + 1 {
            let output = URL(fileURLWithPath: CommandLine.arguments[index + 1])
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
            NSApplication.shared.appearance = NSAppearance(named: .aqua)
            // Render the fixture with both confirmed and pending threads.
            journal.threads = threads
            journal.boardPlacements = [:]
            let connection = ChatGPTConnection(credentials: BoardCheckCredentials(), legacyURL: nil)
            try render(ThreadBoard(journal: journal, chatGPT: connection, automaticGrouping: .constant(false),
                                   theme: .fieldJournal, initialEntryID: entries[0].id, openEntry: { _ in }),
                       size: CGSize(width: 1440, height: 960), to: output.appendingPathComponent("evidence-board.png"))
            try render(ThreadBoard(journal: journal, chatGPT: connection, automaticGrouping: .constant(false),
                                   theme: .fieldJournal, initialEntryID: entries[0].id, openEntry: { _ in }),
                       size: CGSize(width: 390, height: 800), to: output.appendingPathComponent("evidence-board-compact.png"))
        }
        print("Passed: complete web layout, stable ordering, thread routes, upright labels, saved card positions, legacy migration and approval without rearrangement.")
    }

    @MainActor static func landscape() throws -> Data {
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 640, pixelsHigh: 400,
                                     bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                     isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        NSColor(calibratedRed: 0.72, green: 0.79, blue: 0.77, alpha: 1).setFill(); NSRect(x: 0, y: 0, width: 640, height: 400).fill()
        NSColor(calibratedRed: 0.35, green: 0.44, blue: 0.32, alpha: 1).setFill()
        let banks = NSBezierPath(); banks.move(to: NSPoint(x: 0, y: 230)); banks.curve(to: NSPoint(x: 640, y: 210), controlPoint1: NSPoint(x: 200, y: 320), controlPoint2: NSPoint(x: 400, y: 140))
        banks.line(to: NSPoint(x: 640, y: 0)); banks.line(to: .zero); banks.close(); banks.fill()
        NSColor(calibratedRed: 0.38, green: 0.55, blue: 0.55, alpha: 1).setStroke()
        let river = NSBezierPath(); river.move(to: NSPoint(x: -20, y: 30)); river.curve(to: NSPoint(x: 660, y: 140), controlPoint1: NSPoint(x: 260, y: 280), controlPoint2: NSPoint(x: 340, y: 20)); river.lineWidth = 110; river.stroke()
        NSColor(calibratedRed: 0.29, green: 0.25, blue: 0.19, alpha: 1).setStroke()
        let bridge = NSBezierPath(); bridge.move(to: NSPoint(x: 260, y: 200)); bridge.line(to: NSPoint(x: 380, y: 70)); bridge.lineWidth = 14; bridge.stroke()
        NSGraphicsContext.restoreGraphicsState()
        return bitmap.representation(using: .png, properties: [:])!
    }
    @MainActor static func render<V: View>(_ content: V, size: CGSize, to output: URL) throws {
        let view = NSHostingView(rootView: content.font(TrailTypography.body).frame(width: size.width, height: size.height))
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view; window.orderFront(nil)
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        view.layoutSubtreeIfNeeded()
        let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])!.write(to: output)
        window.orderOut(nil)
    }
}

private final class BoardCheckKeys: JournalKeyStore {
    var values: [String: SymmetricKey] = [:]
    func key(id: String, synchronizable: Bool, create: Bool) throws -> SymmetricKey {
        let name = "\(synchronizable):\(id)"
        if let value = values[name] { return value }
        guard create else { throw JournalStorageError.problem("Missing fixture key") }
        let value = SymmetricKey(size: .bits256); values[name] = value; return value
    }
}
private final class BoardCheckCredentials: ConnectionCredentialStore {
    var value: Data?
    func read() throws -> Data? { value }
    func write(_ data: Data) throws { value = data }
}
