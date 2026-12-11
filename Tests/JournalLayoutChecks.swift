import AppKit
import SwiftUI
import CryptoKit

@main struct JournalLayoutChecks {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        NSApplication.shared.appearance = NSAppearance(named: .aqua)
        for width: CGFloat in [320, 375, 390, 600, 834, 1024, 1194] {
            FileHandle.standardOutput.write(Data("Checking editor at \(Int(width))pt…\n".utf8))
            precondition(JournalWorkspaceLayout(width: width).keepsSidebar == (width >= 1000))
            precondition(!JournalHomeLayout.usesColumns(width: width, accessibilityText: true),
                         "Accessibility text keeps the home in reading order")
            var expectedModes: [String: CGRect]?
            for mode in JournalInputMode.allCases {
                let fixture = LayoutEntry()
                let snapshot = LayoutSnapshot()
                var editor = EntryView(entry: Binding(get: { fixture.entry }, set: { fixture.entry = $0 }),
                                       writing: .constant(InkAppearance()), groups: [], theme: .fieldJournal,
                                       save: {}, newNote: {}, organize: {}, grouping: false, deleteNote: {}, initialInputMode: mode)
                editor.observeToolbarLayout = { snapshot.frames = $0 }
                let host = show(editor.font(TrailTypography.body), width: width)
                defer { host.window.orderOut(nil) }
                let ids = ["journal-mode-read", "journal-mode-write", "journal-mode-type", "journal-new-note"]
                var frames: [String: CGRect] = [:]
                for id in ids {
                    guard let frame = snapshot.frames[id], let viewport = snapshot.frames["viewport"] else {
                        preconditionFailure("Missing direct editor action: \(id) at \(width)pt")
                    }
                    precondition(frame.width >= TrailLayout.touchTarget - 0.5 && frame.height >= TrailLayout.touchTarget - 0.5,
                                 "Editor actions need full 44pt targets: \(id) \(frame)")
                    let usableWidth = width - 2 * TrailLayout.pageViewportPadding - 2 * TrailLayout.toolbarHorizontalPadding
                    precondition(viewport.width <= usableWidth + 0.5,
                                 "The toolbar row itself must fit within its horizontal insets")
                    precondition(frame.minX >= -0.5 && frame.maxX <= viewport.width + 0.5,
                                 "Editor actions must fit the viewport: \(id), \(width)pt, \(frame)")
                    frames[id] = frame
                }
                if let expectedModes {
                    for id in ids {
                        precondition(frames[id] == expectedModes[id], "Changing mode must not move \(id) at \(width)pt")
                    }
                } else { expectedModes = frames }
            }
        }
        checkPanelTargets()
        try checkCollectionDensity()
        print("Passed: direct editor action bounds/44pt targets/equal initial geometry across modes at seven widths, workspace policy, accessibility single-column policy, contextual panel targets and collection-independent note access.")
    }

    @MainActor private static func checkPanelTargets() {
        for width: CGFloat in [300, 390] {
            let snapshot = LayoutSnapshot()
            let panel = TrailEditorPanel(theme: .fieldJournal) {
                Button("Review selected sources before requesting topics") {}
                    .trailControlBounds("panel-action")
            }
            .font(TrailTypography.toolbar)
            .trailObserveControlBounds { snapshot.frames = $0 }
            let host = show(panel, width: width)
            defer { host.window.orderOut(nil) }
            guard let action = snapshot.frames["panel-action"] else {
                preconditionFailure("Contextual panel action must remain measurable")
            }
            precondition(action.width >= TrailLayout.touchTarget && action.height >= TrailLayout.touchTarget,
                         "Contextual actions must retain a full touch target")
        }
    }

    @MainActor private static func checkCollectionDensity() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("HumanTrail-layout-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }
        let journal = Journal(directory: directory, keys: LayoutKeys())
        var note = Entry()
        note.title = "Synthetic layout fixture"
        note.bodyText = "A sample observation for layout verification."
        journal.entries = [note]
        var firstPosition: CGRect?
        for count in [0, 100] {
            FileHandle.standardOutput.write(Data("Checking library with \(count) collections…\n".utf8))
            journal.groups = (0..<count).map { JournalGroup(name: "Sample Collection \($0)") }
            let snapshot = LayoutSnapshot()
            var content = JournalLibrary(journal: journal, selected: .constant(nil), scope: .constant(.all), search: .constant(""),
                               theme: .fieldJournal, newNote: {}, manageGroups: {}, showThreads: {}, showChatGPT: {},
                               showStorage: {}, deleteNote: { _ in }, shelf: .constant(.active))
            content.observeLayout = { snapshot.frames = $0 }
            let library = NavigationStack { content.navigationTitle("Library") }
            let host = show(library.font(TrailTypography.body), width: 390)
            defer { host.window.orderOut(nil) }
            guard let position = snapshot.frames["library-note-\(note.id)"] else {
                preconditionFailure("The first note must remain directly accessible with \(count) collections")
            }
            if let firstPosition {
                precondition(position == firstPosition, "Adding collections must not push notes down the library")
            } else { firstPosition = position }
        }
    }

    @MainActor private static func show<V: View>(_ content: V, width: CGFloat) -> (view: NSHostingView<V>, window: NSWindow) {
        let host = NSHostingView(rootView: content)
        let window = NSWindow(contentRect: CGRect(x: 100, y: 100, width: width, height: 700),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        window.orderFront(nil)
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        host.layoutSubtreeIfNeeded()
        return (host, window)
    }


}

@MainActor private final class LayoutEntry { var entry = Entry() }
@MainActor private final class LayoutSnapshot { var frames: [String: CGRect] = [:] }
private final class LayoutKeys: JournalKeyStore {
    private var values: [String: SymmetricKey] = [:]
    func key(id: String, synchronizable: Bool, create: Bool) throws -> SymmetricKey {
        if let value = values[id] { return value }
        guard create else { throw JournalStorageError.problem("Synthetic key is missing") }
        let value = SymmetricKey(size: .bits256)
        values[id] = value
        return value
    }
}
