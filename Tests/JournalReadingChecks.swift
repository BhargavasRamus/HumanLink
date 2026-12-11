import AppKit
import SwiftUI

@main struct JournalReadingChecks {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        var entry = Entry()
        entry = Entry(); entry.title = "A long reading sample"
        entry.bodyText = String(repeating: "An observation worth keeping.\n", count: 60)
        let fixture = ReadingFixture(entry)
        let before = try JSONEncoder().encode(entry)
        for width: CGFloat in [320, 390, 600, 820, 1024] {
            for mode in [nil] + JournalInputMode.allCases.map(Optional.some) {
                let editor = EntryView(entry: Binding(get: { fixture.entry }, set: { fixture.entry = $0 }), writing: .constant(InkAppearance()), groups: [],
                                       theme: .fieldJournal, save: {}, newNote: {}, organize: {}, grouping: false,
                                       deleteNote: {}, initialInputMode: mode)
                let view = NSHostingView(rootView: editor.font(TrailTypography.body).frame(width: width, height: 700))
                let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 700),
                                      styleMask: [.borderless], backing: .buffered, defer: false)
                window.contentView = view
                window.orderFront(nil)
                RunLoop.current.run(until: Date().addingTimeInterval(0.25))
                view.layoutSubtreeIfNeeded()
                let textEditors = descendants(view).compactMap { $0 as? NSTextView }
                precondition(textEditors.isEmpty == (mode != .type), "Only Type may install a native text editor")
                if mode == nil || mode == .read {
                    let scrollViews = descendants(view).compactMap { $0 as? NSScrollView }
                    precondition(!scrollViews.isEmpty, "Paper must remain scrollable in a short viewport")
                    let sheets = EditorPageMetrics().sheets(for: entry.pages)
                    precondition(sheets.count == 3, "Long notes must continue on fixed sheets")
                    let layout = RuledTextLayout(text: entry.bodyText, roles: entry.bodyParagraphStyles)
                    let text = entry.bodyText as NSString
                    let reconstructed = sheets.map { text.substring(with: $0.textRange(using: layout)) }.joined()
                    precondition(reconstructed == entry.bodyText, "All reading text must be reachable once across automatic sheets")
                }
                window.orderOut(nil)
            }
        }
        let after = try JSONEncoder().encode(fixture.entry)
        let beforeObject = try JSONSerialization.jsonObject(with: before) as! NSDictionary
        let afterObject = try JSONSerialization.jsonObject(with: after) as! NSDictionary
        precondition(beforeObject == afterObject, "Opening and rendering modes must not mutate a note")
        print("Passed: default reading surface, native editor isolation, unchanged note content and complete fixed-sheet reading.")
    }

    @MainActor private static func descendants(_ view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap(descendants)
    }
}

@MainActor private final class ReadingFixture {
    var entry: Entry
    init(_ entry: Entry) { self.entry = entry }
}
