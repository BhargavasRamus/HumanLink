import SwiftUI
import ImageIO
import PencilKit
#if os(iOS)
import UIKit
#else
import AppKit
#endif

// Each explicit page break owns a source flow in journal coordinates. Automatic
// fixed sheets below present that flow without rewriting its text or media.
struct JournalNotePage: Codable, Identifiable, Equatable {
    static let maximumPages = 128
    var id = UUID()
    var ink = Data()
    var desktopInk: [InkStroke] = []
    var images: [JournalImage] = []
    var bodyText = ""
    var bodyParagraphStyles: [JournalParagraphRole] = []

    var paperHeight: CGFloat {
        max(JournalTypography.pageHeight(for: bodyText, roles: bodyParagraphStyles, images: images), inkPageHeight)
    }
    var inkPageHeight: CGFloat {
        var inkBottom: CGFloat = desktopInk.map { stroke in
            CGFloat(min((stroke.points.map(\.y).max() ?? 0) + stroke.appearance.width / 2, stroke.verticalClip?.maxY ?? .greatestFiniteMagnitude))
        }.max() ?? 0
        if !ink.isEmpty, let drawing = try? PKDrawing(data: ink), !drawing.bounds.isEmpty {
            inkBottom = max(inkBottom, drawing.bounds.maxY)
        }
        return ceil((inkBottom + TrailLayout.textBottom) / TrailLayout.lineHeight) * TrailLayout.lineHeight
    }
    var isBlank: Bool { bodyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && ink.isEmpty && desktopInk.isEmpty && images.isEmpty }
}

// Automatic sheets are views onto a stored flow, not destructive text/media
// migrations. Existing manual breaks remain separate flows. A whole-row stride
// preserves the relative positions of photos, handwriting and typed baselines.
struct JournalPageSlice: Identifiable {
    struct ID: Hashable {
        let sourcePageID: UUID
        let index: Int
    }

    let sourcePage: JournalNotePage
    let index: Int
    var id: ID { ID(sourcePageID: sourcePage.id, index: index) }
    var sourceOffset: CGFloat { CGFloat(index) * TrailLayout.pageContentHeight }
    var clipRect: CGRect {
        let top: CGFloat = index == 0 ? 0 : TrailLayout.pageContentTop
        return CGRect(x: 0, y: top, width: TrailLayout.pageWidth, height: TrailLayout.pageContentBottom - top)
    }
    var sourceRect: CGRect { clipRect.offsetBy(dx: 0, dy: sourceOffset) }

    func glyphRange(using layout: RuledTextLayout) -> NSRange {
        layout.manager.ensureLayout(for: layout.container)
        let bounds = CGRect(x: 0, y: sourceOffset, width: JournalTypography.textWidth, height: TrailLayout.pageContentHeight)
        let candidates = layout.manager.glyphRange(forBoundingRect: bounds, in: layout.container)
        var result: NSRange?
        layout.manager.enumerateLineFragments(forGlyphRange: candidates) { rect, _, _, range, _ in
            // Bounding-rect queries can include the adjacent touching fragment.
            guard rect.minY >= bounds.minY - 0.001, rect.minY < bounds.maxY - 0.001 else { return }
            result = result.map { NSUnionRange($0, range) } ?? range
        }
        return result ?? NSRange(location: min(candidates.location, layout.manager.numberOfGlyphs), length: 0)
    }

    func textRange(using layout: RuledTextLayout) -> NSRange {
        layout.manager.characterRange(forGlyphRange: glyphRange(using: layout), actualGlyphRange: nil)
    }
}

enum JournalPagination {
    static func slices(for pages: [JournalNotePage]) -> [JournalPageSlice] {
        pages.flatMap { slices(for: $0) }
    }

