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
        try checkMarkup(root: root.appendingPathComponent("markup"), keys: keys)

        if let index = CommandLine.arguments.firstIndex(of: "--render"), CommandLine.arguments.count > index + 1 {
            let output = URL(fileURLWithPath: CommandLine.arguments[index + 1])
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
            NSApplication.shared.appearance = NSAppearance(named: .aqua)
            // Render the fixture with both confirmed and pending threads.
            journal.threads = threads
            journal.boardPlacements = [:]
            let focal = EvidenceLayout.cardRect(entries[0], at: positions[entries[0].id]!).insetBy(dx: -25, dy: -18)
            let circle = BoardAnnotation(kind: .circle, points: [BoardPoint(focal.origin), BoardPoint(CGPoint(x: focal.maxX, y: focal.maxY))])
            let highlight = BoardAnnotation(kind: .highlight, color: .yellow, width: 22,
                                           points: [BoardPoint(CGPoint(x: focal.minX + 40, y: focal.maxY - 65)), BoardPoint(CGPoint(x: focal.maxX - 40, y: focal.maxY - 65))])
            let note = BoardAnnotation(kind: .note, points: [BoardPoint(CGPoint(x: box.maxX + 150, y: box.midY))],
                                       text: "Follow the seasons. What changes in the story when the river rises?")
            journal.boardAnnotations = [highlight, circle, note]
            let connection = ChatGPTConnection(credentials: BoardCheckCredentials(), legacyURL: nil)
            try render(ThreadBoard(journal: journal, chatGPT: connection, automaticGrouping: .constant(false),
                                   theme: .fieldJournal, initialEntryID: entries[0].id, openEntry: { _ in }),
                       size: CGSize(width: 1440, height: 960), to: output.appendingPathComponent("evidence-board.png"))
            try render(ThreadBoard(journal: journal, chatGPT: connection, automaticGrouping: .constant(false),
                                   theme: .fieldJournal, initialEntryID: entries[0].id, openEntry: { _ in }),
                       size: CGSize(width: 390, height: 800), to: output.appendingPathComponent("evidence-board-compact.png"))
            for size in [CGSize(width: 834, height: 1194), CGSize(width: 1194, height: 834), CGSize(width: 600, height: 834)] {
                try render(ThreadBoard(journal: journal, chatGPT: connection, automaticGrouping: .constant(false),
                                       theme: .fieldJournal, initialEntryID: entries[0].id, openEntry: { _ in }),
                           size: size, to: output.appendingPathComponent("evidence-board-\(Int(size.width))x\(Int(size.height)).png"))
            }
        }
        print("Passed: complete web, stable layout, saved positions, markup persistence/migration, zoom coordinates, eraser sweeps, scoped undo/redo and unchanged approvals.")
    }

    @MainActor private static func checkMarkup(root: URL, keys: BoardCheckKeys) throws {
        let journal = Journal(directory: root, keys: keys)
        let source = Entry(), target = Entry()
        let thread = JournalThread(sourceID: source.id, targetID: target.id, explanation: "A sample connection.", status: .aiRecommended)
        journal.entries = [source, target]; journal.threads = [thread]; journal.save()
        let vault = JournalVault(directory: root, cipher: JournalCipher(keys: keys))
        let revision = try vault.load().stamps["links"]?.revision
        let ink = BoardAnnotation(kind: .pen, points: [BoardPoint(CGPoint(x: -80, y: 40)), BoardPoint(CGPoint(x: 180, y: 40))])
        let circle = BoardAnnotation(kind: .circle, points: [BoardPoint(.zero), BoardPoint(CGPoint(x: 200, y: 160))])
        let otherCollection = UUID()
        let note = BoardAnnotation(collectionID: otherCollection, kind: .note, points: [BoardPoint(CGPoint(x: 700, y: -200))], text: "An additional observation.")
        var history = BoardMarkupHistory()
        let draw = BoardMarkupChange(before: [], after: [ink, circle])
        precondition(journal.applyBoardMarkup(draw)); history.record(draw)
        precondition(journal.applyBoardMarkup(BoardMarkupChange(before: [], after: [note])))
        precondition(ink.intersectsSweep(from: CGPoint(x: 50, y: -40), to: CGPoint(x: 50, y: 120), radius: 4),
                     "Fast eraser movement must detect ink between pointer samples")
        precondition(!circle.intersectsSweep(from: CGPoint(x: 100, y: 80), to: CGPoint(x: 105, y: 80), radius: 4),
                     "A circle's center must remain empty for erasing")
        precondition(circle.intersectsSweep(from: CGPoint(x: 195, y: 70), to: CGPoint(x: 205, y: 90), radius: 4))
        precondition(note.intersectsSweep(from: CGPoint(x: 400, y: -200), to: CGPoint(x: 1000, y: -200), radius: 4))
        var eraser = BoardEraserGesture()
        eraser.erase([ink], from: CGPoint(x: 50, y: -40), to: CGPoint(x: 50, y: 120), radius: 4)
        let partial = eraser.change
        precondition(partial.before == [ink] && partial.after.count == 2, "Board erasing must preserve both ends of a crossed stroke")
        precondition(abs(partial.after[0].points.last!.x - 44.5) < 0.001 && abs(partial.after[1].points.first!.x - 55.5) < 0.001)
        precondition(partial.after.allSatisfy { $0.isValid && $0.color == ink.color && $0.width == ink.width })
        precondition(journal.applyBoardMarkup(partial)); history.record(partial)
        let partialReload = Journal(directory: root, keys: keys)
        precondition(partialReload.boardAnnotations.count == 4 && !partialReload.boardAnnotations.contains { $0.id == ink.id },
                     "Board fragments and erased gaps must survive reopening")
        history.undo(in: journal)
        precondition(journal.boardAnnotations.contains(ink) && journal.boardAnnotations.contains(note))
        history.redo(in: journal)
        precondition(partial.after.allSatisfy { journal.boardAnnotations.contains($0) } && journal.boardAnnotations.contains(note))
        history.undo(in: journal)
        let circleParts = circle.erasing(from: CGPoint(x: 195, y: 70), to: CGPoint(x: 205, y: 90), radius: 4)
        precondition(!circleParts.isEmpty && circleParts.allSatisfy { $0.kind == .pen && $0.isValid },
                     "Erasing an arc must keep the rest of a circle as editable ink")
        precondition(circle.erasing(from: CGPoint(x: 100, y: 80), to: CGPoint(x: 105, y: 80), radius: 4) == [circle],
                     "A circle's empty center must not erase its outline")
        let erase = BoardMarkupChange(before: [ink, circle], after: [])
        precondition(journal.applyBoardMarkup(erase)); history.record(erase)
        history.undo(in: journal)
        precondition(journal.boardAnnotations.count == 3 && journal.boardAnnotations.contains(note))
        history.redo(in: journal)
        precondition(journal.boardAnnotations == [note], "Undo/redo must preserve unrelated collection markup")
        history.undo(in: journal)
        let moved = note.moved(dx: 230, dy: 70)
        let move = BoardMarkupChange(before: [note], after: [moved])
        precondition(journal.applyBoardMarkup(move)); history.record(move)
        precondition(!history.canRedo, "A fresh action must invalidate the redo branch")
        let restored = Journal(directory: root, keys: keys)
        precondition(Set(restored.boardAnnotations.map(\.id)) == Set([ink.id, circle.id, note.id]))
        precondition(restored.boardAnnotations.first { $0.id == note.id } == moved)
        let originalLinks = try JournalVaultState.digest([thread]), restoredLinks = try JournalVaultState.digest(restored.threads)
        precondition(restoredLinks == originalLinks, "Markup must not change connection content or approval status")
        let savedRevision = try vault.load().stamps["links"]?.revision
        precondition(savedRevision == revision, "Markup must not change the synced graph revision")
        var invalid = ink; invalid.points[0].x = .nan
        precondition(!journal.applyBoardMarkup(BoardMarkupChange(before: [], after: [invalid])))
        var blank = note; blank.id = UUID(); blank.text = "  \n  "
        precondition(!journal.applyBoardMarkup(BoardMarkupChange(before: [], after: [blank])))
        // A stale undo must not overwrite a change made in another window.
        precondition(!journal.applyBoardMarkup(BoardMarkupChange(before: [note], after: [])))
        for zoom: CGFloat in [TrailLayout.evidenceMinimumZoom, 0.5, 1, 1.8, TrailLayout.evidenceMaximumZoom] {
            let viewport = BoardViewport(center: CGPoint(x: 425, y: -260), scale: zoom, size: CGSize(width: 390, height: 800))
            let point = CGPoint(x: -350, y: 800), roundTrip = viewport.world(viewport.screen(point))
            precondition(hypot(roundTrip.x - point.x, roundTrip.y - point.y) < 0.0001)
        }
        var legacy = try JSONSerialization.jsonObject(with: JSONEncoder().encode(vault.load())) as! [String: Any]
        legacy.removeValue(forKey: "boardAnnotations")
        let migrated = try JSONDecoder().decode(JournalVaultState.self, from: JSONSerialization.data(withJSONObject: legacy))
        let migratedLinks = try JournalVaultState.digest(migrated.archive.threads)
        precondition(migrated.boardAnnotations.isEmpty && migratedLinks == originalLinks)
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
