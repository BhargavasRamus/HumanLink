import SwiftUI

enum JournalSheet: String, Identifiable {
    case groups, chatGPT, storage, threads, suggestions, trash
    var id: String { rawValue }
}

struct JournalWindowActions {
    let newNote: () -> Void
    let showThreads: () -> Void
    let showStorage: () -> Void
    var showSuggestions: () -> Void = {}
}

private struct JournalActionsKey: FocusedValueKey { typealias Value = JournalWindowActions }
extension FocusedValues {
    var journalActions: JournalWindowActions? {
        get { self[JournalActionsKey.self] }
        set { self[JournalActionsKey.self] = newValue }
    }
}

struct TrailCommands: Commands {
    @FocusedValue(\.journalActions) private var actions
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    #endif
    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Field Note") { actions?.newNote() }.keyboardShortcut("n", modifiers: .command)
                .disabled(actions == nil)
            #if os(macOS)
            Button("New Window") { openWindow(id: "journal") }.keyboardShortcut("n", modifiers: [.command, .shift])
            #endif
        }
        CommandMenu("Journal") {
            Button("Suggestions") { actions?.showSuggestions() }.keyboardShortcut("i", modifiers: [.command, .shift])
                .disabled(actions == nil)
            Button("Red Threads") { actions?.showThreads() }.keyboardShortcut("l", modifiers: [.command, .shift])
                .disabled(actions == nil)
            Button("Storage & Privacy") { actions?.showStorage() }.disabled(actions == nil)
        }
    }
}
