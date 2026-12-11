import SwiftUI
#if os(iOS)
import UIKit
typealias JournalNativeTextView = UITextView
typealias JournalNativeTextDelegate = UITextViewDelegate
#else
import AppKit
typealias JournalNativeTextView = NSTextView
typealias JournalNativeTextDelegate = NSTextViewDelegate
#endif

enum JournalInputMode: String, CaseIterable {
    case read = "Read", write = "Write", type = "Type"

    var editsPage: Bool { self != .read }
    var capturesInk: Bool { self == .write }
    var icon: String {
        switch self { case .read: "eye"; case .write: "pencil.tip"; case .type: "keyboard" }
    }
}
enum JournalParagraphRole: String, Codable, CaseIterable {
    case title, subtitle, body, quote
    var size: CGFloat {
        switch self { case .title: TrailTypography.journalTitleSize; case .subtitle: TrailTypography.journalSubtitleSize; case .body, .quote: TrailTypography.journalBodySize }
    }
    var fontFace: TrailJournalFontFace {
        switch self { case .title: .bold; case .quote: .italic; case .subtitle, .body: .regular }
    }
    var label: String { "\(rawValue.capitalized) · \(Int(size)) pt" }
}

final class RuledLayoutManager: NSLayoutManager, NSLayoutManagerDelegate {
    override init() { super.init(); delegate = self }
    required init?(coder: NSCoder) { super.init(coder: coder); delegate = self }
    func layoutManager(_ layoutManager: NSLayoutManager,
                       shouldSetLineFragmentRect lineFragmentRect: UnsafeMutablePointer<CGRect>,
                       lineFragmentUsedRect: UnsafeMutablePointer<CGRect>,
                       baselineOffset: UnsafeMutablePointer<CGFloat>,
                       in textContainer: NSTextContainer, forGlyphRange glyphRange: NSRange) -> Bool {
        lineFragmentRect.pointee.size.height = JournalTypography.lineHeight
        lineFragmentUsedRect.pointee.origin.y = lineFragmentRect.pointee.origin.y
        lineFragmentUsedRect.pointee.size.height = JournalTypography.lineHeight
        baselineOffset.pointee = JournalTypography.baseline
        return true
    }
}

final class RuledTextContainer: NSTextContainer {
    override var isSimpleRectangularTextContainer: Bool { imageRects.isEmpty }
    var imageRects: [CGRect] = [] {
        didSet { layoutManager?.textContainerChangedGeometry(self) }
    }
    override func lineFragmentRect(forProposedRect proposedRect: CGRect, at characterIndex: Int,
                                   writingDirection baseWritingDirection: NSWritingDirection,
                                   remaining remainingRect: UnsafeMutablePointer<CGRect>?) -> CGRect {
        guard !imageRects.isEmpty else {
            return super.lineFragmentRect(forProposedRect: proposedRect, at: characterIndex,
                                          writingDirection: baseWritingDirection, remaining: remainingRect)
        }
        remainingRect?.pointee = .zero
        var y = max(0, ceil((proposedRect.minY - 0.001) / JournalTypography.lineHeight) * JournalTypography.lineHeight)
        let height = max(JournalTypography.lineHeight, proposedRect.height)
        while y + height <= size.height {
            // Keep each ruled row in one readable span. Pick the widest available
            // side of the images, then return to full width below them.
            let candidates = fragments(at: y, height: height)
            if let fragment = candidates.max(by: { lhs, rhs in
                if lhs.width != rhs.width { return lhs.width < rhs.width }
                return baseWritingDirection == .rightToLeft ? lhs.minX < rhs.minX : lhs.minX > rhs.minX
            }) { return fragment }
            y += JournalTypography.lineHeight
        }
        return .zero
    }
    private func fragments(at y: CGFloat, height: CGFloat) -> [CGRect] {
        let obstacles = imageRects.filter { $0.minY < y + JournalTypography.lineHeight && $0.maxY > y }.sorted { $0.minX < $1.minX }
        var cursor: CGFloat = 0
        var result: [CGRect] = []
        for obstacle in obstacles {
            if obstacle.minX > cursor { result.append(CGRect(x: cursor, y: y, width: obstacle.minX - cursor, height: height)) }
            cursor = max(cursor, obstacle.maxX)
        }
        if cursor < size.width { result.append(CGRect(x: cursor, y: y, width: size.width - cursor, height: height)) }
        return result
    }
}