    static func slices(for page: JournalNotePage, layout suppliedLayout: RuledTextLayout? = nil) -> [JournalPageSlice] {
        let layout = suppliedLayout ?? RuledTextLayout(text: page.bodyText, roles: page.bodyParagraphStyles, images: page.images)
        layout.manager.ensureLayout(for: layout.container)
        var textHeight = layout.manager.usedRect(for: layout.container).maxY
        // A final newline creates a real empty insertion row. Include it so the
        // caret can enter the next sheet before the first character is typed.
        if (page.bodyText.isEmpty || page.bodyText.hasSuffix("\n")), layout.manager.extraLineFragmentTextContainer != nil {
            textHeight = max(textHeight, layout.manager.extraLineFragmentRect.minY + TrailLayout.lineHeight)
        }
        var bottom = TrailLayout.pageContentTop + textHeight
        for image in page.images { bottom = max(bottom, image.y + image.height) }
        for stroke in page.desktopInk {
            if let y = stroke.points.map(\.y).max() { bottom = max(bottom, CGFloat(min(y + stroke.appearance.width / 2, stroke.verticalClip?.maxY ?? .greatestFiniteMagnitude))) }
        }
        if !page.ink.isEmpty, let drawing = try? PKDrawing(data: page.ink), !drawing.bounds.isEmpty {
            bottom = max(bottom, drawing.bounds.maxY)
        }
        // Loaded/saved pages are validated against this existing coordinate
        // limit. Keep malformed coordinates from allocating an enormous array;
        // export still validates the source before drawing any sheets.
        let safeBottom = bottom.isFinite ? min(bottom, JournalSecurityLimits.maximumPageHeight) : TrailLayout.pageContentBottom
        let count = max(1, Int(ceil((safeBottom - TrailLayout.pageContentTop) / TrailLayout.pageContentHeight)))
        return (0..<count).map { JournalPageSlice(sourcePage: page, index: $0) }
    }
}

struct JournalImage: Codable, Identifiable, Equatable {
    var id = UUID()
    var data: Data
    var x: CGFloat
    var y: CGFloat
    var width: CGFloat
    var height: CGFloat

    init(data: Data, maximumWidth: CGFloat = TrailLayout.initialImageWidth,
         maximumHeight: CGFloat = TrailLayout.initialImageHeight) {
        self.data = data
        let size = journalImageSize(data) ?? CGSize(width: 260, height: 200)
        let scale = min(maximumWidth / max(size.width, 1), maximumHeight / max(size.height, 1))
        width = max(1, size.width * scale)
        height = max(1, size.height * scale)
        x = (TrailLayout.pageWidth - width) / 2
        y = (TrailLayout.minimumPageHeight - height) / 2
    }

    mutating func move(to origin: CGPoint, pageHeight: CGFloat = TrailLayout.minimumPageHeight,
                       minimumY: CGFloat = TrailLayout.pageEdgeInset) {
        x = min(max(TrailLayout.pageEdgeInset, origin.x), TrailLayout.pageWidth - TrailLayout.pageEdgeInset - width)
        y = min(max(minimumY, origin.y), max(minimumY, pageHeight - TrailLayout.pageEdgeInset - height))
    }

    mutating func resize(to requestedWidth: CGFloat, pageHeight: CGFloat = TrailLayout.minimumPageHeight) {
        let aspect = height / max(width, 1)
        let maximum = min(TrailLayout.pageWidth - TrailLayout.pageEdgeInset - x, (pageHeight - TrailLayout.pageEdgeInset - y) / aspect)
        width = min(max(TrailLayout.minimumImageWidth, requestedWidth), maximum)
        height = width * aspect
    }
}

func journalPlatformImage(_ data: Data?) -> Image? {
    guard let data, data.count <= JournalSecurityLimits.maximumImageBytes,
          let source = CGImageSourceCreateWithData(data as CFData, nil),
          let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 2048
          ] as CFDictionary) else { return nil }
    #if os(iOS)
    return Image(uiImage: UIImage(cgImage: thumbnail))
    #else
    return Image(nsImage: NSImage(cgImage: thumbnail, size: CGSize(width: thumbnail.width, height: thumbnail.height)))
    #endif
}

