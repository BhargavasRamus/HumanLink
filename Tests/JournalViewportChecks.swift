import AppKit
import SwiftUI

@main struct JournalViewportChecks {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        let fixture = ViewportFixture()
        let host = NSHostingView(rootView: ViewportEditor(fixture: fixture))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 672),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }
        settle(host)
        let view = descendants(host).compactMap { $0 as? JournalPaperTextView }.first!
        view.allowsUndo = true
        precondition(window.makeFirstResponder(view), "The native editor must accept keyboard focus")
        let coordinator = view.delegate as! JournalTextCoordinator
        let original = fixture.page.bodyText
        let undo = view.undoManager!
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        view.insertText(" EDIT", replacementRange: NSRange(location: 14, length: 0))
        undo.endUndoGrouping()
        settle(host)
        precondition(fixture.page.bodyText != original && fixture.atomicEdits > 0)

        fixture.lastPage = nil
        fixture.offset = TrailLayout.pageContentHeight
        settle(host)
        let retained = descendants(host).compactMap { $0 as? JournalPaperTextView }.first!
        precondition(retained === view && window.firstResponder === view,
                     "Derived sheet navigation must retain native text storage, Undo and keyboard focus")
        precondition(view.string == fixture.page.bodyText && view.bounds.origin.y == TrailLayout.pageContentHeight)
        precondition(view.textContainerOrigin == .zero, "The viewport must translate source coordinates without moving the text origin")
        let selected = view.selectedRange()
        precondition((view.string as NSString).substring(from: selected.location).hasPrefix("Observation 22."),
                     "Explicit sheet navigation must place the caret near its first existing row")
        precondition(fixture.role == .quote && view.typingAttributes[JournalTypography.roleKey] as? String == JournalParagraphRole.quote.rawValue,
                     "A destination paragraph must retain its style when typing immediately after navigation")
        precondition(fixture.lastPage == nil, "Programmatic navigation must not trigger a stale selection callback")

        undo.undo()
        settle(host)
        precondition(fixture.page.bodyText == original, "Undo must reach an edit made before navigating to another derived sheet")
        undo.redo()
        settle(host)
        precondition(fixture.page.bodyText.contains(" EDIT"), "Redo must retain source-wide editing history")

        fixture.offset = TrailLayout.pageContentHeight
        settle(host)
        undo.beginUndoGrouping()
        view.setMarkedText("に", selectedRange: NSRange(location: 1, length: 0), replacementRange: view.selectedRange())
        coordinator.textDidChange(Notification(name: NSText.didChangeNotification, object: view))
        settle(host)
        precondition(view.hasMarkedText() && view.bounds.origin.y == TrailLayout.pageContentHeight,
                     "Ordinary model updates must preserve composition and its viewport")
        fixture.offset = 0
        settle(host)
        precondition(!view.hasMarkedText() && view.bounds.origin.y == 0,
                     "Explicit sheet navigation must commit composition and keep text aligned with the sheet")
        view.unmarkText()
        coordinator.textDidChange(Notification(name: NSText.didChangeNotification, object: view))
        undo.endUndoGrouping()
        settle(host)
        precondition(!view.hasMarkedText() && view.bounds.origin.y == 0 && fixture.page.bodyText.contains("に"))

        fixture.page.bodyText = "A short typed thought."
        fixture.page.bodyParagraphStyles = [.body]
        fixture.offset = 2 * TrailLayout.pageContentHeight
        fixture.lastPage = nil
        let beforeEmptyNavigation = fixture.page.bodyText
        settle(host)
        precondition(fixture.page.bodyText == beforeEmptyNavigation && fixture.lastPage == nil,
                     "Navigating to an empty source band must neither add padding nor snap to an earlier sheet")
        undo.beginUndoGrouping()
        coordinator.placeCaret(on: view, at: CGPoint(x: 100, y: 2 * TrailLayout.pageContentHeight + 64))
        view.insertText("A later observation", replacementRange: view.selectedRange())
        undo.endUndoGrouping()
        settle(host)
        precondition(fixture.lastPage == 2 && fixture.page.bodyText.contains("A later observation"),
                     "Clicking an empty row must create a persistent source position on that sheet")

        try checkRasterWindow()
        print("Passed: fixed native source viewport, source-wide Undo/Redo, retained keyboard, safe IME navigation, empty-row placement and raster window/cache coordinates.")
    }

    @MainActor private static func checkRasterWindow() throws {
        let first = Array(repeating: "AAAA FIRST SHEET", count: 21).joined(separator: "\n")
        let second = Array(repeating: "BBBB SECOND SHEET", count: 21).joined(separator: "\n")
        let text = first + "\n" + second
        let raster = JournalTextRaster()
        let initial = raster.image(text: text, roles: [], images: [], height: TrailLayout.pageContentHeight)!
        precondition(raster.image(text: text, roles: [], images: [], height: TrailLayout.pageContentHeight) == initial)
        let next = raster.image(text: text, roles: [], images: [], height: TrailLayout.pageContentHeight,
                                pageOffset: TrailLayout.pageContentHeight)!
        let expected = JournalTypography.image(text: second, roles: [], images: [], height: TrailLayout.pageContentHeight)!
        precondition(pixels(next) == pixels(expected), "A derived raster must show its own 672-point source band at the original font size")
        precondition(pixels(next) != pixels(initial), "Changing the viewport offset must invalidate the cached raster")
        precondition(pixels(initial) == pixels(JournalTypography.image(text: first, roles: [], images: [], height: TrailLayout.pageContentHeight)!),
                     "A later raster must not mutate the layout retained by an earlier Mac image")
    }

    @MainActor private static func pixels(_ image: Image) -> Data {
        let renderer = ImageRenderer(content: image.resizable().frame(width: JournalTypography.textWidth, height: TrailLayout.pageContentHeight))
        renderer.scale = 1
        return renderer.cgImage!.dataProvider!.data! as Data
    }
    @MainActor private static func settle(_ view: NSView) {
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        view.layoutSubtreeIfNeeded()
    }
    @MainActor private static func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
}

@MainActor private final class ViewportFixture: ObservableObject {
    @Published var page: JournalNotePage
    @Published var offset: CGFloat = 0
    @Published var role = JournalParagraphRole.body
    var lastPage: Int?
    var atomicEdits = 0
    init() {
        var page = JournalNotePage()
        page.bodyText = (1...48).map { String(format: "Observation %02d.", $0) }.joined(separator: "\n")
        page.bodyParagraphStyles = Array(repeating: .body, count: 48)
        page.bodyParagraphStyles[21] = .quote
        self.page = page
    }
}

private struct ViewportEditor: View {
    @ObservedObject var fixture: ViewportFixture
    var body: some View {
        JournalTypingView(text: $fixture.page.bodyText, roles: $fixture.page.bodyParagraphStyles, role: $fixture.role,
                          save: {}, pageOffset: fixture.offset, pageHeight: TrailLayout.minimumPageHeight,
                          selectionChanged: { fixture.lastPage = $0 }, onEdit: { text, roles in
                              var page = fixture.page
                              page.bodyText = text; page.bodyParagraphStyles = roles
                              fixture.page = page
                              fixture.atomicEdits += 1
                          })
            .frame(width: JournalTypography.textWidth, height: TrailLayout.pageContentHeight)
    }
}