final class RuledTextLayout {
    let storage: NSTextStorage
    let manager = RuledLayoutManager()
    let container: RuledTextContainer
    init(text: String, roles: [JournalParagraphRole], images: [JournalImage] = [], height: CGFloat = .greatestFiniteMagnitude) {
        storage = NSTextStorage(attributedString: JournalTypography.attributed(text, roles: roles))
        container = RuledTextContainer(size: CGSize(width: JournalTypography.textWidth, height: height))
        container.lineFragmentPadding = 0
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        updateImages(images)
        manager.ensureLayout(for: container)
    }
    private(set) var imageRects: [CGRect] = []
    func update(text: String, roles: [JournalParagraphRole]) {
        let edit = JournalTypography.edit(from: storage.string, to: text)
        storage.beginEditing()
        if let edit { storage.replaceCharacters(in: edit.oldRange, with: edit.replacement) }
        JournalTypography.applyStyles(to: storage, roles: roles, invalidated: edit?.newRange)
        storage.endEditing()
    }
    func updateImages(_ images: [JournalImage]) {
        let rects = JournalTypography.exclusionRects(for: images)
        guard rects != imageRects else { return }
        imageRects = rects
        container.imageRects = rects
    }
}

enum JournalTypography {
    static let lineHeight = TrailLayout.lineHeight
    static let baseline = TrailLayout.textBaseline
    static let topInset = TrailLayout.textTop
    static let textWidth = TrailLayout.textWidth
    static let roleKey = NSAttributedString.Key("HumanTrailParagraphRole")

    // Exclusions use text-container coordinates and cover whole ruled rows. Merge
    // images per row so tiny gaps between neighbouring photos aren't used for text.
    static func exclusionRects(for images: [JournalImage]) -> [CGRect] {
        let bounds = CGRect(x: 0, y: 0, width: textWidth, height: JournalSecurityLimits.maximumPageHeight)
        let rects = images.filter { $0.x.isFinite && $0.y.isFinite && $0.width.isFinite && $0.height.isFinite }.map { image in
            CGRect(x: image.x - TrailLayout.textLeading, y: image.y - topInset,
                   width: image.width, height: image.height)
                .insetBy(dx: -TrailLayout.imageTextSpacing, dy: -TrailLayout.imageTextSpacing)
                .intersection(bounds)
        }.filter { !$0.isNull && !$0.isEmpty }
        guard let last = rects.map(\.maxY).max() else { return [] }
        var result: [CGRect] = []
        for y in stride(from: CGFloat(0), to: ceil(last / lineHeight) * lineHeight, by: lineHeight) {
            let row = CGRect(x: 0, y: y, width: textWidth, height: lineHeight)
            let obstacles = rects.filter { $0.intersects(row) }.sorted { $0.minX < $1.minX }
            guard !obstacles.isEmpty else { continue }
            var start = obstacles[0].minX
            var end = obstacles[0].maxX
            if start < TrailLayout.minimumTextFlowWidth { start = 0 }
            for obstacle in obstacles.dropFirst() {
                if obstacle.minX - end < TrailLayout.minimumTextFlowWidth { end = max(end, obstacle.maxX) }
                else {
                    result.append(CGRect(x: start, y: y, width: end - start, height: lineHeight))
                    start = obstacle.minX; end = obstacle.maxX
                }
            }
            if textWidth - end < TrailLayout.minimumTextFlowWidth { end = textWidth }
            result.append(CGRect(x: start, y: y, width: end - start, height: lineHeight))
        }
        return result
    }

