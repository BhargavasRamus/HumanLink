import AppKit
import SwiftUI

@main struct JournalInteractionChecks {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        try checkStrokeErasing()
        var entry = Entry()
        entry.bodyText = String(repeating: "A long observation that follows the shared journal ruling.\n", count: 80)
        entry.bodyParagraphStyles = [.title, .quote]
        let metrics = EditorPageMetrics()
        check(metrics, entry)
        entry.bodyText += String(repeating: "Another observation.\n", count: 15)
        check(metrics, entry)
        entry.bodyParagraphStyles = [.body, .subtitle, .quote]
        check(metrics, entry)
        var photo = JournalImage(data: Data())
        photo.x = 110; photo.y = 80; photo.width = 260; photo.height = 300
        entry.images = [photo]
        check(metrics, entry)
        entry.images[0].x = 280
        entry.images[0].height = 500
        check(metrics, entry)
        entry.desktopInk = [InkStroke(points: [InkPoint(x: 90, y: Double(entry.paperHeight + 100))])]
        check(metrics, entry)
        entry.images = []
        check(metrics, entry)
        entry.desktopInk = []
        entry.bodyText = ""
        check(metrics, entry)

        let typed = JournalTypedContent(text: "A thought", roles: [.body], images: [photo], pageHeight: 740)
        var changed = typed
        changed.images[0].data = Data([1, 2, 3])
        precondition(typed == changed, "Photo pixels do not alter the text raster")
        changed.images[0].y += 32
        precondition(typed != changed, "Moving a photo must invalidate text wrapping")
        changed = typed
        changed.roles = [.title]
        precondition(typed != changed, "A paragraph style change must redraw text")
        precondition(typed != JournalTypedContent(text: "A different thought", roles: [.body], images: [photo], pageHeight: 740))
        precondition(typed != JournalTypedContent(text: "A thought", roles: [.body], images: [photo], pageHeight: 772))

