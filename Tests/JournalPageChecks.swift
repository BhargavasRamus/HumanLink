import AppKit
import SwiftUI
import PDFKit
import CryptoKit

private final class PageCheckKeys: JournalKeyStore {
    private var values: [String: SymmetricKey] = [:]
    func key(id: String, synchronizable: Bool, create: Bool) throws -> SymmetricKey {
        let name = "\(synchronizable):\(id)"
        if let key = values[name] { return key }
        guard create else { throw JournalStorageError.problem("Missing fixture key") }
        let key = SymmetricKey(size: .bits256)
        values[name] = key
        return key
    }
}

@main struct JournalPageChecks {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        let output = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "/private/tmp/humantrail-page-checks")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        var note = Entry()
        note.title = "River journal"
        note.question = "What changed along the river?"
        note.bodyText = "First sheet observations"
        note.bodyParagraphStyles = [.title]
        note.desktopInk = [InkStroke(points: [InkPoint(x: 60, y: 105), InkPoint(x: 320, y: 105)])]
        let first = note.firstPage
        let secondID = note.addPage()!
        var second = note.page(id: secondID)!
        precondition(second.isBlank && note.pageIDs == [note.id, secondID])
        second.bodyText = "Continuation discoveries\nThe river rose overnight."
        second.bodyParagraphStyles = [.subtitle, .quote]
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 240, pixelsHigh: 140,
                                      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                      isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        NSColor(calibratedRed: 0.25, green: 0.45, blue: 0.34, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: 240, height: 140).fill()
        ("RIVERBANK" as NSString).draw(at: NSPoint(x: 24, y: 60), withAttributes: [
            .font: TrailTypography.native(20, face: .medium), .foregroundColor: NSColor.white
        ])
        NSGraphicsContext.restoreGraphicsState()
        let imageData = bitmap.representation(using: .png, properties: [:])!
        second.images = [JournalImage(data: imageData)]
        second.desktopInk = [InkStroke(points: [InkPoint(x: 70, y: 160), InkPoint(x: 330, y: 160)],
                                       appearance: InkAppearance(style: .pen, color: .blue, width: 3))]
        note.updatePage(second)
        let thirdID = note.addPage()!
        precondition(note.pageIDs.count == 3 && note.page(id: thirdID)!.isBlank)
        precondition(note.bodyText == first.bodyText && note.desktopInk.map(\.id) == first.desktopInk.map(\.id),
                     "Adding and editing another sheet must preserve page one")
        precondition(JournalSearch.matches(note, query: "continuation discoveries", groups: []),
                     "Local search must find text on later sheets")
        precondition(note.threadTextSnapshot.last!.contains("Continuation discoveries"))
        precondition(note.allImages.count == 1)
        var onlyContinuation = Entry()
        let onlyID = onlyContinuation.addPage()!
        var onlyPage = onlyContinuation.page(id: onlyID)!
        onlyPage.bodyText = "A later thought"
        onlyContinuation.updatePage(onlyPage)
        precondition(!onlyContinuation.isBlank && onlyContinuation.libraryPreview == "A later thought")

        let encoded = try JSONEncoder().encode(note)
        let reopened = try JSONDecoder().decode(Entry.self, from: encoded)
        precondition(reopened.pageIDs == note.pageIDs)
        precondition(reopened.continuationPages[0].bodyParagraphStyles == [.subtitle, .quote])
        precondition(reopened.continuationPages[0].images[0].data == imageData)
        precondition(reopened.continuationPages[0].desktopInk[0].appearance.color == .blue)
        var legacy = try JSONSerialization.jsonObject(with: encoded) as! [String: Any]
        legacy.removeValue(forKey: "continuationPages")
        let migrated = try JSONDecoder().decode(Entry.self, from: JSONSerialization.data(withJSONObject: legacy))
        precondition(migrated.pages.count == 1 && migrated.bodyText == first.bodyText)
        legacy["continuationPages"] = [["id": note.id.uuidString, "ink": "", "desktopInk": [], "images": [],
                                         "bodyText": "", "bodyParagraphStyles": []]]
        do {
            _ = try JSONDecoder().decode(Entry.self, from: JSONSerialization.data(withJSONObject: legacy))
            preconditionFailure("Duplicate page identities must be rejected")
        } catch is DecodingError {}

        let keys = PageCheckKeys()
        let cipher = JournalCipher(keys: keys)
        let vaultDirectory = output.appendingPathComponent("vault-\(UUID())")
        defer { try? FileManager.default.removeItem(at: vaultDirectory) }
        let vault = JournalVault(directory: vaultDirectory, cipher: cipher)
        var state = try vault.load()
        state.archive.entries = [note]
        try vault.save(state)
        let saved = try vault.load()
        precondition(saved.archive.entries[0].pageIDs == note.pageIDs)
        _ = try keys.key(id: "page-cloud", synchronizable: true, create: true)
        let payload = JournalSyncPayload(entry: note)
        let sealed = try cipher.seal(JSONEncoder().encode(payload), keyID: "page-cloud", cloud: true, context: payload.name)
        let opened = try JSONDecoder().decode(JournalSyncPayload.self, from: cipher.open(sealed, cloud: true, context: payload.name))
        try opened.validate(name: payload.name)
        precondition(opened.entry!.continuationPages[0].bodyText == second.bodyText,
                     "Encrypted local and cloud payloads must retain every sheet")

        let metrics = EditorPageMetrics()
        precondition(metrics.height(for: second) == second.paperHeight)
        precondition(metrics.height(for: first) == first.paperHeight)
        // Clear and edit a continuation sheet without touching its neighbors.
        var cleared = second
        cleared.bodyText = ""; cleared.bodyParagraphStyles = []; cleared.desktopInk = []
        note.updatePage(cleared)
        precondition(note.bodyText == first.bodyText && note.page(id: thirdID)!.isBlank)
        precondition(note.page(id: secondID)!.images.count == 1)
        note.updatePage(second)
        var limited = Entry()
        for _ in 1..<JournalNotePage.maximumPages { precondition(limited.addPage() != nil) }
        precondition(limited.addPage() == nil && limited.pages.count == JournalNotePage.maximumPages)

        for theme in TrailTheme.allCases {
            let data = try GoodnotesExport.pdf(entry: note, theme: theme)
            let pdf = PDFDocument(data: data)!
            precondition(pdf.pageCount == 3, "Export must include blank continuation sheets too")
            precondition(pdf.string!.contains("First sheet observations") && pdf.string!.contains("Continuation discoveries"))
            precondition(pdf.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String == note.title)
            for index in 0..<3 {
                precondition(pdf.page(at: index)!.bounds(for: .mediaBox).size == CGSize(width: 600, height: 740))
            }
            let firstBounds = pdf.page(at: 0)!.bounds(for: .mediaBox)
            precondition(pdf.page(at: 1)!.bounds(for: .mediaBox) == firstBounds)
            try data.write(to: output.appendingPathComponent("multi-page-\(theme.rawValue).pdf"))
        }
        let unchanged = try JSONDecoder().decode(Entry.self, from: encoded)
        precondition(unchanged.pageIDs == note.pageIDs)
        NSApplication.shared.appearance = NSAppearance(named: .aqua)
        for width: CGFloat in [390, 820] {
            let editor = EntryView(entry: .constant(note), writing: .constant(InkAppearance()), groups: [],
                                   theme: .fieldJournal, save: {}, newNote: {}, organize: {}, grouping: false, deleteNote: {})
            try render(editor, size: CGSize(width: width, height: 960),
                       to: output.appendingPathComponent("page-editor-\(Int(width)).png"))
        }
        print("Passed: page creation, isolated edits, old-note decoding, search, encrypted persistence, cloud payloads, page limits and ordered PDF sheets. PDFs: \(output.path)")
    }

    @MainActor private static func render<V: View>(_ content: V, size: CGSize, to output: URL) throws {
        let view = NSHostingView(rootView: content.font(TrailTypography.body).frame(width: size.width, height: size.height))
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view
        window.orderFront(nil)
        defer { window.orderOut(nil) }
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        view.layoutSubtreeIfNeeded()
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw CocoaError(.fileReadUnknown) }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])!.write(to: output)
    }
}