    private static let presetAttributes = Dictionary(uniqueKeysWithValues: JournalParagraphRole.allCases.map {
        ($0, makeAttributes(for: $0))
    })
    static func attributes(for role: JournalParagraphRole = .body) -> [NSAttributedString.Key: Any] {
        presetAttributes[role]!
    }
    private static func makeAttributes(for role: JournalParagraphRole) -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = lineHeight
        paragraph.maximumLineHeight = lineHeight
        paragraph.paragraphSpacing = 0
        paragraph.paragraphSpacingBefore = 0
        paragraph.lineBreakMode = .byWordWrapping
        if role == .quote { paragraph.firstLineHeadIndent = 16; paragraph.headIndent = 16 }
        let font = TrailTypography.nativeJournal(role.size, face: role.fontFace)
        #if os(iOS)
        let color = UIColor(TrailPalette.primaryText)
        #else
        let color = NSColor(TrailPalette.primaryText)
        #endif
        return [.font: font, .foregroundColor: color, .paragraphStyle: paragraph.copy() as! NSParagraphStyle, roleKey: role.rawValue]
    }
    static func attributed(_ text: String, roles: [JournalParagraphRole]) -> NSAttributedString {
        let result = NSMutableAttributedString(string: text, attributes: attributes())
        let lines = text.components(separatedBy: "\n")
        var position = 0
        for (index, line) in lines.enumerated() {
            let length = (line as NSString).length + (index < lines.count - 1 ? 1 : 0)
            if length > 0 {
                result.setAttributes(attributes(for: index < roles.count ? roles[index] : .body),
                                     range: NSRange(location: position, length: length))
            }
            position += length
        }
        return result
    }
    static func roles(in text: NSAttributedString, fallback: JournalParagraphRole) -> [JournalParagraphRole] {
        var location = 0
        return text.string.components(separatedBy: "\n").map { line in
            defer { location += (line as NSString).length + 1 }
            guard location < text.length,
                  let raw = text.attribute(roleKey, at: location, effectiveRange: nil) as? String,
                  let role = JournalParagraphRole(rawValue: raw) else { return fallback }
            return role
        }
    }
    // Keep TextKit's existing glyph/layout cache when only a small part of a note changes.
    // Ranges use UTF-16, as native text storage does, without splitting a surrogate pair.
    static func edit(from old: String, to new: String) -> (oldRange: NSRange, newRange: NSRange, replacement: String)? {
        guard old != new else { return nil }
        let before = old as NSString, after = new as NSString
        let commonLength = min(before.length, after.length)
        var prefix = 0
        while prefix < commonLength, before.character(at: prefix) == after.character(at: prefix) { prefix += 1 }
        if prefix > 0, prefix < commonLength, (0xDC00...0xDFFF).contains(before.character(at: prefix)) { prefix -= 1 }
        var suffix = 0
        while suffix < commonLength - prefix,
              before.character(at: before.length - suffix - 1) == after.character(at: after.length - suffix - 1) { suffix += 1 }
        if suffix > 0, (0xDC00...0xDFFF).contains(before.character(at: before.length - suffix)) { suffix -= 1 }
        let oldRange = NSRange(location: prefix, length: before.length - prefix - suffix)
        let newRange = NSRange(location: prefix, length: after.length - prefix - suffix)
        return (oldRange, newRange, after.substring(with: newRange))
    }
    static func applyStyles(to storage: NSTextStorage, roles: [JournalParagraphRole], invalidated: NSRange?) {
        let text = storage.string as NSString
        let dirty = invalidated.map { text.paragraphRange(for: $0) }
        var position = 0
        for (index, line) in storage.string.components(separatedBy: "\n").enumerated() {
            let length = (line as NSString).length + (position + (line as NSString).length < text.length ? 1 : 0)
            let range = NSRange(location: position, length: length)
            let role = index < roles.count ? roles[index] : .body
            let needsNormalization = dirty.map { NSIntersectionRange($0, range).length > 0 } == true
            if length > 0, needsNormalization || storage.attribute(roleKey, at: position, effectiveRange: nil) as? String != role.rawValue {
                storage.setAttributes(attributes(for: role), range: range)
            }
            position += length
        }
    }
    static func measuredPageHeight(for text: String, roles: [JournalParagraphRole] = [], images: [JournalImage] = []) -> CGFloat {
        let layout = RuledTextLayout(text: text + "\n ", roles: roles, images: images)
        return measuredPageHeight(for: layout, images: images)
    }
    static func measuredPageHeight(for layout: RuledTextLayout, images: [JournalImage]) -> CGFloat {
        layout.manager.ensureLayout(for: layout.container)
        let height = layout.manager.usedRect(for: layout.container).height
        let imageBottom = (images.map { $0.y + $0.height }.max() ?? 0) + TrailLayout.pageEdgeInset
        return max(TrailLayout.minimumPageHeight, ceil(max(height + 64, imageBottom) / lineHeight) * lineHeight)
    }
    static func pageHeight(for text: String, roles: [JournalParagraphRole] = [], images: [JournalImage] = []) -> CGFloat {
        let proposed = measuredPageHeight(for: text, roles: roles, images: images)
        return min(JournalSecurityLimits.maximumPageHeight, proposed.isFinite ? proposed : TrailLayout.minimumPageHeight)
    }
    static func image(text: String, roles: [JournalParagraphRole], images: [JournalImage], height: CGFloat, pageOffset: CGFloat = 0, renderScale: CGFloat = 2) -> Image? {
        guard !text.isEmpty else { return nil }
        let layout = RuledTextLayout(text: text, roles: roles, images: images)
        return image(layout: layout, height: height, pageOffset: pageOffset, renderScale: renderScale)
    }
    static func image(layout: RuledTextLayout, height: CGFloat, pageOffset: CGFloat = 0, renderScale: CGFloat = 2) -> Image? {
        guard layout.storage.length > 0 else { return nil }
        let boundedHeight = min(JournalSecurityLimits.maximumPageHeight, max(1, height.isFinite ? height : 1))
        let size = CGSize(width: textWidth, height: boundedHeight)
        let preferredScale = renderScale.isFinite ? max(1, renderScale) : 2
        let rasterScale = min(preferredScale, sqrt(JournalSecurityLimits.maximumRasterPixels / (size.width * size.height)))
        let offset = max(0, pageOffset.isFinite ? pageOffset : 0)
        let visible = CGRect(x: 0, y: offset, width: textWidth, height: boundedHeight)
        let range = layout.manager.glyphRange(forBoundingRect: visible, in: layout.container)
        let origin = CGPoint(x: 0, y: -offset)
        #if os(iOS)
        let format = UIGraphicsImageRendererFormat()
        format.scale = rasterScale
        let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            layout.manager.drawBackground(forGlyphRange: range, at: origin)
            layout.manager.drawGlyphs(forGlyphRange: range, at: origin)
        }
        return Image(uiImage: image)
        #else
        let scaled = CGSize(width: size.width * rasterScale, height: size.height * rasterScale)
        let image = NSImage(size: scaled, flipped: true) { _ in
            NSGraphicsContext.current?.cgContext.scaleBy(x: rasterScale, y: rasterScale)
            layout.manager.drawBackground(forGlyphRange: range, at: origin)
            layout.manager.drawGlyphs(forGlyphRange: range, at: origin)
            return true
        }
        return Image(nsImage: image)
        #endif
    }
}

