import SwiftUI

enum JournalShelf: String, CaseIterable, Identifiable {
    case active, archive, all
    var id: Self { self }
    var title: String {
        switch self { case .active: "Active"; case .archive: "Archive"; case .all: "All Notes" }
    }
    var searchPrompt: String {
        switch self { case .active: "Search active notes"; case .archive: "Search archive"; case .all: "Search all notes" }
    }
    var homeTitle: String {
        switch self { case .active: "Your active journal"; case .archive: "Your archive"; case .all: "All your notes" }
    }
    func includes(_ entry: Entry) -> Bool {
        switch self { case .active: !entry.isArchived; case .archive: entry.isArchived; case .all: true }
    }
}

enum JournalScope: Hashable {
    case all, ungrouped, group(UUID)

    var groupID: UUID? { if case .group(let id) = self { return id }; return nil }
    func includes(_ entry: Entry) -> Bool {
        switch self {
        case .all: true
        case .ungrouped: entry.groupID == nil
        case .group(let id): entry.groupID == id
        }
    }
    func title(groups: [JournalGroup]) -> String {
        switch self {
        case .all: "Your field journal"
        case .ungrouped: "Ungrouped notes"
        case .group(let id): groups.first { $0.id == id }?.name ?? "Your field journal"
        }
    }
}

enum JournalSearch {
    static func results(in entries: [Entry], query: String, groups: [JournalGroup], shelf: JournalShelf,
                        scope: JournalScope = .all) -> [Entry] {
        entries.filter { shelf.includes($0) && scope.includes($0) && matches($0, query: query, groups: groups) }
    }

