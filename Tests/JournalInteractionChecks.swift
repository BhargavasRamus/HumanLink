import AppKit
import SwiftUI

@main struct JournalInteractionChecks {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        try checkStrokeErasing()
        checkIncrementalTextLayout()
        checkNativeEditing()
        checkRasterReuse()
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
        entry.desktopInk[0].points[0].y += 128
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
        if CommandLine.arguments.contains("--benchmark") { benchmarkEditing() }
        print("Passed: stroke eraser hit testing, grouped drawing/erasing Undo, sync-safe history, erased-ink persistence, editor measurement and text-raster invalidation.")
    }

    @MainActor private static func checkIncrementalTextLayout() {
        let layout = RuledTextLayout(text: "", roles: [])
        var photo = JournalImage(data: Data())
        photo.x = 80; photo.y = 110; photo.width = 240; photo.height = 220
        let samples = ["A heading\nA thought worth keeping.\nA quotation.",
                       "A heading\nA thought 🧭 worth keeping.\nA quotation.",
                       "A heading\nA thought 🌿 worth keeping.\nA quotation.",
                       "A heading\nA thought e\u{301} worth keeping.\nA quotation.\n",
                       "A heading\nA thought worth keeping.A quotation.\n",
                       "\n\n", "", "తెలుగు 日本語 👩🏽‍💻\nAnother paragraph."]
        for text in samples {
            for roles: [JournalParagraphRole] in [[], [.title, .body, .quote], [.subtitle, .quote, .body]] {
                for images in [[], [photo]] {
                    layout.update(text: text, roles: roles)
                    layout.updateImages(images)
                    layout.manager.ensureLayout(for: layout.container)
                    let expected = RuledTextLayout(text: text, roles: roles, images: images)
                    precondition(layout.storage.isEqual(to: expected.storage), "Incremental edits must keep the exact text and fixed paragraph presets")
                    precondition(layout.manager.usedRect(for: layout.container) == expected.manager.usedRect(for: expected.container),
                                 "Incremental layout must match a fresh layout after Unicode edits, style changes and image moves")
                    let glyphs = layout.manager.glyphRange(for: layout.container)
                    precondition(glyphs == expected.manager.glyphRange(for: expected.container))
                    layout.manager.enumerateLineFragments(forGlyphRange: glyphs) { rect, used, _, range, _ in
                        precondition(rect == expected.manager.lineFragmentRect(forGlyphAt: range.location, effectiveRange: nil))
                        precondition(used == expected.manager.lineFragmentUsedRect(forGlyphAt: range.location, effectiveRange: nil))
                    }
                }
            }
        }
    }

    @MainActor private static func checkNativeEditing() {
        var text = "A heading\nA thought 🧭 worth keeping.\nA quotation."
        var roles: [JournalParagraphRole] = [.title, .body, .quote]
        var role = JournalParagraphRole.body
        let parent = JournalTypingView(text: Binding(get: { text }, set: { text = $0 }),
                                       roles: Binding(get: { roles }, set: { roles = $0 }),
                                       role: Binding(get: { role }, set: { role = $0 }), save: {})
        let coordinator = JournalTextCoordinator(parent)
        let layout = RuledTextLayout(text: text, roles: roles)
        coordinator.layout = layout
        let view = InteractionTextView(frame: .zero, textContainer: layout.container)
        view.delegate = coordinator
        view.allowsUndo = true
        view.typingAttributes = JournalTypography.attributes()
        let original = text
        view.history.groupsByEvent = false
        view.history.beginUndoGrouping()
        view.insertText("Another ", replacementRange: NSRange(location: 10, length: 0))
        view.history.endUndoGrouping()
        coordinator.update(parent, view: view)
        precondition(text == "A heading\nAnother A thought 🧭 worth keeping.\nA quotation.")
        checkNativePresets(layout.storage, roles: roles)
        view.history.undo()
        precondition(text == original, "Native Undo must survive paragraph normalization")
        view.history.redo()
        precondition(text.contains("Another A thought"), "Native Redo must preserve the inserted text")

        view.history.beginUndoGrouping()
        let paste = NSAttributedString(string: "Pasted text\nSecond paragraph", attributes: [.font: NSFont.systemFont(ofSize: 42), .foregroundColor: NSColor.red])
        view.insertText(paste, replacementRange: NSRange(location: 10, length: 0))
        checkNativePresets(layout.storage, roles: roles)
        let thought = (text as NSString).range(of: "thought")
        let foreign: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 42), .foregroundColor: NSColor.red,
                                                     JournalTypography.roleKey: JournalParagraphRole.body.rawValue]
        view.insertText(NSAttributedString(string: "thought", attributes: foreign), replacementRange: thought)
        checkNativePresets(layout.storage, roles: roles)
        view.insertText(NSAttributedString(string: "thoughts", attributes: foreign), replacementRange: thought)
        checkNativePresets(layout.storage, roles: roles)

        let beforeComposition = text
        view.setMarkedText("に", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: 10, length: 0))
        coordinator.textDidChange(Notification(name: NSText.didChangeNotification, object: view))
        coordinator.update(parent, view: view)
        precondition(view.hasMarkedText() && text == layout.storage.string && text != beforeComposition,
                     "Editor updates must preserve marked text while publishing raw composition for saving and sync")
        view.unmarkText()
        coordinator.textDidChange(Notification(name: NSText.didChangeNotification, object: view))
        precondition(text == layout.storage.string && text != beforeComposition, "Committed composition must reach the saved note")
        view.setMarkedText("ほ", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: 10, length: 0))
        coordinator.textDidChange(Notification(name: NSText.didChangeNotification, object: view))
        text = "A newer edit from another window"
        roles = [.body]
        coordinator.update(parent, view: view)
        coordinator.textDidChange(Notification(name: NSText.didChangeNotification, object: view))
        precondition(!view.hasMarkedText() && text == "A newer edit from another window" && layout.storage.string == text,
                     "An external update during composition must not be overwritten by a late composition callback")
        view.history.endUndoGrouping()

        text = "Replacement from another window\nWith a quote."
        roles = [.subtitle, .quote]
        coordinator.update(parent, view: view)
        precondition(layout.storage.string == text, "External note changes must replace cached editor contents")
        checkNativePresets(layout.storage, roles: roles)
    }

    @MainActor private static func benchmarkEditing() {
        var text = String(repeating: "A journal observation with a question and more detail.\n", count: 500)
        var roles = Array(repeating: JournalParagraphRole.body, count: 501)
        var role = JournalParagraphRole.body
        let parent = JournalTypingView(text: Binding(get: { text }, set: { text = $0 }),
                                       roles: Binding(get: { roles }, set: { roles = $0 }),
                                       role: Binding(get: { role }, set: { role = $0 }), save: {})
        let coordinator = JournalTextCoordinator(parent)
        let layout = RuledTextLayout(text: text, roles: roles)
        coordinator.layout = layout
        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: 520, height: 32000), textContainer: layout.container)
        view.delegate = coordinator
        view.typingAttributes = JournalTypography.attributes()
        view.setSelectedRange(NSRange(location: 40, length: 0))
        let typingStart = ContinuousClock.now
        for _ in 0..<80 {
            view.insertText("a", replacementRange: view.selectedRange())
            coordinator.update(parent, view: view)
            layout.manager.ensureLayout(for: layout.container)
        }
        print("Native typing, 80 characters in a 500-paragraph note: \(typingStart.duration(to: .now))")
        let metrics = EditorPageMetrics()
        var page = JournalNotePage()
        page.bodyText = text; page.bodyParagraphStyles = roles
        _ = metrics.height(for: page)
        let measureStart = ContinuousClock.now
        for _ in 0..<80 { page.bodyText += "a"; _ = metrics.height(for: page) }
        print("Page measurement, 80 single-character edits: \(measureStart.duration(to: .now))")
    }

    private static func checkNativePresets(_ storage: NSTextStorage, roles: [JournalParagraphRole]) {
        // TextKit can add fallback fonts for emoji and non-Latin scripts. Check
        // the actual journal invariants rather than platform-owned attributes.
        precondition(JournalTypography.roles(in: storage, fallback: .body) == roles)
        storage.enumerateAttributes(in: NSRange(location: 0, length: storage.length)) { attributes, _, _ in
            let role = JournalParagraphRole(rawValue: attributes[JournalTypography.roleKey] as! String)!
            let font = attributes[.font] as! NSFont
            let paragraph = attributes[.paragraphStyle] as! NSParagraphStyle
            precondition(font.pointSize == role.size, "Typing and rich paste must retain fixed paragraph sizes")
            precondition(paragraph.minimumLineHeight == TrailLayout.lineHeight && paragraph.maximumLineHeight == TrailLayout.lineHeight)
            precondition((attributes[.foregroundColor] as! NSColor) == (JournalTypography.attributes(for: role)[.foregroundColor] as! NSColor))
        }
    }

    @MainActor private static func checkRasterReuse() {
        let raster = JournalTextRaster()
        var photo = JournalImage(data: Data())
        let initial = raster.image(text: "A thought", roles: [.body], images: [photo], height: 700)
        precondition(initial != nil)
        for _ in 0..<20 {
            precondition(raster.image(text: "A thought", roles: [.body], images: [photo], height: 700) == initial,
                         "Switching input modes without edits must reuse the rendered text")
        }
        let resizedRaster = JournalTextRaster()
        let normal = resizedRaster.image(text: "A thought", roles: [.body], images: [photo], height: 700)
        let enlarged = resizedRaster.image(text: "A thought", roles: [.body], images: [photo], height: 700, renderScale: 4)
        precondition(enlarged != normal, "Enlarging iPad paper must replace a lower-resolution text raster")
        precondition(resizedRaster.image(text: "A thought", roles: [.body], images: [photo], height: 700, renderScale: 4) == enlarged,
                     "Mode changes on an enlarged page must reuse its sharp text raster")
        photo.data = Data([1, 2, 3])
        precondition(raster.image(text: "A thought", roles: [.body], images: [photo], height: 700) == initial)
        photo.y += 32
        precondition(raster.image(text: "A thought", roles: [.body], images: [photo], height: 700) != initial)
        let moved = raster.image(text: "A thought", roles: [.body], images: [photo], height: 700)
        precondition(raster.image(text: "Changed", roles: [.quote], images: [photo], height: 700) != moved)
        precondition(raster.image(text: "", roles: [], images: [], height: 700) == nil, "Clearing text must discard its previous raster")

        func png(red: UInt8, blue: UInt8) -> Data {
            let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 8, bitsPerSample: 8,
                                          samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 32, bitsPerPixel: 32)!
            let pixels = bitmap.bitmapData!
            for offset in stride(from: 0, to: 8 * 8 * 4, by: 4) {
                pixels[offset] = red; pixels[offset + 1] = 0; pixels[offset + 2] = blue; pixels[offset + 3] = 255
            }
            return bitmap.representation(using: .png, properties: [:])!
        }
        let images = JournalImageRaster(), red = png(red: 255, blue: 0), blue = png(red: 0, blue: 255)
        precondition(red != blue, "The replacement fixture must contain different image bytes")
        let decoded = images.image(for: red)
        precondition(decoded != nil && images.image(for: red) == decoded, "Unchanged photo bytes must reuse the decoded image")
        precondition(images.image(for: blue) != decoded, "Replacing a photo must invalidate decoded pixels")
        precondition(images.image(for: Data()) == nil, "An invalid image must not display a previous cached photo")
        print("Passed: incremental Unicode layout, native typing/paste/Undo/Redo/IME, mode-switch raster reuse and photo replacement.")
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

private final class InteractionTextView: NSTextView {
    let history = UndoManager()
    override var undoManager: UndoManager? { history }
}