// Owned by one editor, so mode changes reuse the raster and locking releases it.
final class JournalTextRaster {
    private var text: String?
    private var roles: [JournalParagraphRole] = []
    private var bounds: [CGRect] = []
    private var height: CGFloat = 0
    private var pageOffset: CGFloat = 0
    private var renderScale: CGFloat = 0
    private var layout: RuledTextLayout?
    private var rendered: Image?

    func image(text: String, roles: [JournalParagraphRole], images: [JournalImage], height: CGFloat, pageOffset: CGFloat = 0, renderScale: CGFloat = 2) -> Image? {
        let bounds = images.map { CGRect(x: $0.x, y: $0.y, width: $0.width, height: $0.height) }
        let sourceChanged = self.text != text || self.roles != roles || self.bounds != bounds
        if sourceChanged {
            // Keep a layout immutable while a lazy Mac image may still reference it.
            // Moving between sheet windows reuses it; editing creates a new snapshot.
            layout = text.isEmpty ? nil : RuledTextLayout(text: text, roles: roles, images: images)
        }
        if sourceChanged || self.height != height || self.pageOffset != pageOffset || self.renderScale != renderScale {
            self.text = text; self.roles = roles; self.bounds = bounds; self.height = height; self.pageOffset = pageOffset; self.renderScale = renderScale
            rendered = layout.flatMap { JournalTypography.image(layout: $0, height: height, pageOffset: pageOffset, renderScale: renderScale) }
        }
        return rendered
    }
}

struct JournalTypedContent: View, Equatable {
    let text: String
    var roles: [JournalParagraphRole] = []
    var images: [JournalImage] = []
    let pageHeight: CGFloat
    var pageOffset: CGFloat = 0
    var raster: JournalTextRaster? = nil
    var renderScale: CGFloat = 2

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.text == rhs.text && lhs.roles == rhs.roles && lhs.pageHeight == rhs.pageHeight && lhs.pageOffset == rhs.pageOffset && lhs.raster === rhs.raster && lhs.renderScale == rhs.renderScale &&
        lhs.images.map { CGRect(x: $0.x, y: $0.y, width: $0.width, height: $0.height) } ==
        rhs.images.map { CGRect(x: $0.x, y: $0.y, width: $0.width, height: $0.height) }
    }

    private var renderedImage: Image? {
        let height = pageHeight - JournalTypography.topInset - TrailLayout.textBottom
        if let raster { return raster.image(text: text, roles: roles, images: images, height: height, pageOffset: pageOffset, renderScale: renderScale) }
        return JournalTypography.image(text: text, roles: roles, images: images, height: height, pageOffset: pageOffset, renderScale: renderScale)
    }

    var body: some View {
        renderedImage?
            .resizable()
            .frame(width: JournalTypography.textWidth, height: pageHeight - JournalTypography.topInset - TrailLayout.textBottom)
            .frame(width: TrailLayout.pageWidth, height: pageHeight, alignment: .topLeading)
            .offset(x: TrailLayout.textLeading, y: JournalTypography.topInset)
            .allowsHitTesting(false)
            .accessibilityRepresentation { Text(text) }
            .accessibilityHidden(text.isEmpty)
    }
}

