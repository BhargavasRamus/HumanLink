import AppKit
import SwiftUI

@main struct JournalInteractionChecks {
    @MainActor static func main() {
        _ = NSApplication.shared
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
        print("Passed: editor measurement invalidation for text, style, images and ink; text-raster reuse and invalidation.")
    }

    @MainActor private static func check(_ metrics: EditorPageMetrics, _ entry: Entry) {
        precondition(abs(metrics.height(for: entry) - entry.paperHeight) < 0.01,
                     "Cached editor height must match the shared export geometry after every edit")
    }
}
