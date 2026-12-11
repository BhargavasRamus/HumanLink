import SwiftUI
import ImageIO
#if os(iOS)
import UIKit
import PencilKit
#else
import AppKit
#endif

// Each sheet owns its text, photos and drawing in the same journal coordinates.
struct JournalNotePage: Codable, Identifiable {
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
            CGFloat((stroke.points.map(\.y).max() ?? 0) + stroke.appearance.width / 2)
        }.max() ?? 0
        #if os(iOS)
        if !ink.isEmpty, let drawing = try? PKDrawing(data: ink), !drawing.bounds.isEmpty {
            inkBottom = max(inkBottom, drawing.bounds.maxY)
        }
        #endif
        return ceil((inkBottom + TrailLayout.textBottom) / TrailLayout.lineHeight) * TrailLayout.lineHeight
    }
    var isBlank: Bool { bodyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && ink.isEmpty && desktopInk.isEmpty && images.isEmpty }
}

struct JournalImage: Codable, Identifiable {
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

    mutating func move(to origin: CGPoint, pageHeight: CGFloat = TrailLayout.minimumPageHeight) {
        x = min(max(TrailLayout.pageEdgeInset, origin.x), TrailLayout.pageWidth - TrailLayout.pageEdgeInset - width)
        y = min(max(TrailLayout.pageEdgeInset, origin.y), pageHeight - TrailLayout.pageEdgeInset - height)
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

struct PlacedJournalImage: View {
    @Binding var image: JournalImage
    @Binding var selected: UUID?
    let arranging: Bool
    let theme: TrailTheme
    let save: () -> Void
    var pageHeight: CGFloat = TrailLayout.minimumPageHeight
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
                                               y: dragOrigin.y + value.translation.height), pageHeight: pageHeight)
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
                strokeContext.opacity = stroke.appearance.style.opacity
                strokeContext.stroke(path, with: .color(stroke.appearance.color.color),
                                     style: StrokeStyle(lineWidth: stroke.appearance.width,
                                                        lineCap: .round, lineJoin: .round))
            }
        }
    }
}