#if os(iOS)
struct JournalTypingView: UIViewRepresentable {
    @Binding var text: String
    @Binding var roles: [JournalParagraphRole]
    @Binding var role: JournalParagraphRole
    var images: [JournalImage] = []
    var renderScale: CGFloat = 2
    let save: () -> Void
    var pageOffset: CGFloat = 0
    var pageHeight: CGFloat = TrailLayout.minimumPageHeight
    var selectionChanged: (Int) -> Void = { _ in }
    var onEdit: ((String, [JournalParagraphRole]) -> Void)? = nil
    func makeCoordinator() -> JournalTextCoordinator { JournalTextCoordinator(self) }
    func makeUIView(context: Context) -> UITextView {
        let layout = RuledTextLayout(text: text, roles: roles, images: images)
        context.coordinator.layout = layout
        let view = JournalPaperTextView(frame: .zero, textContainer: layout.container)
        view.requestedRenderScale = renderScale
        view.backgroundColor = .clear
        view.isScrollEnabled = false
        view.textContainerInset = .zero
        view.textContainer.widthTracksTextView = false
        view.textContainer.heightTracksTextView = false
        view.contentInsetAdjustmentBehavior = .never
        view.showPage(at: pageOffset)
        view.typingAttributes = JournalTypography.attributes(for: role)
        view.accessibilityLabel = "Journal text"
        view.delegate = context.coordinator
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(JournalTextCoordinator.tapPaper(_:)))
        tap.cancelsTouchesInView = false
        tap.delegate = context.coordinator
        view.addGestureRecognizer(tap)
        return view
    }
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        // The paper is scaled by SwiftUI. UIKit must keep its logical 520 pt
        // text width rather than expanding to the text view's intrinsic size.
        CGSize(width: JournalTypography.textWidth, height: proposal.height ?? pageHeight)
    }
    func updateUIView(_ view: UITextView, context: Context) {
        (view as? JournalPaperTextView)?.requestedRenderScale = renderScale
        context.coordinator.update(self, view: view)
    }
    static func dismantleUIView(_ view: UITextView, coordinator: JournalTextCoordinator) {
        view.resignFirstResponder()
    }
}

final class JournalPaperTextView: UITextView {
    // Magnified paper needs matching backing density, while keeping logical coordinates.
    var requestedRenderScale: CGFloat = 2 {
        didSet { if oldValue != requestedRenderScale { setNeedsLayout() } }
    }
    private var fixedPageOffset: CGFloat?
    func showPage(at offset: CGFloat) {
        fixedPageOffset = max(0, offset.isFinite ? offset : 0)
        setContentOffset(CGPoint(x: 0, y: fixedPageOffset!), animated: false)
    }
    override var contentOffset: CGPoint {
        get { super.contentOffset }
        set { super.contentOffset = fixedPageOffset.map { CGPoint(x: 0, y: $0) } ?? newValue }
    }
    override func setContentOffset(_ contentOffset: CGPoint, animated: Bool) {
        super.setContentOffset(fixedPageOffset.map { CGPoint(x: 0, y: $0) } ?? contentOffset,
                               animated: fixedPageOffset == nil && animated)
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        if let fixedPageOffset, abs(super.contentOffset.y - fixedPageOffset) > 0.01 || super.contentOffset.x != 0 {
            super.setContentOffset(CGPoint(x: 0, y: fixedPageOffset), animated: false)
        }
        let scale = requestedRenderScale.isFinite ? max(1, requestedRenderScale) : 2
        func updateLayer(_ layer: CALayer) {
            if layer.contentsScale != scale { layer.contentsScale = scale; layer.setNeedsDisplay() }
            layer.sublayers?.forEach(updateLayer)
        }
        func updateView(_ view: UIView) {
            if view.contentScaleFactor != scale { view.contentScaleFactor = scale; view.setNeedsDisplay() }
            view.subviews.forEach(updateView)
        }
        updateView(self)
        updateLayer(layer)
    }
    override func scrollRangeToVisible(_ range: NSRange) {
        if fixedPageOffset == nil { super.scrollRangeToVisible(range) }
    }
}
#else
struct JournalTypingView: NSViewRepresentable {
    @Binding var text: String
    @Binding var roles: [JournalParagraphRole]
    @Binding var role: JournalParagraphRole
    var images: [JournalImage] = []
    var renderScale: CGFloat = 2
    let save: () -> Void
    var pageOffset: CGFloat = 0
    var pageHeight: CGFloat = TrailLayout.minimumPageHeight
    var selectionChanged: (Int) -> Void = { _ in }
    var onEdit: ((String, [JournalParagraphRole]) -> Void)? = nil
    func makeCoordinator() -> JournalTextCoordinator { JournalTextCoordinator(self) }
    func makeNSView(context: Context) -> NSTextView {
        let layout = RuledTextLayout(text: text, roles: roles, images: images)
        context.coordinator.layout = layout
        let view = JournalPaperTextView(frame: .zero, textContainer: layout.container)
        view.placeCaret = { [weak coordinator = context.coordinator] view, point in coordinator?.placeCaret(on: view, at: point) }
        view.drawsBackground = false
        view.isRichText = true
        view.allowsUndo = true
        view.importsGraphics = false
        view.usesFontPanel = false
        view.textContainerInset = .zero
        view.textContainer?.widthTracksTextView = false
        view.textContainer?.heightTracksTextView = false
        view.isHorizontallyResizable = false
        view.isVerticallyResizable = false
        view.wantsLayer = true
        view.layer?.masksToBounds = true
        view.showPage(at: pageOffset)
        view.typingAttributes = JournalTypography.attributes(for: role)
        view.setAccessibilityLabel("Journal text")
        view.delegate = context.coordinator
        return view
    }
    func updateNSView(_ view: NSTextView, context: Context) { context.coordinator.update(self, view: view) }
    static func dismantleNSView(_ view: NSTextView, coordinator: JournalTextCoordinator) {
        if view.window?.firstResponder === view { view.window?.makeFirstResponder(nil) }
    }
}

