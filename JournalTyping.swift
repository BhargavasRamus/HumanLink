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

enum JournalInputMode: String, CaseIterable { case write = "Write", type = "Type" }
enum JournalParagraphRole: String, Codable, CaseIterable {
    case title, subtitle, body, quote
    var size: CGFloat {
        switch self { case .title: TrailTypography.journalTitleSize; case .subtitle: TrailTypography.journalSubtitleSize; case .body, .quote: TrailTypography.journalBodySize }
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

final class RuledTextLayout {
    let storage: NSTextStorage
    let manager = RuledLayoutManager()
    let container: NSTextContainer
    init(text: String, roles: [JournalParagraphRole], height: CGFloat = .greatestFiniteMagnitude) {
        storage = NSTextStorage(attributedString: JournalTypography.attributed(text, roles: roles))
        container = NSTextContainer(size: CGSize(width: JournalTypography.textWidth, height: height))
        container.lineFragmentPadding = 0
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        manager.ensureLayout(for: container)
    }
}

enum JournalTypography {
    static let lineHeight = TrailLayout.lineHeight
    static let baseline = TrailLayout.textBaseline
    static let topInset = TrailLayout.textTop
    static let textWidth = TrailLayout.textWidth
    static let roleKey = NSAttributedString.Key("HumanTrailParagraphRole")

    static func attributes(for role: JournalParagraphRole = .body) -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = lineHeight
        paragraph.maximumLineHeight = lineHeight
        paragraph.paragraphSpacing = 0
        paragraph.paragraphSpacingBefore = 0
        paragraph.lineBreakMode = .byWordWrapping
        if role == .quote { paragraph.firstLineHeadIndent = 16; paragraph.headIndent = 16 }
        let face: TrailFontFace = role == .title ? .bold : role == .subtitle ? .medium : role == .quote ? .italic : .regular
        let font = TrailTypography.native(role.size, face: face)
        #if os(iOS)
        let color = UIColor(TrailPalette.primaryText)
        #else
        let color = NSColor(TrailPalette.primaryText)
        #endif
        return [.font: font, .foregroundColor: color, .paragraphStyle: paragraph, roleKey: role.rawValue]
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
    static func pageHeight(for text: String, roles: [JournalParagraphRole] = []) -> CGFloat {
        let layout = RuledTextLayout(text: text + "\n ", roles: roles)
        let height = layout.manager.usedRect(for: layout.container).height
        return max(TrailLayout.minimumPageHeight, ceil((height + 64) / lineHeight) * lineHeight)
    }
    static func image(text: String, roles: [JournalParagraphRole], height: CGFloat) -> Image? {
        guard !text.isEmpty else { return nil }
        let size = CGSize(width: textWidth, height: height)
        let layout = RuledTextLayout(text: text, roles: roles, height: height)
        let range = layout.manager.glyphRange(for: layout.container)
        #if os(iOS)
        let image = UIGraphicsImageRenderer(size: size).image { _ in
            layout.manager.drawBackground(forGlyphRange: range, at: .zero)
            layout.manager.drawGlyphs(forGlyphRange: range, at: .zero)
        }
        return Image(uiImage: image)
        #else
        let image = NSImage(size: size, flipped: true) { _ in
            layout.manager.drawBackground(forGlyphRange: range, at: .zero)
            layout.manager.drawGlyphs(forGlyphRange: range, at: .zero)
            return true
        }
        return Image(nsImage: image)
        #endif
    }
}

struct JournalTypedContent: View {
    let text: String
    var roles: [JournalParagraphRole] = []
    let pageHeight: CGFloat
    var body: some View {
        JournalTypography.image(text: text, roles: roles, height: pageHeight - JournalTypography.topInset - TrailLayout.textBottom)?
            .resizable()
            .frame(width: JournalTypography.textWidth, height: pageHeight - JournalTypography.topInset - TrailLayout.textBottom)
            .frame(width: TrailLayout.pageWidth, height: pageHeight, alignment: .topLeading)
            .offset(x: TrailLayout.textLeading, y: JournalTypography.topInset)
            .allowsHitTesting(false)
    }
}

#if os(iOS)
struct JournalTypingView: UIViewRepresentable {
    @Binding var text: String
    @Binding var roles: [JournalParagraphRole]
    @Binding var role: JournalParagraphRole
    let save: () -> Void
    func makeCoordinator() -> JournalTextCoordinator { JournalTextCoordinator(self) }
    func makeUIView(context: Context) -> UITextView {
        let layout = RuledTextLayout(text: text, roles: roles)
        context.coordinator.layout = layout
        let view = UITextView(frame: .zero, textContainer: layout.container)
        view.backgroundColor = .clear
        view.isScrollEnabled = false
        view.textContainerInset = .zero
        view.typingAttributes = JournalTypography.attributes(for: role)
        view.accessibilityLabel = "Journal text"
        view.delegate = context.coordinator
        return view
    }
    func updateUIView(_ view: UITextView, context: Context) { context.coordinator.update(self, view: view) }
}
#else
struct JournalTypingView: NSViewRepresentable {
    @Binding var text: String
    @Binding var roles: [JournalParagraphRole]
    @Binding var role: JournalParagraphRole
    let save: () -> Void
    func makeCoordinator() -> JournalTextCoordinator { JournalTextCoordinator(self) }
    func makeNSView(context: Context) -> NSTextView {
        let layout = RuledTextLayout(text: text, roles: roles)
        context.coordinator.layout = layout
        let view = NSTextView(frame: .zero, textContainer: layout.container)
        view.drawsBackground = false
        view.isRichText = true
        view.importsGraphics = false
        view.usesFontPanel = false
        view.textContainerInset = .zero
        view.textContainer?.widthTracksTextView = true
        view.isHorizontallyResizable = false
        view.isVerticallyResizable = false
        view.typingAttributes = JournalTypography.attributes(for: role)
        view.setAccessibilityLabel("Journal text")
        view.delegate = context.coordinator
        return view
    }
    func updateNSView(_ view: NSTextView, context: Context) { context.coordinator.update(self, view: view) }
}
#endif

final class JournalTextCoordinator: NSObject, JournalNativeTextDelegate {
    var parent: JournalTypingView
    var layout: RuledTextLayout?
    private var applying = false
    private var lastRole: JournalParagraphRole
    init(_ parent: JournalTypingView) { self.parent = parent; lastRole = parent.role }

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
        applying = true
        defer { applying = false }
        if storage.string != parent.text || JournalTypography.roles(in: storage, fallback: parent.role) != parent.roles {
            let range = selection(view)
            storage.setAttributedString(JournalTypography.attributed(parent.text, roles: parent.roles))
            select(NSRange(location: min(range.location, storage.length), length: 0), view: view)
        }
        if lastRole != parent.role {
            lastRole = parent.role
            let range = (storage.string as NSString).paragraphRange(for: selection(view))
            if range.length > 0 { storage.setAttributes(JournalTypography.attributes(for: parent.role), range: range) }
            view.typingAttributes = JournalTypography.attributes(for: parent.role)
            let roles = JournalTypography.roles(in: storage, fallback: parent.role)
            DispatchQueue.main.async { [parent] in parent.roles = roles; parent.save() }
        } else {
            view.typingAttributes = JournalTypography.attributes(for: parent.role)
        }
    }
    private func changed(_ view: JournalNativeTextView) {
        guard !applying, let storage = layout?.storage else { return }
        applying = true
        let range = selection(view)
        let roles = JournalTypography.roles(in: storage, fallback: parent.role)
        // Normalize pasted text to the fixed journal presets.
        storage.setAttributedString(JournalTypography.attributed(storage.string, roles: roles))
        select(NSRange(location: min(range.location, storage.length), length: 0), view: view)
        view.typingAttributes = JournalTypography.attributes(for: parent.role)
        parent.text = storage.string
        parent.roles = roles
        applying = false
        parent.save()
    }
    private func selectionChanged(_ view: JournalNativeTextView) {
        guard !applying, let storage = layout?.storage, storage.length > 0 else { return }
        let location = min(selection(view).location, storage.length - 1)
        if let raw = storage.attribute(JournalTypography.roleKey, at: location, effectiveRange: nil) as? String,
           let role = JournalParagraphRole(rawValue: raw) {
            lastRole = role
            parent.role = role
        }
    }
    #if os(iOS)
    func textViewDidChange(_ textView: UITextView) { changed(textView) }
    func textViewDidChangeSelection(_ textView: UITextView) { selectionChanged(textView) }
    #else
    func textDidChange(_ notification: Notification) { if let view = notification.object as? NSTextView { changed(view) } }
    func textViewDidChangeSelection(_ notification: Notification) { if let view = notification.object as? NSTextView { selectionChanged(view) } }
    #endif
}