        entry.bodyText = String(repeating: "A full page of observations and questions.\n", count: 120)
        _ = metrics.height(for: entry)
        let cachedStart = ContinuousClock.now
        for _ in 0..<100 { _ = metrics.height(for: entry) }
        let cached = cachedStart.duration(to: .now)
        let uncachedStart = ContinuousClock.now
        for _ in 0..<100 { _ = entry.paperHeight }
        let uncached = uncachedStart.duration(to: .now)
        print("Page measurement, 100 unchanged editor updates: cached \(cached), full layout \(uncached)")
        print("Passed: stroke eraser hit testing, grouped drawing/erasing Undo, sync-safe history, erased-ink persistence, editor measurement and text-raster invalidation.")
    }

    private static func checkStrokeErasing() throws {
        func point(_ x: Double, _ y: Double = 100) -> InkPoint { InkPoint(x: x, y: y) }
        func near(_ value: Double, _ expected: Double) { precondition(abs(value - expected) < 0.0001) }
        let stroke = InkStroke(points: [point(20), point(180)])
        let original = [stroke]
        var remaining = JournalStrokeEraser.removing(from: original, start: point(100), end: point(100), width: 20)
        precondition(remaining.count == 2, "Erasing the middle must keep both ends of a two-point stroke")
        near(remaining[0].points.first!.x, 20); near(remaining[0].points.last!.x, 88.5)
        near(remaining[1].points.first!.x, 111.5); near(remaining[1].points.last!.x, 180)
        precondition(remaining.allSatisfy { $0.id != stroke.id && $0.appearance == stroke.appearance })

        let trimmed = JournalStrokeEraser.removing(from: original, start: point(20), end: point(20), width: 20)
        precondition(trimmed.count == 1 && trimmed[0].id != stroke.id, "An endpoint trim must be detected even when the stroke count stays the same")
        near(trimmed[0].points.first!.x, 31.5); near(trimmed[0].points.last!.x, 180)
        let swept = JournalStrokeEraser.removing(from: original, start: point(100, 0), end: point(100, 200), width: 8)
        precondition(swept.count == 2, "A fast drag must cut between pointer samples without deleting the rest")
        near(swept[0].points.last!.x, 94.5); near(swept[1].points.first!.x, 105.5)
        let diagonal = JournalStrokeEraser.removing(from: original, start: point(60, 60), end: point(140, 140), width: 20)
        precondition(diagonal.count == 2)
        near(diagonal[0].points.last!.x, 100 - 11.5 * sqrt(2))
        near(diagonal[1].points.first!.x, 100 + 11.5 * sqrt(2))
        let parallel = JournalStrokeEraser.removing(from: original, start: point(40), end: point(160), width: 8)
        precondition(parallel.count == 2, "Erasing along a stroke must retain the portions beyond the sweep's end caps")
        near(parallel[0].points.last!.x, 34.5); near(parallel[1].points.first!.x, 165.5)
        let thick = InkStroke(points: [point(100, 20), point(100, 180)],
                              appearance: InkAppearance(style: .highlighter, color: .yellow, width: 18))
        let thickParts = JournalStrokeEraser.removing(from: [thick], start: point(100), end: point(100), width: 8)
        precondition(thickParts.count == 2 && thickParts.allSatisfy { $0.appearance == thick.appearance })
        near(thickParts[0].points.last!.y, 87); near(thickParts[1].points.first!.y, 113)
        let dot = InkStroke(points: [point(60, 60)])
        precondition(JournalStrokeEraser.removing(from: [dot], start: point(60, 60), end: point(60, 60), width: 8).isEmpty)
        let missed = JournalStrokeEraser.removing(from: original, start: point(0, 0), end: point(10, 0), width: 8)
        precondition(missed.map(\.id) == original.map(\.id), "Untouched ink must retain its identity and geometry")
        let tangent = JournalStrokeEraser.removing(from: original, start: point(100, 111.5), end: point(100, 111.5), width: 20)
        precondition(tangent.map(\.id) == original.map(\.id), "A tangent must not create zero-length fragments or false Undo steps")
        let duplicates = InkStroke(points: [point(20), point(100), point(100), point(180)])
        let duplicateParts = JournalStrokeEraser.removing(from: [duplicates], start: point(100), end: point(100), width: 20)
        precondition(duplicateParts.count == 2 && duplicateParts.allSatisfy { $0.points.count == 2 })
        let covered = JournalStrokeEraser.removing(from: original, start: point(0), end: point(200), width: 20)
        precondition(covered.isEmpty, "Ink may disappear entirely only when the eraser covers the entire stroke")

        remaining = JournalStrokeEraser.removing(from: remaining, start: point(150), end: point(150), width: 20)
        precondition(remaining.count == 3, "Repeated cuts must not bridge previously erased gaps")
        var history = JournalInkHistory()
        history.record(before: original, after: remaining)
        history.record(before: remaining, after: remaining)
        var entry = Entry(); entry.title = "Erase only part of the handwriting"; entry.bodyText = "Typed observations stay intact."
        entry.desktopInk = remaining
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        let reloaded = try JSONDecoder().decode(Entry.self, from: encoder.encode(entry))
        let persistedInk = try encoder.encode(reloaded.desktopInk), expectedInk = try encoder.encode(remaining)
        precondition(persistedInk == expectedInk && reloaded.bodyText == entry.bodyText, "Fragments and erased gaps must survive saving and reopening")
        precondition(history.undo(&remaining), "One Undo must restore all fragments changed during one erasing gesture")
        let restored = try encoder.encode(remaining), before = try encoder.encode(original)
        precondition(restored == before, "Undo must restore the exact original points, order, identity and ink appearance")
        precondition(!history.undo(&remaining), "A no-op eraser gesture must not add an Undo step")
        history.record(before: original, after: trimmed)
        remaining = trimmed
        precondition(history.undo(&remaining) && remaining.map(\.id) == original.map(\.id), "Undo must also restore an endpoint-only trim")
        let added = InkStroke(points: [point(10, 10)])
        history.record(before: remaining, after: remaining + [added]); remaining.append(added)
        precondition(history.undo(&remaining) && remaining.map(\.id) == original.map(\.id), "Drawing remains undoable after partial erasing")
        history.record(before: remaining, after: []); remaining = []
        precondition(history.undo(&remaining) && remaining.map(\.id) == original.map(\.id), "Clear Ink remains undoable")
        history.record(before: remaining, after: trimmed); remaining = [added]
        precondition(!history.undo(&remaining) && remaining.map(\.id) == [added.id], "Undo must not overwrite ink replaced through sync")
    }

    @MainActor private static func check(_ metrics: EditorPageMetrics, _ entry: Entry) {
        precondition(abs(metrics.height(for: entry) - entry.paperHeight) < 0.01,
                     "Cached editor height must match the shared export geometry after every edit")
    }
}
