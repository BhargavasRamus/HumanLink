import AppKit
import SwiftUI
import PencilKit

@main struct JournalPaginationChecks {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        precondition(TrailLayout.fixedSheetHeight == 740 && TrailLayout.pageContentHeight == 672)
        var page = JournalNotePage()
        precondition(JournalPagination.slices(for: page).count == 1)
        page.bodyText = (0..<21).map { "ROW \($0)" }.joined(separator: "\n")
        precondition(JournalPagination.slices(for: page).count == 1, "Exactly 21 rows fit one sheet")
        page.bodyText += "\n"
        precondition(JournalPagination.slices(for: page).count == 2, "The insertion row after a boundary newline starts a new sheet")
        page.bodyText += "END"
        precondition(JournalPagination.slices(for: page).count == 2)

        let samples = [page.bodyText,
                       String(repeating: "An observation around the river, with a wrapping paragraph. ", count: 120),
                       String(repeating: "తెలుగు 日本語 e\u{301} 👩🏽‍💻 🧭\n", count: 90),
                       "\n\n" + String(repeating: "\n", count: 80)]
        for text in samples {
            page.bodyText = text
            page.bodyParagraphStyles = [.title, .subtitle, .quote, .body]
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            let encoded = try encoder.encode(page)
            let layout = RuledTextLayout(text: text, roles: page.bodyParagraphStyles)
            let slices = JournalPagination.slices(for: page, layout: layout)
            let ranges = slices.map { $0.textRange(using: layout) }
            let reconstructed = ranges.map { (text as NSString).substring(with: $0) }.joined()
            precondition(reconstructed == text, "Automatic sheets must preserve every UTF-16 character exactly once")
            let afterPagination = try encoder.encode(page)
            precondition(afterPagination == encoded, "Pagination must not rewrite stored content")
            for (index, slice) in slices.enumerated() {
                precondition(slice.id == JournalPageSlice.ID(sourcePageID: page.id, index: index))
                precondition(slice.sourceOffset == CGFloat(index) * TrailLayout.pageContentHeight)
                precondition(slice.clipRect.maxY == TrailLayout.pageContentBottom)
                if index > 0 { precondition(slices[index - 1].sourceRect.maxY == slice.sourceRect.minY) }
                let glyphs = slice.glyphRange(using: layout)
                layout.manager.enumerateLineFragments(forGlyphRange: glyphs) { rect, _, _, _, _ in
                    let baseline = TrailLayout.textTop + rect.minY + TrailLayout.textBaseline - slice.sourceOffset
                    precondition(baseline >= TrailLayout.firstRuleY && baseline < TrailLayout.pageContentBottom)
                    precondition(abs((baseline - TrailLayout.firstRuleY).truncatingRemainder(dividingBy: TrailLayout.lineHeight)) < 0.001)
                }
            }
            let reopened = try JSONDecoder().decode(JournalNotePage.self, from: encoded)
            precondition(JournalPagination.slices(for: reopened).map(\.id) == slices.map(\.id))
        }

        page = JournalNotePage()
        // A legacy photo straddling the first boundary is partitioned into two
        // source windows without moving or duplicating the original image.
        var image = JournalImage(data: Data())
        image.x = 80; image.y = 660; image.width = 200; image.height = 80
        page.images = [image]
        page.desktopInk = [InkStroke(points: [InkPoint(x: 100, y: 674), InkPoint(x: 100, y: 722)])]
        let original = page
        let slices = JournalPagination.slices(for: page)
        precondition(slices.count == 2 && page == original)
        precondition(slices[0].sourceRect.intersection(CGRect(x: 80, y: 660, width: 200, height: 80)).height == 28)
        precondition(slices[1].sourceRect.intersection(CGRect(x: 80, y: 660, width: 200, height: 80)).height == 52)
        precondition(CGFloat(722) - slices[1].sourceOffset == 50, "Legacy annotation positions follow the same shift as text baselines")
        let cleared = JournalInkPageClear.desktop(page.desktopInk, in: slices[0].sourceRect)
        precondition(cleared.count == 1 && cleared[0].points.first!.y == 688 && cleared[0].points.last!.y == 722,
                     "Clearing a sheet must retain the rest of a crossing stroke")
        let nextOnly = InkStroke(points: [InkPoint(x: 90, y: 695), InkPoint(x: 130, y: 695)])
        let boundedErase = JournalStrokeEraser.removing(from: [nextOnly], start: InkPoint(x: 100, y: 687),
                                                      end: InkPoint(x: 120, y: 687), width: 22, within: slices[0].sourceRect)
        precondition(boundedErase == [nextOnly], "An eraser footprint must not change the adjacent sheet")

        let nativePoints = [PKStrokePoint(location: CGPoint(x: 90, y: 900), timeOffset: 0, size: CGSize(width: 4, height: 4), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2),
                            PKStrokePoint(location: CGPoint(x: 220, y: 900), timeOffset: 1, size: CGSize(width: 4, height: 4), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)]
        let native = PKDrawing(strokes: [PKStroke(ink: PKInk(.pen, color: .black), path: PKStrokePath(controlPoints: nativePoints, creationDate: Date()), transform: .identity, mask: nil)])
        page = JournalNotePage()
        page.ink = native.dataRepresentation()
        precondition(JournalPagination.slices(for: page).count == 2, "Mac must include native iPhone handwriting in pagination")

        let manual = JournalNotePage()
        let withManualBreak = JournalPagination.slices(for: [page, manual])
        precondition(withManualBreak.count == 3 && withManualBreak.last!.id.sourcePageID == manual.id,
                     "Explicit blank sheets remain after generated continuations")
        page = JournalNotePage()
        page.desktopInk = [InkStroke(points: [InkPoint(x: 100, y: 63_900)])]
        let large = JournalPagination.slices(for: Array(repeating: page, count: 2))
        precondition(large.count > JournalNotePage.maximumPages, "The manual page cap must not truncate automatic continuations")
        print("Passed: fixed automatic sheets, Unicode text ranges, ruled baselines, trailing insertion rows, stable identities, legacy media windows, Mac PencilKit and manual breaks.")
    }
}