final class JournalPaperTextView: NSTextView {
    var placeCaret: ((NSTextView, CGPoint) -> Void)?
    private var fixedPageOffset: CGFloat?
    func showPage(at offset: CGFloat) {
        fixedPageOffset = max(0, offset.isFinite ? offset : 0)
        super.setBoundsOrigin(NSPoint(x: 0, y: fixedPageOffset!))
        needsDisplay = true
    }
    override func setBoundsOrigin(_ newOrigin: NSPoint) {
        super.setBoundsOrigin(fixedPageOffset.map { NSPoint(x: 0, y: $0) } ?? newOrigin)
    }
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        if let fixedPageOffset { super.setBoundsOrigin(NSPoint(x: 0, y: fixedPageOffset)) }
    }
    override func scrollRangeToVisible(_ range: NSRange) {
        if fixedPageOffset == nil { super.scrollRangeToVisible(range) }
    }
    override func mouseDown(with event: NSEvent) {
        placeCaret?(self, convert(event.locationInWindow, from: nil))
        super.mouseDown(with: event)
    }
}
#endif

final class JournalTextCoordinator: NSObject, JournalNativeTextDelegate {
    var parent: JournalTypingView
    var layout: RuledTextLayout?
    private var applying = false
    private var lastRole: JournalParagraphRole
    private var appliedText: String
    private var appliedRoles: [JournalParagraphRole]
    private var pendingEditRange: NSRange?
    private var displayedPageOffset: CGFloat?
    private var expectedProgrammaticSelection: NSRange?
    private var reportedPage: Int?
    init(_ parent: JournalTypingView) {
        self.parent = parent; lastRole = parent.role
        appliedText = parent.text; appliedRoles = parent.roles
    }

    private func isComposing(_ view: JournalNativeTextView) -> Bool {
        #if os(iOS)
        return view.markedTextRange != nil
        #else
        return view.hasMarkedText()
        #endif
    }

