import SwiftUI
import UniformTypeIdentifiers
#if os(iOS)
import PencilKit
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
        guard let data = CFDataCreateMutable(nil, 0), let consumer = CGDataConsumer(data: data),
              let context = CGContext(consumer: consumer, mediaBox: nil, [
                kCGPDFContextTitle as String: entry?.title ?? "The Human Trail - \(theme.title)",
                kCGPDFContextCreator as String: "The Human Trail"
              ] as CFDictionary) else { throw ExportError.renderingFailed }
        let renderer = ImageRenderer(content: GoodnotesPage(entry: entry, theme: theme)
            .environment(\.colorScheme, .light)
            .environment(\.displayScale, 2))
        var rendered = false
        renderer.render(rasterizationScale: 2) { size, draw in
            guard size.width > 0, size.height > 0 else { return }
            var box = CGRect(origin: .zero, size: size)
            let mediaBox = withUnsafeBytes(of: &box) { Data($0) }
            context.beginPDFPage([kCGPDFContextMediaBox as String: mediaBox] as CFDictionary)
            draw(context)
            context.endPDFPage()
            rendered = true
        }
        context.closePDF()
        guard rendered else { throw ExportError.renderingFailed }
        return data as Data
    }
}

private struct GoodnotesPage: View {
    let entry: Entry?
    let theme: TrailTheme

    var body: some View {
        let paperHeight = entry?.paperHeight ?? TrailLayout.minimumPageHeight
        VStack(alignment: .leading, spacing: 22) {
            HStack {
                FolioLabel(title: "THE HUMAN TRAIL", color: theme.accent)
                Spacer()
                FolioLabel(title: theme.title.uppercased(), color: theme.accent)
            }
            VStack(alignment: .leading, spacing: 10) {
                Text(entry.map { $0.title.isEmpty ? "Untitled field note" : $0.title } ?? "Field note title")
                    .font(TrailTypography.exportTitle)
                    .foregroundStyle(TrailTheme.ink)
                Text(entry.map { $0.question.isEmpty ? " " : $0.question } ?? "What do you want to find out?")
                    .font(TrailTypography.exportQuestion)
                    .foregroundStyle(TrailTheme.mutedInk)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, minHeight: 76, alignment: .topLeading)
            ZStack {
                JournalPaper(theme: theme)
                if let entry {
                    ForEach(entry.images) { image in
                        JournalImageContent(image: image)
                            .position(x: image.x + image.width / 2, y: image.y + image.height / 2)
                    }
                    JournalTypedContent(text: entry.bodyText, roles: entry.bodyParagraphStyles, images: entry.images, pageHeight: paperHeight)
                    JournalStrokeDrawing(strokes: entry.desktopInk)
                    #if os(iOS)
                    if !entry.ink.isEmpty, let drawing = try? PKDrawing(data: entry.ink) {
                        Image(uiImage: drawing.image(from: CGRect(x: 0, y: 0, width: TrailLayout.pageWidth, height: paperHeight), scale: 2))
                            .resizable().frame(width: TrailLayout.pageWidth, height: paperHeight)
                    }
                    #endif
                }
            }
            .frame(width: TrailLayout.pageWidth, height: paperHeight)
            .clipShape(RoundedRectangle(cornerRadius: TrailLayout.paperCornerRadius))
            .overlay {
                RoundedRectangle(cornerRadius: TrailLayout.paperCornerRadius)
                    .strokeBorder(TrailTheme.ink.opacity(TrailPalette.paperBorderOpacity), lineWidth: TrailLayout.paperBorderWidth)
            }
            FolioLabel(title: "FIELD NOTES  /  OBSERVE. QUESTION. CONNECT.")
        }
        .padding(TrailLayout.exportMargin)
        .frame(width: TrailLayout.pageWidth + 2 * TrailLayout.exportMargin)
        .background(theme.paper)
        .fixedSize(horizontal: false, vertical: true)
        .font(TrailTypography.body)
    }
}