private func journalImageSize(_ data: Data) -> CGSize? {
    #if os(iOS)
    return UIImage(data: data)?.size
    #else
    return NSImage(data: data)?.size
    #endif
}

struct JournalPaper: View {
    let theme: TrailTheme

    var body: some View {
        ZStack {
            TrailSurface(theme: theme, isPage: true)
            HStack(spacing: 0) {
                LinearGradient(colors: [theme.paperBindingShade, theme.paper], startPoint: .leading, endPoint: .trailing)
                    .frame(width: TrailLayout.paperBindingWidth)
                Spacer(minLength: 0)
            }
            Canvas { context, size in
                var rules = Path()
                for y in stride(from: TrailLayout.firstRuleY, to: size.height, by: TrailLayout.lineHeight) {
                    rules.move(to: CGPoint(x: TrailLayout.ruleSideInset, y: y))
                    rules.addLine(to: CGPoint(x: size.width - TrailLayout.ruleSideInset, y: y))
                }
                context.stroke(rules, with: .color(TrailTheme.ink.opacity(TrailPalette.ruleOpacity)), lineWidth: TrailLayout.paperRuleWidth)
                var margin = Path()
                let x = theme == .fieldJournal ? TrailLayout.fieldJournalMargin : TrailLayout.expeditionDeskMargin
                margin.move(to: CGPoint(x: x, y: 0))
                margin.addLine(to: CGPoint(x: x, y: size.height))
                context.stroke(margin, with: .color(theme.accent.opacity(TrailPalette.marginOpacity)), lineWidth: TrailLayout.paperMarginWidth)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// Placement and toolbar updates do not change photo pixels. Keep the decoded
// thumbnail with its view instead of decoding it again on each drag or keystroke.
final class JournalImageRaster {
    private var data: Data?
    private var rendered: Image?
    func image(for data: Data) -> Image? {
        if self.data != data {
            self.data = data
            rendered = journalPlatformImage(data)
        }
        return rendered
    }
}

struct JournalImageContent: View {
    let image: JournalImage
    @State private var raster = JournalImageRaster()

    var body: some View {
        raster.image(for: image.data)?
            .resizable().scaledToFit()
            .frame(width: image.width, height: image.height)
    }
}

final class JournalPencilRaster {
    private var ink: Data?
    private var rect: CGRect?
    private var rendered: Image?

    func image(ink: Data, sourceRect: CGRect) -> Image? {
        if self.ink != ink || rect != sourceRect {
            self.ink = ink
            rect = sourceRect
            rendered = nil
            if !ink.isEmpty, sourceRect.width > 0, sourceRect.height > 0,
               let drawing = try? PKDrawing(data: ink), !drawing.bounds.isEmpty,
               drawing.bounds.intersects(sourceRect) {
                let native = drawing.image(from: sourceRect, scale: 2)
                #if os(iOS)
                rendered = Image(uiImage: native)
                #else
                rendered = Image(nsImage: native)
                #endif
            }
        }
        return rendered
    }
}

// PencilKit drawings saved on iPhone/iPad remain visible on Mac too. Render
// only the current source window, preserving all native strokes and masks.
struct JournalPencilDrawing: View {
    let ink: Data
    let sourceRect: CGRect
    @State private var raster = JournalPencilRaster()

    var body: some View {
        raster.image(ink: ink, sourceRect: sourceRect)?
            .resizable()
            .frame(width: sourceRect.width, height: sourceRect.height)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

struct PlacedJournalImage: View {
    @Binding var image: JournalImage
    @Binding var selected: UUID?
    let arranging: Bool
    let theme: TrailTheme
    let save: () -> Void
    var pageHeight: CGFloat = TrailLayout.minimumPageHeight
    var minimumY: CGFloat = TrailLayout.pageEdgeInset
    var delete: () -> Void = {}
    @State private var dragOrigin: CGPoint?
    @State private var resizeWidth: CGFloat?

    var body: some View {
        JournalImageContent(image: image)
            .overlay {
                if arranging && selected == image.id {
                    Rectangle().strokeBorder(theme.accent, lineWidth: 2)
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("journal-page"))
                .onChanged { value in
                    selected = image.id
                    if dragOrigin == nil { dragOrigin = CGPoint(x: image.x, y: image.y) }
                    if let dragOrigin {
                        image.move(to: CGPoint(x: dragOrigin.x + value.translation.width,
                                               y: dragOrigin.y + value.translation.height), pageHeight: pageHeight, minimumY: minimumY)
                    }
                }
                .onEnded { _ in
                    if let dragOrigin, image.x != dragOrigin.x || image.y != dragOrigin.y { TrailFeedback.placedItem() }
                    dragOrigin = nil
                    save()
                })
            .overlay(alignment: .bottomTrailing) {
                if arranging && selected == image.id {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(TrailPalette.onAccent)
                        .frame(width: TrailLayout.imageResizeHandleSize, height: TrailLayout.imageResizeHandleSize)
                        .background(theme.accent, in: Circle())
                        .contentShape(Circle())
                        .offset(x: TrailLayout.imageResizeHandleOffset, y: TrailLayout.imageResizeHandleOffset)
                        .highPriorityGesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("journal-page"))
                            .onChanged { value in
                                if resizeWidth == nil { resizeWidth = image.width }
                                image.resize(to: (resizeWidth ?? image.width) + value.translation.width, pageHeight: pageHeight)
                            }
                            .onEnded { _ in
                                if let resizeWidth, image.width != resizeWidth { TrailFeedback.placedItem() }
                                resizeWidth = nil
                                save()
                            })
                        .accessibilityLabel("Resize image")
                        .accessibilityAdjustableAction { direction in
                            image.resize(to: image.width + (direction == .increment ? 20 : -20), pageHeight: pageHeight)
                            save()
                        }
                }
            }
            .overlay(alignment: .topTrailing) {
                if arranging && selected == image.id {
                    Button(role: .destructive, action: delete) {
                        Image(systemName: "trash")
                            .frame(width: TrailLayout.touchTarget, height: TrailLayout.touchTarget)
                            .background(.regularMaterial, in: Circle())
                    }
                    .buttonStyle(.plain).foregroundStyle(TrailPalette.error)
                    .help("Delete this image").accessibilityLabel("Delete Selected Image")
                }
            }
            .contextMenu {
                if arranging { Button("Delete Image", systemImage: "trash", role: .destructive, action: delete) }
            }
            .position(x: image.x + image.width / 2, y: image.y + image.height / 2)
            .accessibilityLabel("Journal image")
            .accessibilityAction(named: "Delete Image", delete)
    }
}

struct JournalStrokeDrawing: View {
    let strokes: [InkStroke]

    var body: some View {
        Canvas { context, _ in
            for stroke in strokes where !stroke.points.isEmpty {
                let point = stroke.points[0]
                var path = Path()
                path.move(to: CGPoint(x: point.x, y: point.y))
                if stroke.points.count == 1 {
                    path.addLine(to: CGPoint(x: point.x + 0.1, y: point.y))
                } else {
                    for p in stroke.points.dropFirst() { path.addLine(to: CGPoint(x: p.x, y: p.y)) }
                }
                var strokeContext = context
                if let clip = stroke.verticalClip {
                    strokeContext.clip(to: Path(CGRect(x: -100_000, y: clip.minY, width: 200_000, height: max(0, clip.maxY - clip.minY))))
                }
                strokeContext.opacity = stroke.appearance.style.opacity
                strokeContext.stroke(path, with: .color(stroke.appearance.color.color),
                                     style: StrokeStyle(lineWidth: stroke.appearance.width,
                                                        lineCap: .round, lineJoin: .round))
            }
        }
    }
}