    static func matches(_ entry: Entry, query: String, groups: [JournalGroup]) -> Bool {
        let tokens = query.split(whereSeparator: \.isWhitespace)
        guard !tokens.isEmpty else { return true }
        let group = groups.first { $0.id == entry.groupID }?.name ?? ""
        let text = [entry.title, entry.question, entry.allBodyText, group].joined(separator: " ")
        return tokens.allSatisfy { text.range(of: String($0), options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }
}

extension Entry {
    var isArchived: Bool { archivedAt != nil }
    mutating func setArchived(_ archived: Bool, now: Date = Date()) {
        guard isArchived != archived else { return }
        archivedAt = archived ? now : nil
    }
    var isBlank: Bool {
        JournalThread.oneLine(title + question + allBodyText).isEmpty && ink.isEmpty && photoInk.isEmpty &&
        desktopInk.isEmpty && desktopPhotoInk.isEmpty && images.isEmpty && photo == nil && continuationPages.allSatisfy(\.isBlank)
    }
    var libraryPreview: String {
        let question = JournalThread.oneLine(question)
        if !question.isEmpty { return question }
        let text = JournalThread.oneLine(allBodyText)
        return text.isEmpty ? (allImages.isEmpty ? "A new observation awaits" : "\(allImages.count) \(allImages.count == 1 ? "image" : "images") on the page") : text
    }
}

struct JournalLibrary: View {
    @ObservedObject var journal: Journal
    @Binding var selected: UUID?
    @Binding var scope: JournalScope
    @Binding var search: String
    let theme: TrailTheme
    let newNote: () -> Void
    let manageGroups: () -> Void
    let showThreads: () -> Void
    let showChatGPT: () -> Void
    let showStorage: () -> Void
    let deleteNote: (UUID) -> Void
    var showSuggestions: () -> Void = {}
    @Binding var shelf: JournalShelf
    var showTrash: () -> Void = {}
    var chooseTheme: (TrailTheme) -> Void = { _ in }
    var observeLayout: (([String: CGRect]) -> Void)?

    @State private var diskMatches: Set<UUID> = []
    private var shelfEntries: [Entry] { journal.entries.filter { shelf.includes($0) } }
    private var isSearching: Bool { !search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var entries: [Entry] {
        Array(journal.entries.filter { shelf.includes($0) && scope.includes($0) && (JournalSearch.matches($0, query: search, groups: journal.groups) || diskMatches.contains($0.id)) }.reversed())
    }
    private var suggestedCount: Int { journal.threads.filter { $0.status.isSuggested }.count }
    @FocusState private var searchFocused: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        List(selection: $selected) {
            Section {
                VStack(spacing: TrailLayout.libraryControlSpacing) {
                    shelfPicker
                    searchField
                    collectionMenu
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: TrailLayout.controlGap) {
                            exploreMenu
                            settingsMenu
                        }.fixedSize(horizontal: true, vertical: false)
                        VStack(spacing: TrailLayout.libraryControlSpacing) {
                            exploreMenu
                            settingsMenu
                        }
                    }.fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity)
                }
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            }
            Section {
                ForEach(entries) { entry in
                    NavigationLink(value: entry.id) {
                        JournalLibraryRow(entry: entry, cloudOnly: journal.isCloudOnly(entry.id), theme: theme)
                    }
                    .accessibilityIdentifier("library-note-\(entry.id)")
                    .trailControlBounds("library-note-\(entry.id)")
                    .listRowBackground(selected == entry.id ? theme.accent.opacity(TrailPalette.selectionOpacity) : .clear)
                    .contextMenu {
                        ArchiveNoteButton(isArchived: entry.isArchived) { journal.setArchived(entry.id, archived: !entry.isArchived) }
                            .disabled(journal.isCloudOnly(entry.id))
                        DeleteNoteButton { deleteNote(entry.id) }
                    }
                    .swipeActions(edge: .leading, allowsFullSwipe: false) {
                        ArchiveNoteButton(isArchived: entry.isArchived) { journal.setArchived(entry.id, archived: !entry.isArchived) }
                            .tint(theme.accent).disabled(journal.isCloudOnly(entry.id))
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button("Trash", systemImage: "trash", role: .destructive) { deleteNote(entry.id) }
                            .tint(TrailPalette.error)
                    }
                    .accessibilityAction(named: "Move Note to Trash") { deleteNote(entry.id) }
                    .accessibilityAction(named: entry.isArchived ? "Restore to Active" : "Archive Note") {
                        journal.setArchived(entry.id, archived: !entry.isArchived)
                    }
                }
                if entries.isEmpty {
                    VStack(alignment: .leading, spacing: TrailLayout.libraryControlSpacing) {
                        Text(isSearching ? "No matching notes" : (shelf == .archive ? "No archived notes in this collection" : "No notes in this collection"))
                            .font(TrailTypography.subheadline)
                        Text(isSearching ? "Try a title, a question, or a different word." :
                                (shelf == .archive ? "Archive a note from its details or library menu." : "Add a field note to start exploring."))
                            .font(TrailTypography.caption).foregroundStyle(TrailTheme.mutedInk)
                        if isSearching { Button("Clear Search") { search = "" } }
                    }.padding(.vertical, TrailLayout.pageViewportPadding).listRowSeparator(.hidden)
                }
                if isSearching && (shelf != .all || scope != .all) {
                    Button("Search All Notes", systemImage: "magnifyingglass") {
                        shelf = .all
                        scope = .all
                        selected = nil
                    }
                    .frame(minHeight: TrailLayout.touchTarget)
                    .accessibilityHint("Include active and archived notes in every collection")
                }
            } header: {
                HStack {
                    FolioLabel(title: isSearching ? "SEARCH RESULTS" : shelf.title.uppercased(), color: theme.accent)
                    Spacer()
                    Text("\(entries.count)").font(TrailTypography.caption)
                }
            }
            Section {
                Button(action: showTrash) {
                    HStack {
                        Label("Trash", systemImage: "trash")
                        Spacer()
                        Text("\(journal.trash.count)").font(TrailTypography.caption).monospacedDigit()
                    }.frame(minHeight: TrailLayout.touchTarget).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("Trash, \(journal.trash.count) deleted notes")
            }
            Section {
                VStack(alignment: .leading, spacing: TrailLayout.libraryControlSpacing) {
                    JournalSaveStatus(journal: journal)
                    if journal.cloudRecoveryNeeded {
                        Button(action: showStorage) {
                            Label("iCloud data needs recovery", systemImage: "exclamationmark.icloud")
                                .font(TrailTypography.caption).foregroundStyle(TrailPalette.error)
                                .frame(minHeight: TrailLayout.touchTarget)
                        }.buttonStyle(.plain)
                            .accessibilityLabel("iCloud data needs recovery. Open Storage & Privacy to restore.")
                    }
                    if AppRuntime.isLocalTesting {
                        Text("Local test build · iCloud off").font(TrailTypography.caption).foregroundStyle(TrailTheme.mutedInk)
                    }
                }.listRowSeparator(.hidden).listRowBackground(Color.clear)
            }
        }
        .listStyle(.sidebar).scrollContentBackground(.hidden).disabled(!journal.isReady)
        .accessibilityIdentifier("journal-library")
        .trailObserveControlBounds(observeLayout)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("New Note", systemImage: "square.and.pencil", action: newNote)
                    .help("Create a new field note")
                    .accessibilityIdentifier("library-new-note")
                    .disabled(!journal.isReady)
            }
        }
        .overlay {
            if !journal.isReady {
                JournalRecovery(message: journal.issue ?? "Unlock your device, then try opening your journal again.", retry: journal.retryOpening)
                    .background(theme.paper)
            }
        }
        .foregroundStyle(TrailTheme.ink)
        .background(theme.paper.opacity(TrailPalette.sidebarPaperOpacity))
        .background { TrailSurface(theme: theme).ignoresSafeArea() }
    }

    private var usesShelfMenu: Bool {
        #if os(macOS)
        true
        #else
        dynamicTypeSize.isAccessibilitySize
        #endif
    }

    @ViewBuilder private var shelfPicker: some View {
        let picker = Picker("Note library", selection: Binding(get: { shelf }, set: { value in
            if shelf != value { TrailFeedback.changedSelection() }
            shelf = value
            selected = nil
        })) {
            ForEach(JournalShelf.allCases) { value in
                Text(value.title).tag(value)
                    .accessibilityLabel("\(value.title), \(journal.entries.filter { value.includes($0) }.count) notes")
            }
        }
        Group {
            if usesShelfMenu {
                picker.pickerStyle(.menu)
                    .frame(maxWidth: .infinity, minHeight: TrailLayout.touchTarget, alignment: .leading)
            } else {
                picker.pickerStyle(.segmented).labelsHidden().frame(minHeight: TrailLayout.touchTarget)
            }
        }
        .accessibilityLabel("Note library").disabled(!journal.isReady)
    }

    private var searchField: some View {
        HStack(spacing: TrailLayout.libraryControlSpacing) {
            Image(systemName: "magnifyingglass").foregroundStyle(TrailTheme.mutedInk)
            TextField(shelf.searchPrompt, text: $search).textFieldStyle(.plain)
                .focused($searchFocused)
                .task(id: search) {
                    diskMatches = []
                    guard !search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                    let result = await journal.localSearch(search)
                    if !Task.isCancelled { diskMatches = result }
                }
                .accessibilityLabel("\(shelf.searchPrompt): titles, questions, text and groups")
            if !search.isEmpty {
                Button { search = "" } label: {
                    Image(systemName: "xmark.circle.fill").frame(width: TrailLayout.touchTarget, height: TrailLayout.touchTarget)
                }.buttonStyle(.plain).accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, TrailLayout.pageViewportPadding).frame(minHeight: TrailLayout.touchTarget)
        .background { TrailPanel(theme: theme) }
        .overlay {
            RoundedRectangle(cornerRadius: TrailLayout.panelRadius, style: .continuous)
                .strokeBorder(searchFocused ? theme.accent : .clear, lineWidth: TrailLayout.controlBorderWidth)
                .allowsHitTesting(false)
        }
    }

    private var collectionTitle: String {
        scope == .all ? "All Collections" : scope.title(groups: journal.groups)
    }

    private var collectionMenu: some View {
        Menu {
            Picker("Collection", selection: Binding(get: { scope }, set: { value in
                if scope != value { TrailFeedback.changedSelection() }
                scope = value
                selected = nil
            })) {
                Text("All Collections (\(shelfEntries.count))").tag(JournalScope.all)
                Text("Ungrouped (\(shelfEntries.filter { $0.groupID == nil }.count))").tag(JournalScope.ungrouped)
                ForEach(journal.groups) { group in
                    Text("\(group.name) (\(shelfEntries.filter { $0.groupID == group.id }.count))").tag(JournalScope.group(group.id))
                }
            }
            Divider()
            Button("Manage Groups", systemImage: "folder.badge.plus", action: manageGroups)
        } label: {
            HStack(spacing: TrailLayout.controlGap) {
                Label(collectionTitle, systemImage: "folder")
                    .lineLimit(2).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: "chevron.down").font(TrailTypography.caption)
            }
            .frame(maxWidth: .infinity, minHeight: TrailLayout.touchTarget, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).font(TrailTypography.action)
        .accessibilityLabel("Collection").accessibilityValue(collectionTitle)
        .accessibilityIdentifier("library-collection")
    }

    private var exploreMenu: some View {
        Menu {
            Button("Suggestions", systemImage: "sparkles", action: showSuggestions)
            Button(action: showThreads) {
                Label(suggestedCount > 0 ? "Red Threads · \(suggestedCount) to review" : "Red Threads",
                      systemImage: "point.3.connected.trianglepath.dotted")
            }
        } label: {
            Label("Explore", systemImage: "point.3.connected.trianglepath.dotted")
                .labelStyle(.titleAndIcon)
                .frame(maxWidth: .infinity, minHeight: TrailLayout.touchTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).font(TrailTypography.action)
        .accessibilityLabel("Explore: Suggestions and Red Threads")
        .disabled(!journal.isReady)
    }

    private var settingsMenu: some View {
        Menu {
            Button("AI Connections", systemImage: "person.crop.circle.badge.checkmark", action: showChatGPT)
            Button("Storage & Privacy", systemImage: "lock.icloud", action: showStorage)
            Divider()
            Picker("Appearance", selection: Binding(get: { theme }, set: chooseTheme)) {
                ForEach(TrailTheme.allCases, id: \.self) { value in
                    Label(value.title, systemImage: value.icon).tag(value)
                }
            }
        } label: {
            Label("Settings", systemImage: "gearshape")
                .labelStyle(.titleAndIcon)
                .frame(maxWidth: .infinity, minHeight: TrailLayout.touchTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).font(TrailTypography.action)
        .accessibilityLabel("Settings: AI Connections, Storage & Privacy, Appearance")
    }
}

private struct JournalLibraryRow: View {
    let entry: Entry
    let cloudOnly: Bool
    let theme: TrailTheme
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: entry.allImages.isEmpty ? "doc.text" : "photo.on.rectangle")
                .foregroundStyle(theme.accent).frame(width: 24).padding(.top, 2)
            VStack(alignment: .leading, spacing: 5) {
                Text(entry.threadTitle).font(TrailTypography.action).lineLimit(2)
                Text(cloudOnly ? "Available in iCloud" : entry.libraryPreview)
                    .font(TrailTypography.caption).foregroundStyle(TrailTheme.mutedInk).lineLimit(2)
                if entry.isArchived {
                    Label("Archived", systemImage: "archivebox").font(TrailTypography.caption).foregroundStyle(TrailTheme.mutedInk)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            if cloudOnly { Image(systemName: "icloud.and.arrow.down").foregroundStyle(TrailTheme.mutedInk).accessibilityLabel("Download to open") }
        }.padding(.vertical, 7).accessibilityElement(children: .combine)
    }
}

struct ArchiveNoteButton: View {
    let isArchived: Bool
    let action: () -> Void
    var body: some View {
        Button(isArchived ? "Restore to Active" : "Archive Note", systemImage: isArchived ? "tray.and.arrow.up" : "archivebox", action: action)
    }
}

struct JournalSaveStatus: View {
    @ObservedObject var journal: Journal
    var body: some View {
        Label(journal.issue != nil ? "Changes need attention" : (journal.hasPendingSave ? "Saving your changes…" : "Saved on this device"),
              systemImage: journal.issue != nil ? "exclamationmark.circle" : (journal.hasPendingSave ? "arrow.triangle.2.circlepath" : "checkmark.circle"))
            .font(TrailTypography.caption).foregroundStyle(journal.issue == nil ? TrailTheme.mutedInk : TrailPalette.error)
            .accessibilityElement(children: .combine)
    }
}

struct JournalHome: View {
    let entries: [Entry]
    let threads: [JournalThread]
    let scope: JournalScope
    let groups: [JournalGroup]
    let theme: TrailTheme
    let newNote: () -> Void
    let openNote: (UUID) -> Void
    let showThreads: () -> Void
    let deleteNote: (UUID) -> Void
    var showSuggestions: () -> Void = {}
    var shelf: JournalShelf = .active
    var archiveNote: (UUID, Bool) -> Void = { _, _ in }
    private var notes: [Entry] { entries.filter { shelf.includes($0) && scope.includes($0) && !$0.isBlank } }
    private var connectionCount: Int {
        let ids = Set(notes.map(\.id))
        return threads.filter { ids.contains($0.sourceID) && ids.contains($0.targetID) }.count
    }
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        GeometryReader { proxy in
            let columns = JournalHomeLayout.usesColumns(width: proxy.size.width, accessibilityText: dynamicTypeSize.isAccessibilitySize)
            ScrollView {
                VStack(alignment: .leading, spacing: TrailLayout.homeSectionSpacing) {
                    homeHeading
                    if columns {
                        HStack(alignment: .top, spacing: TrailLayout.homeColumnSpacing) {
                            recentPages.frame(maxWidth: .infinity, alignment: .leading)
                            suggestionsCard.frame(width: TrailLayout.homeAsideWidth)
                        }
                    } else {
                        recentPages
                        suggestionsCard
                    }
                }
                .padding(proxy.size.width < TrailLayout.contentMaxWidth ? TrailLayout.compactContentPadding : TrailLayout.homePadding)
                .frame(maxWidth: columns ? TrailLayout.homeWorkspaceMaxWidth : TrailLayout.contentMaxWidth, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
        }
        .foregroundStyle(TrailTheme.ink).background { TrailSurface(theme: theme).ignoresSafeArea() }
    }

    private var homeHeading: some View {
        VStack(alignment: .leading, spacing: TrailLayout.homeSectionSpacing) {
            HStack(spacing: TrailLayout.homeRowSpacing) {
                TrailMark().frame(width: TrailLayout.homeMarkSize, height: TrailLayout.homeMarkSize).accessibilityHidden(true)
                FolioLabel(title: "THE HUMAN TRAIL", color: theme.accent)
            }
            VStack(alignment: .leading, spacing: TrailLayout.homeHeaderSpacing) {
                VStack(alignment: .leading, spacing: TrailLayout.homeRowSpacing) {
                    Text(scope == .all ? shelf.homeTitle : scope.title(groups: groups)).font(TrailTypography.hero)
                        .tracking(TrailLayout.homeTitleTracking).fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    Text(shelf == .archive ? "Earlier observations, ready to revisit. Archived notes stay available offline." : "A place to notice, reflect, and follow the connections.")
                        .font(TrailTypography.body).foregroundStyle(TrailTheme.mutedInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: TrailLayout.controlGap) { homeButtons }.fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading, spacing: TrailLayout.controlGap) { homeButtons }
                }
            }
        }
    }


    private var suggestionsCard: some View {
        Button(action: showSuggestions) {
            HStack(spacing: TrailLayout.homeRowSpacing) {
                Image(systemName: "sparkles").foregroundStyle(theme.accent)
                VStack(alignment: .leading, spacing: TrailLayout.toolbarSpacing) {
                    Text("Suggestions for your next page").font(TrailTypography.headline)
                    Text("Find your next page in a conversation, an idea, or something you learned.")
                        .font(TrailTypography.subheadline).foregroundStyle(TrailTheme.mutedInk)
                }.frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right").font(TrailTypography.caption).foregroundStyle(theme.accent)
            }.multilineTextAlignment(.leading).padding(TrailLayout.homeRowPadding).contentShape(Rectangle())
        }.buttonStyle(TrailButtonStyle(theme: theme, row: true)).background { TrailPanel(theme: theme) }
            .accessibilityLabel("Suggestions. Find topics from conversations, notes and ideas.")
    }

    private var recentPages: some View {
        VStack(alignment: .leading, spacing: TrailLayout.homeRowSpacing) {
            if !notes.isEmpty {
                VStack(alignment: .leading, spacing: TrailLayout.homeRowSpacing) {
                    HStack {
                        FolioLabel(title: shelf == .archive ? "ARCHIVED PAGES" : "YOUR LATEST PAGES", color: theme.accent)
                        Spacer(minLength: 0)
                        Text("\(notes.count)").font(TrailTypography.caption).monospacedDigit().foregroundStyle(TrailTheme.mutedInk)
                    }
                    VStack(spacing: 0) {
                        ForEach(Array(notes.reversed().prefix(4).enumerated()), id: \.element.id) { index, entry in
                            if index > 0 {
                                Rectangle().fill(TrailTheme.ink.opacity(TrailPalette.controlBorderOpacity))
                                    .frame(height: TrailLayout.controlBorderWidth)
                                    .padding(.leading, TrailLayout.homeRowPadding)
                            }
                            Button { openNote(entry.id) } label: {
                                HStack(alignment: .top, spacing: TrailLayout.homeRowSpacing) {
                                    Text(String(format: "%02d", index + 1))
                                        .font(TrailTypography.folio).monospacedDigit().foregroundStyle(theme.accent)
                                        .frame(width: TrailLayout.homeFolioWidth).padding(.top, 3)
                                    VStack(alignment: .leading, spacing: 6) {
                                        Text(entry.threadTitle).font(TrailTypography.headline).lineLimit(2)
                                            .multilineTextAlignment(.leading)
                                        Text(entry.libraryPreview).font(TrailTypography.caption)
                                            .foregroundStyle(TrailTheme.mutedInk).lineLimit(2).multilineTextAlignment(.leading)
                                    }.frame(maxWidth: .infinity, alignment: .leading)
                                    Image(systemName: "arrow.up.right").font(TrailTypography.caption)
                                        .foregroundStyle(theme.accent).padding(.top, 3)
                                }
                                .padding(TrailLayout.homeRowPadding)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(TrailButtonStyle(theme: theme, row: true))
                            .accessibilityElement(children: .combine)
                            .contextMenu {
                                ArchiveNoteButton(isArchived: entry.isArchived) { archiveNote(entry.id, !entry.isArchived) }
                                DeleteNoteButton { deleteNote(entry.id) }
                            }
                        }
                    }.background { TrailPanel(theme: theme) }
                }
                Text("\(notes.count) \(notes.count == 1 ? "field note" : "field notes") · \(connectionCount) \(connectionCount == 1 ? "connection" : "connections")")
                    .font(TrailTypography.caption).foregroundStyle(TrailTheme.mutedInk)
            } else {
                VStack(alignment: .leading, spacing: TrailLayout.homeRowSpacing) {
                    FolioLabel(title: shelf == .archive ? "NO ARCHIVED NOTES" : "EVERY TRAIL STARTS WITH A NOTE", color: theme.accent)
                    Text(shelf == .archive ? "Archive notes from their details or library menu. Restore them to Active whenever you need." : "A passing thought. A question. Something worth keeping.")
                        .font(TrailTypography.body).foregroundStyle(TrailTheme.mutedInk)
                        .fixedSize(horizontal: false, vertical: true)
                    Label(shelf == .archive ? "Your pages and connections stay intact" : "Write, type, or add a photograph", systemImage: shelf == .archive ? "archivebox" : "pencil.tip")
                        .font(TrailTypography.caption).foregroundStyle(TrailTheme.mutedInk)
                }
                .padding(TrailLayout.homeRowPadding).frame(maxWidth: .infinity, alignment: .leading)
                .background { TrailPanel(theme: theme) }
            }
        }
    }

    @ViewBuilder private var homeButtons: some View {
        Button(notes.isEmpty ? "Start Writing" : "New Field Note", systemImage: "plus", action: newNote)
            .buttonStyle(TrailButtonStyle(theme: theme, prominent: true))
        if entries.count > 1 {
            Button("Explore Threads", systemImage: "point.3.connected.trianglepath.dotted", action: showThreads)
                .buttonStyle(TrailButtonStyle(theme: theme))
        }
    }
}

struct TrailMark: View {
    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size.width
            RoundedRectangle(cornerRadius: size * 0.22).fill(TrailPalette.fieldJournal.paper)
                .overlay { RoundedRectangle(cornerRadius: size * 0.22).strokeBorder(TrailPalette.fieldJournal.accent.opacity(0.22)) }
            Path { path in
                path.move(to: CGPoint(x: size * 0.24, y: size * 0.70))
                path.addCurve(to: CGPoint(x: size * 0.76, y: size * 0.30),
                              control1: CGPoint(x: size * 0.64, y: size * 0.86), control2: CGPoint(x: size * 0.36, y: size * 0.14))
            }.stroke(TrailPalette.confirmedThread, style: StrokeStyle(lineWidth: size * 0.055, lineCap: .round))
            Circle().fill(TrailPalette.confirmedThread).frame(width: size * 0.12, height: size * 0.12)
                .position(x: size * 0.24, y: size * 0.70)
            Circle().fill(TrailPalette.confirmedThread).frame(width: size * 0.12, height: size * 0.12)
                .position(x: size * 0.76, y: size * 0.30)
        }
    }
}

