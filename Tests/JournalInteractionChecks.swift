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
        let horizontal = InkStroke(points: [InkPoint(x: 20, y: 100), InkPoint(x: 180, y: 100)])
        let vertical = InkStroke(points: [InkPoint(x: 100, y: 20), InkPoint(x: 100, y: 180)],
                                 appearance: InkAppearance(style: .highlighter, color: .yellow, width: 18))
        let distant = InkStroke(points: [InkPoint(x: 300, y: 300), InkPoint(x: 400, y: 300)])
        let dot = InkStroke(points: [InkPoint(x: 60, y: 60)], appearance: InkAppearance(style: .pencil, color: .blue, width: 2))
        let original = [horizontal, vertical, distant, dot]
        var remaining = JournalStrokeEraser.removing(from: original, start: InkPoint(x: 0, y: 90),
                                                    end: InkPoint(x: 200, y: 110), width: 8)
        precondition(remaining.map(\.id) == [distant.id, dot.id], "Swept erasing must hit crossing segments even between sparse pointer events")
        remaining = JournalStrokeEraser.removing(from: remaining, start: InkPoint(x: 60, y: 60), end: InkPoint(x: 60, y: 60), width: 8)
        precondition(remaining.map(\.id) == [distant.id], "A tap must erase a single-point stroke")
        let edge = JournalStrokeEraser.removing(from: [vertical], start: InkPoint(x: 113, y: 80), end: InkPoint(x: 113, y: 80), width: 8)
        precondition(edge.isEmpty, "Erasing must include the visible radius of thick highlighter ink")
        let parallel = JournalStrokeEraser.removing(from: [horizontal], start: InkPoint(x: 40, y: 100), end: InkPoint(x: 160, y: 100), width: 8)
        precondition(parallel.isEmpty, "Collinear overlapping segments must erase")
        let missed = JournalStrokeEraser.removing(from: original, start: InkPoint(x: 0, y: 0), end: InkPoint(x: 10, y: 0), width: 8)
        precondition(missed.map(\.id) == original.map(\.id), "Nearby untouched strokes must stay intact")

        var history = JournalInkHistory()
        history.record(before: original, after: remaining)
        history.record(before: remaining, after: remaining)
        var entry = Entry(); entry.title = "Erase only handwriting"; entry.bodyText = "Typed observations stay intact."
        entry.desktopInk = remaining
        let reloaded = try JSONDecoder().decode(Entry.self, from: JSONEncoder().encode(entry))
        precondition(reloaded.desktopInk.map(\.id) == [distant.id] && reloaded.bodyText == entry.bodyText,
                     "Erased strokes must stay gone after saving and reopening")
        precondition(history.undo(&remaining), "One Undo must restore every stroke touched in a single gesture")
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        let restored = try encoder.encode(remaining), before = try encoder.encode(original)
        precondition(restored == before, "Undo must preserve stroke order, identities, ink colors, widths and points")
        precondition(!history.undo(&remaining), "Missing the ink must not create another Undo step")
        let added = InkStroke(points: [InkPoint(x: 10, y: 10)])
        history.record(before: remaining, after: remaining + [added])
        remaining.append(added)
        precondition(history.undo(&remaining) && remaining.map(\.id) == original.map(\.id), "Drawing remains undoable after erasing")
        history.record(before: remaining, after: [])
        remaining = []
        precondition(history.undo(&remaining) && remaining.map(\.id) == original.map(\.id), "Clear Ink must also be undoable on Mac")
        history.record(before: remaining, after: [distant])
        remaining = [added]
        precondition(!history.undo(&remaining) && remaining.map(\.id) == [added.id], "Undo must not overwrite a replacement received through sync")
    }

    @MainActor private static func check(_ metrics: EditorPageMetrics, _ entry: Entry) {
        precondition(abs(metrics.height(for: entry) - entry.paperHeight) < 0.01,
                     "Cached editor height must match the shared export geometry after every edit")
    }
}