    private func selection(_ view: JournalNativeTextView) -> NSRange {
        #if os(iOS)
        return view.selectedRange
        #else
        return view.selectedRange()
        #endif
    }
    private func select(_ range: NSRange, view: JournalNativeTextView) {
        #if os(iOS)
        view.selectedRange = range
        #else
        view.setSelectedRange(range)
        #endif
    }
    func update(_ parent: JournalTypingView, view: JournalNativeTextView) {
        self.parent = parent
        guard let storage = layout?.storage else { return }
        if isComposing(view) {
            let navigated = displayedPageOffset.map { $0 != parent.pageOffset } ?? false
            guard appliedText != parent.text || appliedRoles != parent.roles || navigated else { return }
            // A real model replacement ends composition before applying the newer
            // contents. Explicit page navigation also commits composition so
            // the text viewport and the sheet's photos/ink cannot diverge.
            // Ordinary toolbar updates leave marked text untouched.
            applying = true
            view.unmarkText()
            applying = false
            pendingEditRange = nil
        }
        layout?.updateImages(parent.images)
        applying = true
        defer { applying = false }
        if appliedText != parent.text || appliedRoles != parent.roles {
            let range = selection(view)
            layout?.update(text: parent.text, roles: parent.roles)
            appliedText = parent.text; appliedRoles = parent.roles
            select(NSRange(location: min(range.location, storage.length), length: 0), view: view)
        }
        if lastRole != parent.role {
            lastRole = parent.role
            let range = (storage.string as NSString).paragraphRange(for: selection(view))
            if range.length > 0 { storage.setAttributes(JournalTypography.attributes(for: parent.role), range: range) }
            view.typingAttributes = JournalTypography.attributes(for: parent.role)
            let roles = JournalTypography.roles(in: storage, fallback: parent.role)
            appliedRoles = roles
            DispatchQueue.main.async { [weak self, parent] in
                guard let self, self.appliedRoles == roles, self.layout?.storage.string == parent.text else { return }
                if let onEdit = parent.onEdit { onEdit(parent.text, roles) }
                else { parent.roles = roles }
                parent.save()
            }
        } else {
            view.typingAttributes = JournalTypography.attributes(for: parent.role)
        }
        updateViewport(view)
    }
    private func changed(_ view: JournalNativeTextView) {
        guard !applying, let storage = layout?.storage else { return }
        applying = true
        let roles = JournalTypography.roles(in: storage, fallback: parent.role)
        if !isComposing(view) {
            // Use the actual replacement range: rich paste can change attributes
            // even where the replacement characters match the previous text.
            let fullRange = NSRange(location: 0, length: storage.length)
            var dirty = fullRange
            if let pendingEditRange, pendingEditRange.location <= storage.length,
               pendingEditRange.length <= storage.length - pendingEditRange.location {
                dirty = pendingEditRange
                if let edit = JournalTypography.edit(from: appliedText, to: storage.string) {
                    dirty = NSUnionRange(dirty, edit.newRange)
                }
            }
            storage.beginEditing()
            JournalTypography.applyStyles(to: storage, roles: roles, invalidated: dirty)
            storage.endEditing()
            view.typingAttributes = JournalTypography.attributes(for: parent.role)
        }
        pendingEditRange = nil
        // Publish raw composition without reformatting it, so saving and sync see
        // local edits and a late composition callback cannot revive stale text.
        appliedText = storage.string; appliedRoles = roles
        if let onEdit = parent.onEdit { onEdit(storage.string, roles) }
        else { parent.text = storage.string; parent.roles = roles }
        updateViewport(view)
        applying = false
        parent.save()
        if !isComposing(view) { reportSelectionPage(view, force: true) }
    }
    private func caretY(in view: JournalNativeTextView) -> CGFloat {
        guard let layout else { return 0 }
        layout.manager.ensureLayout(for: layout.container)
        let range = selection(view)
        let location = min(layout.storage.length, range.location + range.length)
        if location == layout.storage.length, layout.manager.extraLineFragmentTextContainer != nil {
            return layout.manager.extraLineFragmentRect.minY
        }
        guard layout.storage.length > 0, layout.manager.numberOfGlyphs > 0 else { return 0 }
        let glyph = layout.manager.glyphIndexForCharacter(at: min(location, layout.storage.length - 1))
        return layout.manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY
    }
    private func updateViewport(_ view: JournalNativeTextView) {
        guard !isComposing(view), let layout else { return }
        let offset = max(0, parent.pageOffset.isFinite ? parent.pageOffset : 0)
        let changed = displayedPageOffset != offset
        #if os(iOS)
        if let view = view as? JournalPaperTextView { view.showPage(at: offset) }
        else { view.setContentOffset(CGPoint(x: 0, y: offset), animated: false) }
        #else
        if let view = view as? JournalPaperTextView { view.showPage(at: offset) }
        else { view.setBoundsOrigin(NSPoint(x: 0, y: offset)) }
        #endif
        guard changed else { return }
        displayedPageOffset = offset
        let page = Int(floor(offset / TrailLayout.pageContentHeight))
        if Int(floor(caretY(in: view) / TrailLayout.pageContentHeight)) != page {
            let visible = CGRect(x: 0, y: offset, width: JournalTypography.textWidth, height: TrailLayout.pageContentHeight)
            let glyphs = layout.manager.glyphRange(forBoundingRect: visible, in: layout.container)
            var location = layout.storage.length
            layout.manager.enumerateLineFragments(forGlyphRange: glyphs) { rect, _, _, range, stop in
                if rect.minY >= offset - 0.01 {
                    location = layout.manager.characterIndexForGlyph(at: range.location)
                    stop.pointee = true
                }
            }
            let target = NSRange(location: location, length: 0)
            expectedProgrammaticSelection = target
            select(target, view: view)
        } else {
            expectedProgrammaticSelection = selection(view)
        }
        reportedPage = page
        let selected = selection(view)
        if layout.storage.length > 0 {
            let location = min(selected.location, layout.storage.length - 1)
            if let raw = layout.storage.attribute(JournalTypography.roleKey, at: location, effectiveRange: nil) as? String,
               let role = JournalParagraphRole(rawValue: raw) {
                view.typingAttributes = JournalTypography.attributes(for: role)
                let previousRole = parent.role
                // Selection changed during updateNS/UIView; mirror its style after
                // this update without treating navigation as a formatting edit.
                DispatchQueue.main.async { [weak self, weak view] in
                    guard let self, let view, !self.isComposing(view), self.displayedPageOffset == offset,
                          self.selection(view) == selected, self.pendingEditRange == nil,
                          self.parent.role == previousRole || self.parent.role == role else { return }
                    self.lastRole = role
                    self.parent.role = role
                    view.typingAttributes = JournalTypography.attributes(for: role)
                }
            }
        }
    }
    private func reportSelectionPage(_ view: JournalNativeTextView, force: Bool = false) {
        guard !isComposing(view) else { return }
        let page = max(0, Int(floor(caretY(in: view) / TrailLayout.pageContentHeight)))
        if force || reportedPage != page {
            reportedPage = page
            parent.selectionChanged(page)
        }
    }
    private func willReplace(_ range: NSRange, with replacement: String?) {
        guard !applying else { return }
        let edited = NSRange(location: range.location, length: replacement.map { ($0 as NSString).length } ?? range.length)
        pendingEditRange = pendingEditRange.map { NSUnionRange($0, edited) } ?? edited
    }
    // Clicking an unused ruled row adds real empty paragraphs, so its position
    // survives reopening and uses the same layout when exported.
    func placeCaret(on view: JournalNativeTextView, at point: CGPoint) {
        guard !applying, let layout, point.x >= 0, point.x <= JournalTypography.textWidth,
              point.y >= 0, !layout.imageRects.contains(where: { $0.contains(point) }) else { return }
        let target = floor(point.y / JournalTypography.lineHeight) * JournalTypography.lineHeight
        layout.manager.ensureLayout(for: layout.container)
        func lastRow() -> CGFloat {
            if layout.manager.extraLineFragmentTextContainer != nil { return layout.manager.extraLineFragmentRect.minY }
            let count = layout.manager.numberOfGlyphs
            return count > 0 ? layout.manager.lineFragmentRect(forGlyphAt: count - 1, effectiveRange: nil).minY : 0
        }
        guard target > lastRow() else { return }
        applying = true
        for _ in 0...Int(target / JournalTypography.lineHeight) {
            if lastRow() >= target { break }
            layout.storage.append(NSAttributedString(string: "\n", attributes: JournalTypography.attributes(for: parent.role)))
            layout.manager.ensureLayout(for: layout.container)
        }
        select(NSRange(location: layout.storage.length, length: 0), view: view)
        applying = false
        changed(view)
    }
    private func selectionChanged(_ view: JournalNativeTextView) {
        guard !applying, !isComposing(view), let storage = layout?.storage else { return }
        let selected = selection(view)
        if expectedProgrammaticSelection == selected {
            expectedProgrammaticSelection = nil
            return
        }
        expectedProgrammaticSelection = nil
        if pendingEditRange == nil, storage.string == appliedText { reportSelectionPage(view) }
        guard storage.length > 0 else { return }
        let location = min(selection(view).location, storage.length - 1)
        if let raw = storage.attribute(JournalTypography.roleKey, at: location, effectiveRange: nil) as? String,
           let role = JournalParagraphRole(rawValue: raw) {
            lastRole = role
            parent.role = role
        }
    }
    #if os(iOS)
    func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
        willReplace(range, with: text)
        return true
    }
    func textViewDidChange(_ textView: UITextView) { changed(textView) }
    func textViewDidChangeSelection(_ textView: UITextView) { selectionChanged(textView) }
    #else
    func textView(_ textView: NSTextView, shouldChangeTextIn affectedCharRange: NSRange, replacementString: String?) -> Bool {
        willReplace(affectedCharRange, with: replacementString)
        return true
    }
    func textDidChange(_ notification: Notification) { if let view = notification.object as? NSTextView { changed(view) } }
    func textViewDidChangeSelection(_ notification: Notification) { if let view = notification.object as? NSTextView { selectionChanged(view) } }
    #endif
}

#if os(iOS)
extension JournalTextCoordinator: UIGestureRecognizerDelegate {
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool { true }
    @objc func tapPaper(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended, let view = recognizer.view as? UITextView else { return }
        placeCaret(on: view, at: recognizer.location(in: view))
    }
}
#endif