struct JournalRecovery: View {
    let message: String
    let retry: () -> Void
    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "lock.doc").font(.system(size: 40)).foregroundStyle(TrailPalette.fieldJournal.accent)
            Text("Your journal is protected").font(TrailTypography.fieldTitle)
            Text(message).font(TrailTypography.body).foregroundStyle(TrailTheme.mutedInk).multilineTextAlignment(.center)
            Button("Try Again", systemImage: "arrow.clockwise", action: retry).buttonStyle(.borderedProminent)
        }.padding(32).frame(maxWidth: 440).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension View {
    func trailDialog(width: CGFloat = TrailLayout.dialogWidth, height: CGFloat = TrailLayout.dialogHeight) -> some View {
        self.font(TrailTypography.body).foregroundStyle(TrailTheme.ink).preferredColorScheme(.light)
            .tint(TrailPalette.actionAccent)
            .modifier(TrailPrivacyShield(theme: .fieldJournal))
        #if os(macOS)
            .frame(minWidth: width, idealWidth: width, minHeight: height)
        #else
            .presentationDragIndicator(.visible)
        #endif
    }

    func trailPrivacyShield(theme: TrailTheme) -> some View { modifier(TrailPrivacyShield(theme: theme)) }
}

private struct TrailPrivacyShield: ViewModifier {
    @Environment(\.scenePhase) private var phase
    let theme: TrailTheme
    func body(content: Content) -> some View {
        content
        #if os(iOS)
            .overlay {
                if phase != .active {
                    ZStack {
                        theme.paper.ignoresSafeArea()
                        Label("The Human Trail", systemImage: "lock.fill")
                            .font(TrailTypography.fieldTitle).foregroundStyle(theme.accent)
                    }
                }
            }
        #endif
    }
}
