import SwiftUI
import UniformTypeIdentifiers
import PencilKit
import PDFKit
import ImageIO
#if os(iOS)
import UIKit
#else
import AppKit
#endif

struct GoodnotesDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.pdf] }
    var data: Data

    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.data = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

@MainActor enum GoodnotesExport {
    enum ExportError: LocalizedError {
        case renderingFailed
        var errorDescription: String? { "The journal page could not be exported. Please try again." }
    }

    static func filename(entry: Entry?, theme: TrailTheme) -> String {
        let title = entry.map { $0.title.isEmpty ? "Untitled field note" : $0.title }
            ?? "HumanTrail - \(theme.title) template"
        let invalid = CharacterSet.controlCharacters.union(CharacterSet(charactersIn: "/\\:?<>|*"))
        let name = title.components(separatedBy: invalid).joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "HumanTrail" : String(name.prefix(100))
    }

    static func pdf(entry: Entry?, theme: TrailTheme) throws -> Data {
        if let entry { try JournalSecurityLimits.validate(entry) }
        let title = entry.map { $0.title.isEmpty ? "Untitled field note" : $0.title } ?? "The Human Trail - \(theme.title)"
        guard let data = CFDataCreateMutable(nil, 0), let consumer = CGDataConsumer(data: data),
              let context = CGContext(consumer: consumer, mediaBox: nil, [
                kCGPDFContextTitle as String: title,
                kCGPDFContextSubject as String: entry?.question ?? "Blank journal paper",
                kCGPDFContextCreator as String: "The Human Trail"
              ] as CFDictionary) else { throw ExportError.renderingFailed }
        let sources = entry?.pages ?? [JournalNotePage()]
        let paperSize = CGSize(width: TrailLayout.pageWidth, height: TrailLayout.fixedSheetHeight)
        let renderer = ImageRenderer(content: JournalPaper(theme: theme).frame(width: paperSize.width, height: paperSize.height)
            .environment(\.colorScheme, .light).environment(\.displayScale, 2))
        renderer.scale = 2
        guard let paper = renderer.cgImage else { context.closePDF(); throw ExportError.renderingFailed }
        // Reuse the paper bitmap across sheets. Typed glyphs and desktop ink
        // remain vector content; repeated texture does not bloat long exports.
        for source in sources {
            let layout = RuledTextLayout(text: source.bodyText, roles: source.bodyParagraphStyles, images: source.images)
            let drawing = source.ink.isEmpty ? nil : try? PKDrawing(data: source.ink)
            for sheet in JournalPagination.slices(for: source, layout: layout) {
                var box = CGRect(origin: .zero, size: paperSize)
                let mediaBox = withUnsafeBytes(of: &box) { Data($0) }
                context.beginPDFPage([kCGPDFContextMediaBox as String: mediaBox] as CFDictionary)
                context.draw(paper, in: CGRect(origin: .zero, size: paperSize))
                context.saveGState()
                context.translateBy(x: 0, y: paperSize.height)
                context.scaleBy(x: 1, y: -1)
                context.clip(to: sheet.clipRect)
                for image in source.images where CGRect(x: image.x, y: image.y, width: image.width, height: image.height).intersects(sheet.sourceRect) {
                    if let decoded = decodePhoto(image.data) {
                        drawImage(decoded, in: CGRect(x: image.x, y: image.y - sheet.sourceOffset, width: image.width, height: image.height), context: context)
                    }
                }
                // Native glyphs preserve searchable, sharp type at any PDF zoom.
                #if os(iOS)
                UIGraphicsPushContext(context)
                #else
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
                #endif
                let range = sheet.glyphRange(using: layout)
                let origin = CGPoint(x: TrailLayout.textLeading, y: TrailLayout.textTop - sheet.sourceOffset)
                layout.manager.drawBackground(forGlyphRange: range, at: origin)
                layout.manager.drawGlyphs(forGlyphRange: range, at: origin)
                #if os(iOS)
                UIGraphicsPopContext()
                #else
                NSGraphicsContext.restoreGraphicsState()
                #endif
                for stroke in source.desktopInk where !stroke.points.isEmpty {
                    context.saveGState()
                    if let clip = stroke.verticalClip {
                        context.clip(to: CGRect(x: -100_000, y: clip.minY - sheet.sourceOffset, width: 200_000, height: max(0, clip.maxY - clip.minY)))
                    }
                    #if os(iOS)
                    context.setStrokeColor(UIColor(stroke.appearance.color.color).cgColor)
                    #else
                    context.setStrokeColor(NSColor(stroke.appearance.color.color).cgColor)
                    #endif
                    context.setAlpha(stroke.appearance.style.opacity)
                    context.setLineWidth(stroke.appearance.width)
                    context.setLineCap(.round); context.setLineJoin(.round)
                    let first = stroke.points[0]
                    context.move(to: CGPoint(x: first.x, y: first.y - sheet.sourceOffset))
                    if stroke.points.count == 1 {
                        context.addLine(to: CGPoint(x: first.x + 0.1, y: first.y - sheet.sourceOffset))
                    } else {
                        for point in stroke.points.dropFirst() { context.addLine(to: CGPoint(x: point.x, y: point.y - sheet.sourceOffset)) }
                    }
                    context.strokePath()
                    context.restoreGState()
                }
                if let drawing, !drawing.bounds.intersection(sheet.sourceRect).isEmpty {
                    let image = drawing.image(from: sheet.sourceRect, scale: 2)
                    #if os(iOS)
                    if let cgImage = image.cgImage { drawImage(cgImage, in: sheet.clipRect, context: context) }
                    #else
                    if let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) { drawImage(cgImage, in: sheet.clipRect, context: context) }
                    #endif
                }
                context.restoreGState()
                context.endPDFPage()
            }
        }
        context.closePDF()
        guard let document = PDFDocument(data: data as Data) else { throw ExportError.renderingFailed }
        // Details remain complete without pushing the ruled paper out of shape.
        // A nonprinting note is discoverable in PDF readers; metadata travels
        // with imports even when a reader chooses not to display annotations.
        if let entry, let first = document.page(at: 0) {
            let details = PDFAnnotation(bounds: CGRect(x: TrailLayout.pageWidth - 28, y: TrailLayout.fixedSheetHeight - 28, width: 16, height: 16),
                                        forType: .text, withProperties: nil)
            details.contents = title + (entry.question.isEmpty ? "" : "\n\n" + entry.question)
            details.userName = "Note Details"
            details.shouldPrint = false
            details.shouldDisplay = false
            first.addAnnotation(details)
        }
        guard let result = document.dataRepresentation() else { throw ExportError.renderingFailed }
        return result
    }

    private static func decodePhoto(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 2048
        ] as CFDictionary)
    }

    private static func drawImage(_ image: CGImage, in rect: CGRect, context: CGContext) {
        context.saveGState()
        context.translateBy(x: rect.minX, y: rect.maxY)
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: CGRect(origin: .zero, size: rect.size))
        context.restoreGState()
    }
}
