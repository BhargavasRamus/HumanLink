import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import CloudKit
#if os(iOS)
import PencilKit
import UIKit
#elseif os(macOS)
import AppKit
#endif

#if !EXPORT_CHECK
@main
#endif
struct HumanTrailApp: App {
    @StateObject private var journal = AppRuntime.makeJournal()
    @StateObject private var chatGPT = AppRuntime.makeChatGPT()
    @StateObject private var security = JournalSecuritySession()
    var body: some Scene {
        WindowGroup(id: "journal") {
            JournalSecurityGate(session: security, journal: journal, connection: chatGPT)
                .font(TrailTypography.body).tint(TrailPalette.actionAccent)
        }
            #if os(macOS)
            .defaultSize(width: 1100, height: 800)
            #endif
            .commands { TrailCommands() }
    }
}

struct InkPoint: Codable, Equatable { var x: Double; var y: Double }
struct InkVerticalClip: Codable, Equatable {
    var minY: Double
    var maxY: Double
}
struct InkStroke: Codable, Identifiable, Equatable {
    var id = UUID()
    var points: [InkPoint] = []
    var appearance = InkAppearance()
    var verticalClip: InkVerticalClip?

    init(points: [InkPoint] = [], appearance: InkAppearance = InkAppearance(), verticalClip: InkVerticalClip? = nil) {
        self.points = points
        self.appearance = appearance
        self.verticalClip = verticalClip
    }
    private enum CodingKeys: String, CodingKey { case id, points, appearance, verticalClip }
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        points = try values.decode([InkPoint].self, forKey: .points)
        appearance = try values.decodeIfPresent(InkAppearance.self, forKey: .appearance) ?? InkAppearance()
        verticalClip = try values.decodeIfPresent(InkVerticalClip.self, forKey: .verticalClip)
    }
}
struct Entry: Codable, Identifiable {
    var id = UUID()
    var title = ""
    var question = ""
    var ink = Data()
    var photoInk = Data()
    var desktopInk: [InkStroke] = []
    var desktopPhotoInk: [InkStroke] = []
    var photo: Data?
    var images: [JournalImage] = []
    var bodyText = ""
    var bodyParagraphStyles: [JournalParagraphRole] = []
    var groupID: UUID?
    var archivedAt: Date?
    var continuationPages: [JournalNotePage] = []

    init() {}
    // Keep the original fields as page one so existing journals decode unchanged.
    var firstPage: JournalNotePage {
        get { JournalNotePage(id: id, ink: ink, desktopInk: desktopInk, images: images,
                              bodyText: bodyText, bodyParagraphStyles: bodyParagraphStyles) }
        set {
            ink = newValue.ink; desktopInk = newValue.desktopInk; images = newValue.images
            bodyText = newValue.bodyText; bodyParagraphStyles = newValue.bodyParagraphStyles
        }
    }
    var pages: [JournalNotePage] { [firstPage] + continuationPages }
    var pageIDs: [UUID] { [id] + continuationPages.map(\.id) }
    var allBodyText: String { pages.map(\.bodyText).joined(separator: "\n") }
    var allImages: [JournalImage] { images + continuationPages.flatMap(\.images) }
    var paperHeight: CGFloat { firstPage.paperHeight }
    var inkPageHeight: CGFloat { firstPage.inkPageHeight }

    func page(id pageID: UUID) -> JournalNotePage? {
        pageID == id ? firstPage : continuationPages.first { $0.id == pageID }
    }
    mutating func updatePage(_ page: JournalNotePage) {
        if page.id == id { firstPage = page }
        else if let index = continuationPages.firstIndex(where: { $0.id == page.id }) {
            continuationPages[index] = page
        }
    }
    @discardableResult mutating func addPage() -> UUID? {
        guard pageIDs.count < JournalNotePage.maximumPages else { return nil }
        let page = JournalNotePage()
        continuationPages.append(page)
        return page.id
    }
    private enum CodingKeys: String, CodingKey {
        case id, title, question, ink, photoInk, desktopInk, desktopPhotoInk, photo, images, bodyText, bodyParagraphStyles, groupID, archivedAt, continuationPages
    }
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        title = try values.decodeIfPresent(String.self, forKey: .title) ?? ""
        question = try values.decodeIfPresent(String.self, forKey: .question) ?? ""
        ink = try values.decodeIfPresent(Data.self, forKey: .ink) ?? Data()
        photoInk = try values.decodeIfPresent(Data.self, forKey: .photoInk) ?? Data()
        desktopInk = try values.decodeIfPresent([InkStroke].self, forKey: .desktopInk) ?? []
        desktopPhotoInk = try values.decodeIfPresent([InkStroke].self, forKey: .desktopPhotoInk) ?? []
        photo = try values.decodeIfPresent(Data.self, forKey: .photo)
        images = try values.decodeIfPresent([JournalImage].self, forKey: .images) ?? []
        bodyText = try values.decodeIfPresent(String.self, forKey: .bodyText) ?? ""
        bodyParagraphStyles = try values.decodeIfPresent([JournalParagraphRole].self, forKey: .bodyParagraphStyles) ?? []
        groupID = try values.decodeIfPresent(UUID.self, forKey: .groupID)
        archivedAt = try values.decodeIfPresent(Date.self, forKey: .archivedAt)
        continuationPages = try values.decodeIfPresent([JournalNotePage].self, forKey: .continuationPages) ?? []
        guard pageIDs.count <= JournalNotePage.maximumPages, Set(pageIDs).count == pageIDs.count else {
            throw DecodingError.dataCorruptedError(forKey: .continuationPages, in: values, debugDescription: "Invalid journal page count or duplicate page IDs")
        }
        moveLegacyPhotoToJournal()
    }

    mutating func moveLegacyPhotoToJournal() {
        if let photo {
            images.insert(JournalImage(data: photo,
                                       maximumWidth: TrailLayout.pageWidth - 2 * TrailLayout.pageEdgeInset,
                                       maximumHeight: TrailLayout.minimumPageHeight - 2 * TrailLayout.pageEdgeInset), at: 0)
            self.photo = nil
        }
        desktopInk.append(contentsOf: desktopPhotoInk)
        desktopPhotoInk = []
        #if os(iOS)
        if !photoInk.isEmpty,
           let journalDrawing = ink.isEmpty ? PKDrawing() : try? PKDrawing(data: ink),
           let photoDrawing = try? PKDrawing(data: photoInk) {
            ink = PKDrawing(strokes: journalDrawing.strokes + photoDrawing.strokes).dataRepresentation()
            photoInk = Data()
        }
        #endif
    }
}

enum TrailTheme: String, CaseIterable {
    case fieldJournal, expeditionDesk
    var title: String { self == .fieldJournal ? "Field Journal" : "Expedition Desk" }
    var icon: String { self == .fieldJournal ? "book.closed" : "pin" }
    private var palette: TrailThemePalette {
        self == .fieldJournal ? TrailPalette.fieldJournal : TrailPalette.expeditionDesk
    }
    var surface: Color { palette.surface }
    var corner: Color { palette.corner }
    var paper: Color { palette.paper }
    var accent: Color { palette.accent }
    var journalCover: Color { self == .fieldJournal ? TrailPalette.fieldJournalCover : TrailPalette.expeditionDeskCover }
    var paperBindingShade: Color { self == .fieldJournal ? TrailPalette.fieldJournalBindingShade : TrailPalette.expeditionDeskBindingShade }
    static let ink = TrailPalette.primaryText
    static let mutedInk = TrailPalette.secondaryText

}

struct TrailSurface: View {
    let theme: TrailTheme
    var isPage = false

    var body: some View {
        ZStack {
            LinearGradient(colors: isPage ? [theme.paper, theme.paper] : [theme.corner, theme.surface],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Canvas { context, size in
                if isPage {
                    var grain = Path()
                    for n in 0..<TrailLayout.paperGrainCount {
                        let x = CGFloat((n * 137 + n * n * 11) % 4093) / 4093 * size.width
                        let y = CGFloat((n * 227 + n * n * 7) % 4091) / 4091 * size.height
                        grain.addEllipse(in: CGRect(x: x, y: y, width: TrailLayout.paperGrainSize, height: TrailLayout.paperGrainSize))
                    }
                    context.fill(grain, with: .color(TrailTheme.ink.opacity(TrailPalette.paperGrainOpacity)))
                } else {
                    // Fine warp and weft give the desk a woven linen character.
                    var weave = Path()
                    for x in stride(from: CGFloat(0), to: size.width, by: TrailLayout.linenWeavePitch) {
                        weave.move(to: CGPoint(x: x, y: 0))
                        weave.addLine(to: CGPoint(x: x, y: size.height))
                    }
                    for y in stride(from: CGFloat(0), to: size.height, by: TrailLayout.linenWeavePitch) {
                        weave.move(to: CGPoint(x: 0, y: y))
                        weave.addLine(to: CGPoint(x: size.width, y: y))
                    }
                    context.stroke(weave, with: .color(TrailTheme.ink.opacity(TrailPalette.linenWeaveOpacity)),
                                   lineWidth: TrailLayout.linenThreadWidth)
                    context.stroke(weave.applying(CGAffineTransform(translationX: TrailLayout.linenHighlightOffset, y: TrailLayout.linenHighlightOffset)),
                                   with: .color(.white.opacity(TrailPalette.linenHighlightOpacity)), lineWidth: TrailLayout.linenThreadWidth)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct FolioLabel: View {
    let title: String
    var color = TrailTheme.mutedInk

    var body: some View {
        Text(title)
            .font(TrailTypography.folio)
            .tracking(TrailTypography.folioTracking)
            .foregroundStyle(color)
    }
}

struct JournalView: View {
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject var journal: Journal
    @ObservedObject var chatGPT: ChatGPTConnection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selected: UUID?
    @State private var editOnOpen: UUID?
    @State private var scope: JournalScope = .all
    @State private var shelf: JournalShelf = .active
    @State private var search = ""
    @State private var columns: NavigationSplitViewVisibility = .all
    @State private var spaciousColumns: NavigationSplitViewVisibility = .all
    @State private var compactColumn: NavigationSplitViewColumn = .sidebar
    @State private var workspaceWidth: CGFloat = 0
    @AppStorage("humanTrail.theme") private var theme: TrailTheme = .fieldJournal
    @AppStorage("humanTrail.autoGrouping") private var autoGrouping = false
    @State private var exportDocument: GoodnotesDocument?
    @State private var exportFilename = "HumanTrail"
    @State private var presentingExport = false
    @State private var exportIssue: String?
    @State private var writing = InkAppearance()
    @State private var sheet: JournalSheet?
    @State private var showingThreadBoard = false
    @State private var pendingSuggestion: PendingGroupSuggestion?
    @State private var groupingMessage: String?
    @State private var noteToDelete: Entry?

    #if EXPORT_CHECK
    // Synthetic previews can exercise a selected note without opening a real journal.
    init(journal: Journal, chatGPT: ChatGPTConnection, previewSelection: UUID? = nil) {
        self.journal = journal
        self.chatGPT = chatGPT
        _selected = State(initialValue: previewSelection)
        _compactColumn = State(initialValue: previewSelection == nil ? .sidebar : .detail)
    }
    #endif

    private var selectedEntry: Entry? {
        journal.entries.first { $0.id == selected && journal.isContentLoaded($0.id) }
    }
    private var groupingKey: String {
        guard autoGrouping, scenePhase == .active, let entry = selectedEntry, entry.groupID == nil else { return "" }
        return "\(entry.id)|\(entry.title)|\(entry.question)|\(entry.allBodyText)"
    }

    private var workspaceLayout: JournalWorkspaceLayout { JournalWorkspaceLayout(width: workspaceWidth) }
    private var columnVisibility: Binding<NavigationSplitViewVisibility> {
        Binding(get: { columns }, set: { value in
            columns = value
            if workspaceLayout.keepsSidebar { spaciousColumns = value }
        })
    }

    var body: some View {
        NavigationSplitView(columnVisibility: columnVisibility, preferredCompactColumn: $compactColumn) {
            JournalLibrary(journal: journal, selected: $selected, scope: $scope, search: $search,
                           theme: theme, newNote: newNote, manageGroups: { sheet = .groups },
                           showThreads: { showThreads() }, showChatGPT: { sheet = .chatGPT },
                           showStorage: { sheet = .storage }, deleteNote: requestDeletion,
                           showSuggestions: { sheet = .suggestions }, shelf: $shelf,
                           showTrash: { sheet = .trash }, chooseTheme: { theme = $0 })
                #if os(iOS)
                .navigationTitle("Journal")
                .navigationBarTitleDisplayMode(.inline)
                #else
                .navigationTitle("The Human Trail")
                #endif
                #if os(iOS)
                .toolbar {
                    if horizontalSizeClass == .compact {
                        ToolbarItem(placement: .primaryAction) { journalActionsMenu }
                    }
                }
                #endif
                .navigationSplitViewColumnWidth(min: TrailLayout.sidebarMinWidth, ideal: TrailLayout.sidebarIdealWidth,
                                                max: TrailLayout.sidebarMaxWidth)
        } detail: {
            ZStack {
            if !journal.isReady {
                JournalRecovery(message: journal.issue ?? "Unlock your device, then try opening your journal again.", retry: journal.retryOpening)
                    .background { TrailSurface(theme: theme).ignoresSafeArea() }
            } else if let selected, !journal.isContentLoaded(selected) {
                VStack(spacing: 16) {
                    Image(systemName: "icloud.and.arrow.down").font(.largeTitle)
                    Text(journal.isCloudOnly(selected) ? "This note is in iCloud." : "Open this encrypted local note.")
                    Text(journal.downloadMessage ?? (journal.isCloudOnly(selected) ? "Connect to download it for offline use." : "Your note is available offline."))
                        .font(TrailTypography.subheadline).foregroundStyle(TrailPalette.secondaryText)
                    Button(journal.isCloudOnly(selected) ? "Download Note" : "Open Note") { Task { await journal.openEntry(selected) } }
                        .disabled(journal.downloading)
                    if journal.downloading { ProgressView() }
                }.padding().multilineTextAlignment(.center)
            } else if let selected, let binding = journal.binding(for: selected) {
                EntryView(entry: binding, writing: $writing, groups: journal.groups,
                          theme: theme, save: journal.scheduleSave, newNote: newNote,
                          organize: { requestGrouping() }, grouping: chatGPT.busy,
                          deleteNote: { requestDeletion(selected) }, initialInputMode: editOnOpen == selected ? .write : .read)
                    .id(selected)
                    .transition(.opacity)
            } else {
                JournalHome(entries: journal.entries, threads: journal.threads, scope: scope, groups: journal.groups,
                            theme: theme, newNote: startWriting, openNote: { selected = $0 }, showThreads: { showThreads() },
                            deleteNote: requestDeletion, showSuggestions: { sheet = .suggestions }, shelf: shelf,
                            archiveNote: { journal.setArchived($0, archived: $1) })
            }
            }
            .animation(reduceMotion ? nil : TrailMotion.navigation, value: selected)
            .navigationTitle(selectedEntry?.threadTitle ?? "Journal")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .primaryAction) { journalActionsMenu }
            }
        }
        .navigationSplitViewStyle(.balanced)
        .background {
            GeometryReader { proxy in
                Color.clear
                    .onAppear { updateWorkspaceWidth(proxy.size.width) }
                    .onChange(of: proxy.size.width) { _, width in updateWorkspaceWidth(width) }
            }
        }
        .onChange(of: selected) { _, selection in
            if selection != editOnOpen { editOnOpen = nil }
            journal.flushPendingChanges()
            if selection != nil {
                compactColumn = .detail
                if !workspaceLayout.keepsSidebar {
                    withAnimation(reduceMotion ? nil : TrailMotion.navigation) { columns = .detailOnly }
                }
            } else {
                compactColumn = .sidebar
                if !workspaceLayout.keepsSidebar { columns = .all }
            }
            if let selection, !journal.entries.contains(where: { $0.id == selection && $0.isBlank }) {
                TrailFeedback.changedSelection()
            }
        }
        .onChange(of: journal.entries.map(\.id)) { _, ids in
            if let selected, !ids.contains(selected) {
                self.selected = nil
                compactColumn = .sidebar
                if !workspaceLayout.keepsSidebar { columns = .all }
            }
        }
        .alert("Move this note to Trash?", isPresented: Binding(
            get: { noteToDelete != nil }, set: { if !$0 { noteToDelete = nil } }
        )) {
            Button("Move to Trash", role: .destructive) {
                if let noteToDelete { Task { await journal.moveEntryToTrash(noteToDelete.id) } }
                noteToDelete = nil
            }
            Button("Cancel", role: .cancel) { noteToDelete = nil }
        } message: {
            Text("\(noteToDelete?.threadTitle ?? "This note") can be restored from Trash for 30 days. Its pages, images and ink will be kept. Trash syncs when iCloud sync is enabled.")
        }
        .focusedSceneValue(\.journalActions, journal.isReady ? JournalWindowActions(
            newNote: newNote, showThreads: { showThreads() }, showStorage: { sheet = .storage },
            showSuggestions: { sheet = .suggestions }) : nil)
        .onDisappear { journal.flushPendingChanges() }
        .onChange(of: scenePhase) { _, phase in if phase != .active { journal.flushPendingChanges() } }
        #if os(macOS)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in journal.flushPendingChanges() }
        #endif
        .task(id: selected) { if let selected { await journal.openEntry(selected) } }
        .task(id: scenePhase) {
            guard scenePhase == .active else { journal.save(); return }
            if !journal.isReady { journal.retryOpening() }
            while !Task.isCancelled {
                await journal.sync()
                do { try await Task.sleep(for: .seconds(60)) } catch { return }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .CKAccountChanged)) { _ in
            journal.accountChanged()
        }
        #if os(iOS)
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataDidBecomeAvailableNotification)) { _ in
            if !journal.isReady { journal.retryOpening() }
            journal.flushPendingChanges()
        }
        #endif
        .preferredColorScheme(.light).tint(theme.accent)
        #if os(iOS)
        .overlay {
            if scenePhase != .active {
                ZStack {
                    theme.paper.ignoresSafeArea()
                    Label("The Human Trail", systemImage: "lock.fill")
                        .font(TrailTypography.fieldTitle).foregroundStyle(theme.accent)
                }
            }
        }
        #endif
        .fileExporter(isPresented: $presentingExport, document: exportDocument,
                      contentType: .pdf, defaultFilename: exportFilename) { result in
            if case .failure(let error) = result { exportIssue = error.localizedDescription }
        }
        .alert("Export could not be completed", isPresented: Binding(
            get: { exportIssue != nil }, set: { if !$0 { exportIssue = nil } }
        )) { Button("OK", role: .cancel) { exportIssue = nil } } message: { Text(exportIssue ?? "Please try again.") }
        .sheet(item: $sheet) { destination in
            switch destination {
            case .groups: JournalGroupManager(journal: journal)
            case .chatGPT: ChatGPTSettings(connection: chatGPT, automatic: $autoGrouping)
            case .storage: JournalStorageSettings(journal: journal)
            case .trash:
                JournalTrashView(journal: journal) { id in
                    scope = .all
                    shelf = .all
                    search = ""
                    selected = id
                }
            case .suggestions:
                JournalSuggestionScreen(journal: journal, connection: chatGPT, automaticGrouping: $autoGrouping, theme: theme) { id in
                    scope = .all
                    shelf = .active
                    search = ""
                    selected = id
                }
            case .threads:
                threadBoard
                #if os(macOS)
                .frame(minWidth: 800, idealWidth: 1360, minHeight: 600, idealHeight: 900)
                #endif
            }
        }
        #if os(iOS)
        .fullScreenCover(isPresented: $showingThreadBoard) { threadBoard }
        #endif
        .alert(item: $pendingSuggestion) { pending in
            Alert(title: Text("Move to \(pending.suggestion.name)?"), message: Text(pending.suggestion.reason),
                  primaryButton: .default(Text("Apply Group")) { apply(pending) }, secondaryButton: .cancel())
        }
        .safeAreaInset(edge: .bottom) {
            if journal.isReady, let message = journal.issue ?? groupingMessage {
                HStack(spacing: 10) {
                    Image(systemName: journal.issue != nil ? "exclamationmark.circle" : "checkmark.circle")
                    Text(message).font(TrailTypography.footnote)
                    Spacer(minLength: 4)
                    Button(journal.issue != nil ? "Retry Save" : "Dismiss") {
                        if journal.issue != nil { journal.save() } else { groupingMessage = nil }
                    }.buttonStyle(.bordered)
                }
                .foregroundStyle(journal.issue != nil ? TrailPalette.error : TrailPalette.secondaryText)
                .padding(12).background(.regularMaterial).accessibilityElement(children: .contain)
            }
        }
        .task(id: groupingKey) {
            guard !groupingKey.isEmpty, chatGPT.ready, !chatGPT.busy, let entry = selectedEntry,
                  (entry.title + entry.question + entry.allBodyText).count >= 10 else { return }
            do {
                try await Task.sleep(for: .seconds(3))
                let suggestion = try await chatGPT.suggest(entry: entry, groups: journal.groups)
                try Task.checkCancellation()
                guard let latest = journal.entries.first(where: { $0.id == entry.id }), latest.groupID == nil,
                      latest.title == entry.title, latest.question == entry.question, latest.allBodyText == entry.allBodyText else { return }
                apply(PendingGroupSuggestion(entryID: entry.id, suggestion: suggestion))
            } catch is CancellationError {} catch { groupingMessage = error.localizedDescription }
        }
    }

    private func requestDeletion(_ id: UUID) {
        noteToDelete = journal.entries.first { $0.id == id }
    }
    private func newNote() {
        guard journal.isReady else { return }
        journal.flushPendingChanges()
        var entry = Entry()
        entry.groupID = scope.groupID ?? (scope == .all ? selectedEntry?.groupID : nil)
        journal.entries.append(entry)
        journal.save()
        shelf = .active
        editOnOpen = entry.id
        selected = entry.id
        TrailFeedback.completedAction()
        search = ""
        groupingMessage = nil
    }
    private func showThreads() {
        #if os(iOS)
        showingThreadBoard = true
        #else
        sheet = .threads
        #endif
    }

    private var threadBoard: some View {
        ThreadBoard(journal: journal, chatGPT: chatGPT, automaticGrouping: $autoGrouping,
                    theme: theme, initialEntryID: selected) { id in
            scope = .all
            shelf = journal.entries.first { $0.id == id }?.isArchived == true ? .archive : .active
            search = ""
            selected = id
        }
    }

    private func startWriting() {
        if let blank = journal.entries.first(where: { scope.includes($0) && !$0.isArchived && $0.isBlank && journal.isContentLoaded($0.id) }) {
            shelf = .active
            editOnOpen = blank.id
            selected = blank.id
            TrailFeedback.completedAction()
        } else { newNote() }
    }
    private func requestGrouping() {
        guard chatGPT.ready else { sheet = .chatGPT; return }
        guard let entry = selectedEntry else { return }
        Task {
            do {
                let suggestion = try await chatGPT.suggest(entry: entry, groups: journal.groups)
                guard let latest = journal.entries.first(where: { $0.id == entry.id }),
                      latest.threadTextSnapshot == entry.threadTextSnapshot, latest.groupID == entry.groupID else {
                    groupingMessage = "The note changed while ChatGPT was reading it. Request a new group suggestion."
                    return
                }
                pendingSuggestion = PendingGroupSuggestion(entryID: entry.id, suggestion: suggestion,
                                                          snapshot: entry.threadTextSnapshot + [entry.groupID?.uuidString ?? ""])
            } catch { groupingMessage = error.localizedDescription }
        }
    }
    private func apply(_ pending: PendingGroupSuggestion) {
        guard let index = journal.entries.firstIndex(where: { $0.id == pending.entryID }) else { return }
        if let snapshot = pending.snapshot,
           snapshot != journal.entries[index].threadTextSnapshot + [journal.entries[index].groupID?.uuidString ?? ""] {
            groupingMessage = "The note changed before this suggestion was applied. Request a new suggestion."
            return
        }
        let id = pending.suggestion.groupID ?? journal.addGroup(pending.suggestion.name)
        guard let id, journal.groups.contains(where: { $0.id == id }) else { return }
        journal.entries[index].groupID = id
        journal.save()
        groupingMessage = "Grouped under \(pending.suggestion.name)."
    }
    private func prepareExport(entry: Entry?) {
        do {
            exportDocument = GoodnotesDocument(data: try GoodnotesExport.pdf(entry: entry, theme: theme))
            exportFilename = GoodnotesExport.filename(entry: entry, theme: theme)
            presentingExport = true
        } catch { exportIssue = error.localizedDescription }
    }
    private var journalActionsMenu: some View {
        Menu {
            if selectedEntry != nil {
                Button("Export Note as PDF", systemImage: "square.and.arrow.up") {
                    if let selectedEntry { prepareExport(entry: selectedEntry) }
                }
                Divider()
            }
            Button("Red Threads", systemImage: "point.3.connected.trianglepath.dotted") { showThreads() }
                .disabled(!journal.isReady)
            Button("Suggestions", systemImage: "sparkles") { sheet = .suggestions }
                .disabled(!journal.isReady)
            Divider()
            Button("Export Blank Template", systemImage: "doc") { prepareExport(entry: nil) }
            Menu("Settings", systemImage: "gearshape") {
                Button("AI Connections", systemImage: "person.crop.circle.badge.checkmark") { sheet = .chatGPT }
                Button("Storage & Privacy", systemImage: "lock.icloud") { sheet = .storage }
                themePicker
            }
        } label: {
            Label(selectedEntry == nil ? "Journal" : "Note", systemImage: "ellipsis.circle")
        }
        .help("Journal actions, PDF export and settings")
        .accessibilityLabel(selectedEntry == nil ? "Journal Actions" : "Note Actions")
        .accessibilityIdentifier("journal-actions")
    }

    private var themePicker: some View {
        Picker("Appearance", selection: $theme) {
            ForEach(TrailTheme.allCases, id: \.self) { theme in
                Label(theme.title, systemImage: theme.icon).tag(theme)
            }
        }
    }

    private func updateWorkspaceWidth(_ width: CGFloat) {
        let previous = workspaceLayout
        workspaceWidth = width
        guard previous != workspaceLayout else { return }
        if workspaceLayout.keepsSidebar {
            columns = spaciousColumns
        } else if selected != nil {
            columns = .detailOnly
        }
    }

}

// Tool changes and completed ink strokes do not change typed page geometry.
// Cache that measurement per editor; locking/removing the editor releases it.
final class EditorPageMetrics {
    private final class Flow {
        var page: JournalNotePage?
        var layout: RuledTextLayout?
        var slices: [JournalPageSlice] = []
        func sheets(for page: JournalNotePage) -> [JournalPageSlice] {
            guard self.page != page else { return slices }
            if let layout {
                layout.update(text: page.bodyText, roles: page.bodyParagraphStyles)
                layout.updateImages(page.images)
            } else {
                layout = RuledTextLayout(text: page.bodyText, roles: page.bodyParagraphStyles, images: page.images)
            }
            self.page = page
            slices = JournalPagination.slices(for: page, layout: layout)
            return slices
        }
    }
    private var flows: [UUID: Flow] = [:]
    func sheets(for pages: [JournalNotePage]) -> [JournalPageSlice] {
        let ids = Set(pages.map(\.id))
        flows = flows.filter { ids.contains($0.key) }
        return pages.flatMap { page in
            let flow = flows[page.id] ?? Flow()
            flows[page.id] = flow
            return flow.sheets(for: page)
        }
    }
    private var text: String?
    private var roles: [JournalParagraphRole] = []
    private var imageBounds: [CGRect] = []
    private var textHeight = TrailLayout.minimumPageHeight
    private var layout: RuledTextLayout?
    let raster = JournalTextRaster()
    private var ink: Data?
    private var desktopInk: [InkStroke] = []
    private var inkHeight: CGFloat = 0

    func height(for entry: Entry) -> CGFloat { height(for: entry.firstPage) }

    func height(for page: JournalNotePage) -> CGFloat {
        let bounds = page.images.map { CGRect(x: $0.x, y: $0.y, width: $0.width, height: $0.height) }
        if text != page.bodyText || roles != page.bodyParagraphStyles || imageBounds != bounds {
            text = page.bodyText
            roles = page.bodyParagraphStyles
            imageBounds = bounds
            if let layout {
                layout.update(text: page.bodyText + "\n ", roles: roles)
                layout.updateImages(page.images)
            } else {
                layout = RuledTextLayout(text: page.bodyText + "\n ", roles: roles, images: page.images)
            }
            if let layout {
                let height = JournalTypography.measuredPageHeight(for: layout, images: page.images)
                textHeight = min(JournalSecurityLimits.maximumPageHeight, height.isFinite ? height : TrailLayout.minimumPageHeight)
            }
        }
        if ink != page.ink || desktopInk != page.desktopInk {
            ink = page.ink; desktopInk = page.desktopInk
            inkHeight = page.inkPageHeight
        }
        return max(textHeight, inkHeight)
    }
}

struct EntryView: View {
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var entry: Entry
    @Binding var writing: InkAppearance
    let groups: [JournalGroup]
    let theme: TrailTheme
    let save: () -> Void
    let newNote: () -> Void
    let organize: () -> Void
    let grouping: Bool
    let deleteNote: () -> Void
    // Synthetic checks observe resolved SwiftUI geometry; the modifier is a no-op
    // in app builds, and never inspects journal data.
    var observeToolbarLayout: (([String: CGRect]) -> Void)?
    @State private var showingDetails = false
    @State private var showingInkSettings = false
    @State private var picker: PhotosPickerItem?
    @State private var showingPhotos = false
    @State private var importingImages = false
    @State private var imageDestinationID: UUID?
    @State private var imageDestinationOffset: CGFloat = 0
    @State private var imageIssue: String?
    @State private var arrangingImages = false
    @State private var selectedImage: UUID?
    @State private var undoInk = 0
    @State private var eraseInk = false
    @State private var confirmErase = false
    @State private var confirmClearText = false
    @State private var inputMode: JournalInputMode
    @State private var showAppleTools = false
    @State private var paragraphRole: JournalParagraphRole = .body
    @State private var pageMetrics = EditorPageMetrics()
    @State private var selectedPageID: UUID?
    @State private var selectedSheetIndex = 0

    private var currentPageID: UUID {
        selectedPageID.flatMap { entry.page(id: $0)?.id } ?? entry.id
    }
    private var sheets: [JournalPageSlice] { pageMetrics.sheets(for: entry.pages) }
    private var activeSheet: JournalPageSlice {
        let available = sheets.filter { $0.sourcePage.id == currentPageID }
        return available[max(0, min(selectedSheetIndex, available.count - 1))]
    }
    private var currentPageNumber: Int { (sheets.firstIndex { $0.id == activeSheet.id } ?? 0) + 1 }
    private var activePage: JournalNotePage { entry.page(id: currentPageID) ?? entry.firstPage }
    private var pageBinding: Binding<JournalNotePage> {
        let id = currentPageID
        return Binding(get: { entry.page(id: id) ?? JournalNotePage(id: id) }, set: { entry.updatePage($0) })
    }

    init(entry: Binding<Entry>, writing: Binding<InkAppearance>, groups: [JournalGroup], theme: TrailTheme,
         save: @escaping () -> Void, newNote: @escaping () -> Void, organize: @escaping () -> Void,
         grouping: Bool, deleteNote: @escaping () -> Void, initialInputMode: JournalInputMode? = nil) {
        _entry = entry
        _writing = writing
        self.groups = groups
        self.theme = theme
        self.save = save
        self.newNote = newNote
        self.organize = organize
        self.grouping = grouping
        self.deleteNote = deleteNote
        _inputMode = State(initialValue: initialInputMode ?? .read)
    }

    @Environment(\.displayScale) private var displayScale

    #if EXPORT_CHECK
    func previewingPanel(details: Bool) -> EntryView {
        var preview = self
        preview._showingDetails = State(initialValue: details)
        preview._showingInkSettings = State(initialValue: !details)
        return preview
    }
    #endif

    private var expandsPaperToFill: Bool {
        #if os(iOS)
        UIDevice.current.userInterfaceIdiom == .pad
        #else
        false
        #endif
    }

    var body: some View {
        VStack(spacing: 0) {
            editorToolbar
            GeometryReader { proxy in
                let scale = EditorPaperViewport.scale(width: proxy.size.width, expandsToFill: expandsPaperToFill)
                let paperHeight = TrailLayout.fixedSheetHeight
                let sheet = activeSheet
                ScrollViewReader { scroll in
                ScrollView(.vertical) {
                VStack(spacing: TrailLayout.sectionSpacing) {
                ZStack(alignment: .topLeading) {
                    JournalPaper(theme: theme)
                    sheetContents(sheet, renderScale: max(2, displayScale * scale))

                }
                .animation(nil, value: inputMode)
                .frame(width: TrailLayout.pageWidth, height: paperHeight)
                .coordinateSpace(name: "journal-page")
                .clipShape(RoundedRectangle(cornerRadius: TrailLayout.paperCornerRadius))
                .overlay {
                    RoundedRectangle(cornerRadius: TrailLayout.paperCornerRadius)
                        .strokeBorder(TrailTheme.ink.opacity(TrailPalette.paperBorderOpacity), lineWidth: TrailLayout.paperBorderWidth)
                        .allowsHitTesting(false)
                }
                .background {
                    RoundedRectangle(cornerRadius: TrailLayout.journalCoverRadius)
                        .fill(theme.journalCover)
                        .padding(.leading, -TrailLayout.journalCoverOverhang)
                        .padding(.bottom, -TrailLayout.journalCoverOverhang)
                        .padding(.top, TrailLayout.paperCornerRadius)
                }
                .shadow(color: TrailTheme.ink.opacity(TrailPalette.paperShadowOpacity),
                        radius: TrailLayout.paperShadowRadius, x: 0, y: TrailLayout.paperShadowOffset)
                .scaleEffect(scale, anchor: .topLeading)
                .frame(width: TrailLayout.pageWidth * scale, height: paperHeight * scale, alignment: .topLeading)
                .frame(maxWidth: .infinity)
                .id("journal-sheet-top")

                }
                }
                .id(currentPageID)
                .onChange(of: sheet.id) { _, _ in scroll.scrollTo("journal-sheet-top", anchor: .top) }
                #if os(iOS)
                .scrollDisabled(inputMode.capturesInk && !arrangingImages)
                #endif
                }
            }
            .padding(TrailLayout.pageViewportPadding)
            .overlay(alignment: .bottom) {
                if arrangingImages {
                    Text("Drag to move · Drag the corner to resize")
                        .font(TrailTypography.caption).padding(.horizontal, 12).padding(.vertical, 7)
                        .background(.regularMaterial, in: Capsule()).padding(.bottom, 16)
                        .allowsHitTesting(false)
                }
            }
            pageFooter
        }
        .overlay(alignment: .bottom) {
            if let imageIssue {
                HStack {
                    Text(imageIssue).font(TrailTypography.caption).foregroundStyle(TrailPalette.error)
                    Button("Dismiss", systemImage: "xmark") { self.imageIssue = nil }.labelStyle(.iconOnly)
                }
                .padding(10).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8)).padding(12)
            }
        }
        .foregroundStyle(TrailTheme.ink)
        .background { TrailSurface(theme: theme).ignoresSafeArea() }
        .onChange(of: entry.title) { _, _ in save() }
        .onChange(of: entry.question) { _, _ in save() }
        .onChange(of: entry.groupID) { _, _ in save() }
        .onAppear { TrailFeedback.prepare() }
        .onChange(of: currentPageID) { _, _ in
            selectedImage = nil
            arrangingImages = false
            paragraphRole = .body
        }
        .onChange(of: sheets.map(\.id)) { _, _ in selectedSheetIndex = activeSheet.index }
        .onChange(of: inputMode) { _, mode in
            arrangingImages = false
            selectedImage = nil
            showingInkSettings = false
            if !mode.editsPage {
                showAppleTools = false
                showingPhotos = false
                importingImages = false
                picker = nil
                confirmErase = false
                confirmClearText = false
            }
            TrailFeedback.changedSelection()
        }
        .onChange(of: writing.style) { _, style in
            writing.width = style.defaultWidth
            TrailFeedback.changedSelection()
        }
        .onChange(of: writing.color) { _, _ in TrailFeedback.changedSelection() }
        // Present from the persistent editor, rather than a transient menu item.
        .photosPicker(isPresented: $showingPhotos, selection: $picker, matching: .images)
        .task(id: picker) { @MainActor in
            guard let chosen = picker else { return }
            let destination = imageDestinationID ?? currentPageID
            let destinationOffset = imageDestinationOffset
            defer { if picker == chosen { picker = nil } }
            do {
                let data = try await chosen.loadTransferable(type: Data.self)
                try Task.checkCancellation()
                guard picker == chosen else { return }
                guard let data else {
                    imageIssue = "This photo could not be loaded. Try another photo or choose an image file."
                    return
                }
                addImage(data, to: destination, offset: destinationOffset)
            } catch is CancellationError {
            } catch {
                guard picker == chosen, !Task.isCancelled else { return }
                imageIssue = "This photo could not be loaded. If it is in iCloud, check your connection and try again."
            }
        }
        .fileImporter(isPresented: $importingImages, allowedContentTypes: [.image], allowsMultipleSelection: true) { result in
            do {
                for url in try result.get() {
                    let access = url.startAccessingSecurityScopedResource()
                    defer { if access { url.stopAccessingSecurityScopedResource() } }
                    addImage(try JournalSecurityLimits.read(url, maximum: JournalSecurityLimits.maximumImageBytes), to: imageDestinationID, offset: imageDestinationOffset)
                }
            } catch { imageIssue = "Image import failed. Please try another image." }
        }
        #if os(macOS)
        .onPasteCommand(of: [.image]) { providers in
            guard inputMode.editsPage else { return }
            let destination = currentPageID
            let destinationOffset = activeSheet.sourceOffset
            for provider in providers {
                guard let type = provider.registeredTypeIdentifiers.first(where: {
                    UTType($0)?.conforms(to: .image) == true
                }) else { continue }
                provider.loadDataRepresentation(forTypeIdentifier: type) { data, _ in
                    Task { @MainActor in
                        if let data { addImage(data, to: destination, offset: destinationOffset) }
                        else { imageIssue = "This clipboard image could not be pasted." }
                    }
                }
            }
        }
        #endif
        .alert("Clear ink on this page?", isPresented: $confirmErase) {
            Button("Clear ink", role: .destructive) { if inputMode.editsPage { eraseInk.toggle() } }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Clear typed text on this page?", isPresented: $confirmClearText) {
            Button("Clear Text", role: .destructive) {
                guard inputMode.editsPage else { return }
                clearSheetText()
                save()
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Text on the visible sheet will be removed. Later text may move forward. Images and ink stay in place.") }
    }

    private var pageFooter: some View {
        ViewThatFits(in: .horizontal) {
            pageFooterRow(labelled: true).fixedSize(horizontal: true, vertical: false)
            pageFooterRow(labelled: false)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: TrailLayout.editorToolbarMaxWidth)
        .padding(.horizontal, TrailLayout.pageViewportPadding)
        .padding(.bottom, TrailLayout.toolbarVerticalPadding)
        .font(TrailTypography.action)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Page navigation")
    }

    private func pageFooterRow(labelled: Bool) -> some View {
        HStack(spacing: TrailLayout.compactToolbarSpacing) {
            Button { navigateSheet(currentPageNumber - 2) } label: {
                Image(systemName: "chevron.left")
                    .frame(width: TrailLayout.touchTarget, height: TrailLayout.touchTarget)
            }
            .disabled(currentPageNumber == 1)
            .accessibilityLabel("Previous Page")
            .accessibilityIdentifier("journal-previous-page")
            Text("Page \(currentPageNumber) of \(sheets.count)")
                .font(TrailTypography.caption).monospacedDigit()
                .foregroundStyle(TrailTheme.mutedInk)
                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("journal-page-count")
            Button { navigateSheet(currentPageNumber) } label: {
                Image(systemName: "chevron.right")
                    .frame(width: TrailLayout.touchTarget, height: TrailLayout.touchTarget)
            }
            .disabled(currentPageNumber == sheets.count)
            .accessibilityLabel("Next Page")
            .accessibilityIdentifier("journal-next-page")
            Spacer(minLength: TrailLayout.controlGap)
            Button(action: addPage) {
                Label("Add Page", systemImage: "doc.badge.plus")
                    .labelStyle(EditorNewNoteLabelStyle(compact: !labelled))
                    .frame(minWidth: TrailLayout.touchTarget, minHeight: TrailLayout.touchTarget)
            }
            .disabled(entry.pageIDs.count >= JournalNotePage.maximumPages)
            .accessibilityLabel("Add Page")
            .accessibilityIdentifier("journal-add-page")
        }
        .buttonStyle(.borderless).foregroundStyle(theme.accent)
    }

    private func visibleImages(on sheet: JournalPageSlice) -> [JournalImage] {
        activePage.images.filter { image in
            CGRect(x: image.x, y: image.y, width: image.width, height: image.height).intersects(sheet.sourceRect)
        }
    }

    private func placedImage(_ image: JournalImage, on sheet: JournalPageSlice) -> some View {
        PlacedJournalImage(image: imageBinding(image, offset: sheet.sourceOffset), selected: $selectedImage,
                           arranging: arrangingImages && inputMode.editsPage, theme: theme, save: save,
                           pageHeight: TrailLayout.pageContentBottom,
                           minimumY: sheet.clipRect.minY + TrailLayout.pageEdgeInset,
                           delete: { removeImage(image.id) })
            .allowsHitTesting(arrangingImages && inputMode.editsPage)
    }

    private func updateTypedPage(_ text: String, _ roles: [JournalParagraphRole], sourceID: UUID) {
        guard var page = entry.page(id: sourceID) else { return }
        page.bodyText = text; page.bodyParagraphStyles = roles
        entry.updatePage(page)
    }

    @ViewBuilder private func sheetText(_ sheet: JournalPageSlice, renderScale: CGFloat) -> some View {
        if inputMode == .type && !arrangingImages {
            JournalTypingView(text: pageBinding.bodyText, roles: pageBinding.bodyParagraphStyles,
                              role: Binding(get: { paragraphRole }, set: { if currentPageID == sheet.sourcePage.id { paragraphRole = $0 } }),
                              images: activePage.images, renderScale: renderScale, save: save, pageOffset: sheet.sourceOffset,
                              selectionChanged: { if currentPageID == sheet.sourcePage.id { selectedSheetIndex = $0 } },
                              onEdit: { updateTypedPage($0, $1, sourceID: sheet.sourcePage.id) })
                .frame(width: JournalTypography.textWidth, height: TrailLayout.pageContentHeight)
                .clipped().offset(x: TrailLayout.textLeading, y: TrailLayout.pageContentTop)
        } else {
            JournalTypedContent(text: activePage.bodyText, roles: activePage.bodyParagraphStyles, images: activePage.images,
                                pageHeight: TrailLayout.fixedSheetHeight, pageOffset: sheet.sourceOffset, raster: pageMetrics.raster, renderScale: renderScale)
                .equatable()
        }
    }

    @ViewBuilder private func sheetInk(_ sheet: JournalPageSlice) -> some View {
        #if os(iOS)
        PencilLayer(ink: pageBinding.ink, appearance: writing, showTools: showAppleTools && inputMode.capturesInk && !arrangingImages,
                    undo: undoInk, erase: eraseInk, save: save, allowsDrawing: inputMode.capturesInk && !arrangingImages,
                    isReadOnly: !inputMode.editsPage, sourceRect: sheet.sourceRect)
            .frame(width: TrailLayout.pageWidth, height: sheet.clipRect.height)
            .offset(y: sheet.clipRect.minY)
            .allowsHitTesting(!arrangingImages && inputMode.capturesInk)
        #else
        JournalPencilDrawing(ink: activePage.ink, sourceRect: sheet.sourceRect)
            .offset(y: sheet.clipRect.minY).allowsHitTesting(false)
        DesktopLayer(strokes: pageBinding.desktopInk, appearance: writing, undo: undoInk, erase: eraseInk, save: save,
                     allowsDrawing: inputMode.capturesInk && !arrangingImages, isReadOnly: !inputMode.editsPage,
                     pageOffset: sheet.sourceOffset, sourceRect: sheet.sourceRect)
            .allowsHitTesting(!arrangingImages && inputMode.capturesInk)
        #endif
    }

    private func sheetContents(_ sheet: JournalPageSlice, renderScale: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(visibleImages(on: sheet)) { image in placedImage(image, on: sheet) }
            sheetText(sheet, renderScale: renderScale)
            sheetInk(sheet)
        }
        .frame(width: TrailLayout.pageWidth, height: TrailLayout.fixedSheetHeight, alignment: .topLeading)
        .mask(alignment: .topLeading) {
            Rectangle().frame(width: sheet.clipRect.width, height: sheet.clipRect.height).offset(y: sheet.clipRect.minY)
        }
    }

    private func navigateSheet(_ index: Int) {
        guard sheets.indices.contains(index) else { return }
        let sheet = sheets[index]
        selectedPageID = sheet.sourcePage.id
        selectedSheetIndex = sheet.index
        selectedImage = nil
        arrangingImages = false
        TrailFeedback.changedSelection()
    }

    private func imageBinding(_ fallback: JournalImage, offset: CGFloat) -> Binding<JournalImage> {
        let sourceID = currentPageID
        let id = fallback.id
        return Binding(get: {
            var image = entry.page(id: sourceID)?.images.first { $0.id == id } ?? fallback
            image.y -= offset
            return image
        }, set: { image in
            guard var page = entry.page(id: sourceID), let index = page.images.firstIndex(where: { $0.id == id }) else { return }
            var image = image; image.y += offset
            page.images[index] = image
            entry.updatePage(page)
        })
    }

    private func clearSheetText() {
        var page = activePage
        let layout = RuledTextLayout(text: page.bodyText, roles: page.bodyParagraphStyles, images: page.images)
        let range = activeSheet.textRange(using: layout)
        layout.storage.replaceCharacters(in: range, with: "")
        page.bodyText = layout.storage.string
        page.bodyParagraphStyles = JournalTypography.roles(in: layout.storage, fallback: .body)
        entry.updatePage(page)
    }

    private func addPage() {
        guard let id = entry.addPage() else { return }
        selectedPageID = id
        selectedSheetIndex = 0
        inputMode = .write
        save()
        TrailFeedback.completedAction()
    }

    private func pageMenu(compact: Bool) -> some View {
        Menu {
            Button("Add Page", systemImage: "doc.badge.plus", action: addPage)
            Button("Previous Page", systemImage: "chevron.left") { navigateSheet(currentPageNumber - 2) }
                .disabled(currentPageNumber == 1)
            Button("Next Page", systemImage: "chevron.right") { navigateSheet(currentPageNumber) }
                .disabled(currentPageNumber == sheets.count)
            Divider()
            Picker("Go to Page", selection: Binding(get: { activeSheet.id }, set: { id in
                if let index = sheets.firstIndex(where: { $0.id == id }) { navigateSheet(index) }
            })) {
                ForEach(Array(sheets.enumerated()), id: \.element.id) { index, sheet in
                    Text("Page \(index + 1)").tag(sheet.id)
                }
            }
        } label: {
            if compact {
                VStack(spacing: 0) {
                    Image(systemName: "doc.on.doc")
                    Text("\(currentPageNumber)/\(sheets.count)").font(TrailTypography.caption)
                }.frame(width: TrailLayout.touchTarget, height: TrailLayout.touchTarget)
            } else {
                toolbarLabel("Page \(currentPageNumber) of \(sheets.count)", icon: "doc.on.doc", compact: false)
            }
        }
        .help("Page \(currentPageNumber) of \(sheets.count) · Add or switch pages")
        .accessibilityLabel("Pages")
        .accessibilityValue("Page \(currentPageNumber) of \(sheets.count)")
    }

    private var editorToolbar: some View {
        GeometryReader { proxy in
            let layout = EditorToolbarLayout(availableWidth: proxy.size.width - 2 * TrailLayout.toolbarHorizontalPadding)
            let capsuleWidth = min(proxy.size.width, layout.capsuleWidth)
            toolbarRow(layout: layout)
                .frame(width: max(0, capsuleWidth - 2 * TrailLayout.toolbarHorizontalPadding))
                .font(TrailTypography.toolbar)
                .buttonStyle(.borderless)
                .padding(.horizontal, TrailLayout.toolbarHorizontalPadding)
                .padding(.vertical, TrailLayout.toolbarVerticalPadding)
                .trailEditorGlass()
                .frame(maxWidth: .infinity, alignment: .center)
        }
        .frame(maxWidth: TrailLayout.editorToolbarMaxWidth)
        .frame(height: TrailLayout.toolbarHeight + 2 * TrailLayout.toolbarVerticalPadding)
        .padding(.horizontal, TrailLayout.pageViewportPadding)
        .padding(.top, TrailLayout.pageViewportPadding)
        .padding(.bottom, TrailLayout.toolbarVerticalPadding)
        .frame(maxWidth: .infinity)
    }

    private func toolbarRow(layout: EditorToolbarLayout) -> some View {
        HStack(spacing: layout.spacing) {
            Button { showingDetails.toggle() } label: {
                Image(systemName: "doc.text")
                    .frame(width: TrailLayout.touchTarget, height: TrailLayout.touchTarget)
            }
            .help(inputMode.editsPage ? "Edit title, question and group" : "View note details")
            .accessibilityLabel("Note Details")
            .popover(isPresented: $showingDetails, arrowEdge: .top) { noteDetails }

            if layout.separatePages { pageMenu(compact: !layout.labelledTools) }
            modePicker(labelled: layout.labelledModes)

            if layout.directContextTool {
                contextTool(compact: !layout.labelledTools)
                    .frame(width: layout.labelledTools ? TrailLayout.editorContextToolWidth : TrailLayout.touchTarget)
                    .opacity(inputMode.editsPage ? 1 : 0)
                    .allowsHitTesting(inputMode.editsPage)
                    .disabled(!inputMode.editsPage)
                    .accessibilityHidden(!inputMode.editsPage)
                    .animation(reduceMotion ? nil : TrailMotion.modeSelection, value: inputMode.editsPage)
            }
            if layout.directImageTools {
                Menu { imageMenuActions } label: { toolbarLabel("Image", icon: "photo.badge.plus", compact: !layout.labelledTools) }
                    .frame(width: layout.labelledTools ? TrailLayout.editorImageToolWidth : TrailLayout.touchTarget)
                    .menuIndicator(.hidden)
                    .help("Add, paste or arrange images").accessibilityLabel("Add Image")
                    .opacity(inputMode.editsPage ? 1 : 0).allowsHitTesting(inputMode.editsPage)
                    .disabled(!inputMode.editsPage)
                    .accessibilityHidden(!inputMode.editsPage)
                Button { undoInk += 1 } label: {
                    Image(systemName: "arrow.uturn.backward")
                        .frame(width: TrailLayout.touchTarget, height: TrailLayout.touchTarget)
                }
                .disabled(arrangingImages || !inputMode.editsPage).help("Undo drawing or erasing").accessibilityLabel("Undo Ink Change")
                .opacity(inputMode.editsPage ? 1 : 0).allowsHitTesting(inputMode.editsPage)
                .accessibilityHidden(!inputMode.editsPage)
            }
            Spacer(minLength: 0)
            Menu {
                if !layout.separatePages { pageMenu(compact: false); Divider() }
                if inputMode.editsPage {
                    if !layout.directContextTool {
                        if inputMode == .type { paragraphStylePicker }
                        else { Button("Writing Tools…", systemImage: writing.style.icon) { showingInkSettings = true } }
                        Divider()
                    }
                    if !layout.directImageTools {
                        imageMenuActions
                        Divider()
                        Button("Undo Ink Change", systemImage: "arrow.uturn.backward") { undoInk += 1 }.disabled(arrangingImages)
                        Divider()
                    }
                    morePageActions(includeImageRemoval: layout.directImageTools)
                } else {
                    Button("Note Details", systemImage: "doc.text") { showingDetails = true }
                    Button("Edit Note", systemImage: "pencil") { inputMode = .write }
                    Divider()
                    DeleteNoteButton(action: deleteNote)
                }
            } label: { Image(systemName: "ellipsis").frame(width: TrailLayout.touchTarget, height: TrailLayout.touchTarget) }
            .menuIndicator(.hidden)
            .help("Pages and more actions").accessibilityLabel("More Page Actions")
            .popover(isPresented: Binding(get: { showingInkSettings && !layout.directContextTool }, set: { showingInkSettings = $0 }), arrowEdge: .top) { inkSettings }

            Button(action: newNote) {
                Label("New", systemImage: "plus").foregroundStyle(TrailPalette.onAccent).labelStyle(EditorNewNoteLabelStyle(compact: !layout.labelledTools))
            }
            .buttonBorderShape(.capsule).trailEditorPrimaryAction().tint(theme.accent)
            .frame(minWidth: TrailLayout.touchTarget, minHeight: TrailLayout.touchTarget)
            .help("Create a new note").accessibilityLabel("New Note").accessibilityIdentifier("journal-new-note")
            .trailControlBounds("journal-new-note")
        }
        .frame(height: TrailLayout.toolbarHeight)
        .trailObserveControlBounds(observeToolbarLayout)
    }

    private func modePicker(labelled: Bool) -> some View {
        HStack(spacing: 0) {
            ForEach(JournalInputMode.allCases, id: \.self) { mode in
                Button {
                    withTransaction(Transaction(animation: nil)) { inputMode = mode }
                } label: {
                    HStack(spacing: TrailLayout.modeLabelSpacing) {
                        if labelled { Image(systemName: mode.icon) }
                        Text(mode.rawValue)
                    }
                    .frame(minWidth: TrailLayout.touchTarget, maxWidth: .infinity, minHeight: TrailLayout.touchTarget)
                    .contentShape(Rectangle())
                    .foregroundStyle(inputMode == mode ? theme.accent : TrailTheme.mutedInk)
                    .background {
                        Capsule().fill(theme.accent.opacity(inputMode == mode ? TrailPalette.selectionOpacity : 0))
                            .padding(.vertical, TrailLayout.modePickerInset)
                    }
                    .contentTransition(.identity)
                }
                .buttonStyle(.plain)
                .help(mode.rawValue)
                .accessibilityLabel(mode.rawValue)
                .accessibilityIdentifier("journal-mode-\(mode.rawValue.lowercased())")
                .accessibilityAddTraits(inputMode == mode ? .isSelected : [])
                .frame(maxWidth: .infinity, minHeight: TrailLayout.touchTarget)
                .trailControlBounds("journal-mode-\(mode.rawValue.lowercased())")
            }
        }
        .padding(.horizontal, TrailLayout.modePickerInset)
        .frame(width: labelled ? TrailLayout.inputModePickerWidth : TrailLayout.compactModePickerWidth, height: TrailLayout.touchTarget)
        .background(theme.paper.opacity(TrailPalette.sidebarPaperOpacity), in: Capsule())
        .overlay { Capsule().strokeBorder(TrailTheme.ink.opacity(TrailPalette.controlBorderOpacity), lineWidth: TrailLayout.controlBorderWidth) }
        .animation(reduceMotion ? nil : TrailMotion.modeSelection, value: inputMode)
        .accessibilityElement(children: .contain).accessibilityLabel("Page mode").accessibilityValue(inputMode.rawValue)
    }

    @ViewBuilder private func contextTool(compact: Bool) -> some View {
        if arrangingImages {
            Button {
                arrangingImages = false; selectedImage = nil; TrailFeedback.completedAction()
            } label: { toolbarLabel("Done", icon: "checkmark", compact: compact) }
            .help("Finish arranging images").accessibilityLabel("Done Arranging Images")
        } else if inputMode == .type {
            Menu { paragraphStylePicker } label: { toolbarLabel(paragraphRole.rawValue.capitalized, icon: "textformat", compact: compact) }
                .menuIndicator(.hidden)
                .help("Paragraph style · fixed default sizes").accessibilityLabel("Text Style: \(paragraphRole.label)")
        } else {
            Button { showingInkSettings.toggle() } label: {
                toolbarLabel("\(writing.style.title) · \(Int(writing.width))", icon: writing.style.icon, compact: compact)
                    .foregroundStyle(writing.style == .eraser ? theme.accent : writing.color.color)
            }
            .help("Writing tool, eraser, ink color and size").accessibilityLabel("Writing Tools: \(writing.style.title)")
            .popover(isPresented: Binding(get: { showingInkSettings && inputMode == .write }, set: { showingInkSettings = $0 }), arrowEdge: .top) { inkSettings }
        }
    }

    private var paragraphStylePicker: some View {
        Picker("Text style", selection: Binding(get: { paragraphRole }, set: {
            if paragraphRole != $0 { TrailFeedback.changedSelection() }
            paragraphRole = $0
        })) {
            ForEach(JournalParagraphRole.allCases, id: \.self) { Text($0.label).tag($0) }
        }
    }

    @ViewBuilder private var imageMenuActions: some View {
        Button("Choose Image Files", systemImage: "folder") { imageDestinationID = currentPageID; imageDestinationOffset = activeSheet.sourceOffset; importingImages = true }
        Button("Choose from Photos", systemImage: "photo") { imageDestinationID = currentPageID; imageDestinationOffset = activeSheet.sourceOffset; showingPhotos = true }
        Button("Paste Image", systemImage: "doc.on.clipboard", action: pasteImages)
        Divider()
        Button(arrangingImages ? "Finish Arranging" : "Move & Resize Images",
               systemImage: arrangingImages ? "checkmark" : "arrow.up.left.and.arrow.down.right") {
            arrangingImages.toggle()
            if !arrangingImages { selectedImage = nil }
        }.disabled(activePage.images.isEmpty)
        if let selectedImage, arrangingImages {
            Button("Remove Selected Image", systemImage: "trash", role: .destructive) {
                removeImage(selectedImage)
            }
        }
    }

    @ViewBuilder private func morePageActions(includeImageRemoval: Bool = true) -> some View {
        #if os(iOS)
        Button(showAppleTools ? "Hide Apple Drawing Tools" : "Show Apple Drawing Tools",
               systemImage: "pencil.tip.crop.circle") {
            inputMode = .write
            arrangingImages = false
            showAppleTools.toggle()
        }
        Divider()
        #endif
        if includeImageRemoval, let selectedImage, arrangingImages {
            Button("Remove Selected Image", systemImage: "trash", role: .destructive) {
                removeImage(selectedImage)
            }
        }
        Button("Clear Ink…", systemImage: "eraser", role: .destructive) { confirmErase = true }
            .disabled(arrangingImages)
        Button("Clear Typed Text…", systemImage: "text.badge.minus", role: .destructive) { confirmClearText = true }
            .disabled(activePage.bodyText.isEmpty)
        Divider()
        DeleteNoteButton(action: deleteNote)
    }

    @ViewBuilder private func toolbarLabel(_ title: String, icon: String, compact: Bool) -> some View {
        if compact {
            Image(systemName: icon).font(.system(size: TrailLayout.toolbarSymbolSize, weight: .medium))
                .frame(width: TrailLayout.touchTarget, height: TrailLayout.touchTarget)
        } else {
            Label(title, systemImage: icon).padding(.horizontal, TrailLayout.toolbarHorizontalPadding).frame(height: TrailLayout.toolbarHeight)
        }
    }

    // Capture the presenting editor's size class. An iPad popover can itself
    // report compact width even when its journal window is regular width.
    private var compactPanelPresentation: Bool {
        #if os(iOS)
        horizontalSizeClass == .compact || UIDevice.current.userInterfaceIdiom == .phone
        #else
        false
        #endif
    }

    private var noteDetails: some View {
        TrailEditorPanel(theme: theme, compactPresentation: compactPanelPresentation) {
            VStack(alignment: .leading, spacing: TrailLayout.fieldSpacing) {
                HStack {
                    Text("Note details").font(TrailTypography.headline)
                    Spacer()
                    Button { showingDetails = false } label: {
                        Text("Done").frame(minWidth: TrailLayout.touchTarget, minHeight: TrailLayout.touchTarget).contentShape(Rectangle())
                    }.buttonStyle(.plain).help("Close note details").accessibilityLabel("Close note details")
                }
                if inputMode.editsPage {
                    TextField("Title", text: $entry.title).textFieldStyle(.roundedBorder)
                        .font(TrailTypography.fieldTitle)
                        .accessibilityLabel("Note title")
                    TextField("What do you want to find out?", text: $entry.question, axis: .vertical)
                        .font(TrailTypography.body)
                        .textFieldStyle(.roundedBorder).lineLimit(2...4)
                        .accessibilityLabel("Research question")
                    Divider()
                    Menu {
                        Picker("Group", selection: $entry.groupID) {
                            Text("Ungrouped").tag(Optional<UUID>.none)
                            ForEach(groups) { group in Text(group.name).tag(Optional(group.id)) }
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: TrailLayout.libraryControlSpacing) {
                            Text("Group").font(TrailTypography.caption).foregroundStyle(TrailTheme.mutedInk)
                            HStack(spacing: TrailLayout.controlGap) {
                                Text(groups.first { $0.id == entry.groupID }?.name ?? "Ungrouped")
                                    .font(TrailTypography.body)
                                    .foregroundStyle(theme.accent)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .multilineTextAlignment(.leading)
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.down").font(TrailTypography.caption)
                            }
                        }.frame(maxWidth: .infinity, minHeight: TrailLayout.touchTarget, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Group")
                    .accessibilityValue(groups.first { $0.id == entry.groupID }?.name ?? "Ungrouped")
                    #if os(macOS)
                    Button(grouping ? "Grouping…" : "Suggest a Group", systemImage: "sparkles") {
                        showingDetails = false
                        organize()
                    }
                    .disabled(grouping || (entry.title + entry.question + entry.allBodyText).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    #endif
                    Divider()
                    DisclosureGroup("Page actions") {
                        VStack(alignment: .leading, spacing: TrailLayout.libraryControlSpacing) {
                            Button("Clear Ink…", systemImage: "eraser", role: .destructive) {
                                showingDetails = false
                                confirmErase = true
                            }.disabled(arrangingImages)
                            Button("Clear Typed Text…", systemImage: "text.badge.minus", role: .destructive) {
                                showingDetails = false
                                confirmClearText = true
                            }.disabled(activePage.bodyText.isEmpty)
                        }
                    }
                    .frame(minHeight: TrailLayout.touchTarget)
                } else {
                    Text(entry.threadTitle).font(TrailTypography.fieldTitle).textSelection(.enabled)
                    if !entry.question.isEmpty {
                        Text(entry.question).font(TrailTypography.body).textSelection(.enabled)
                    }
                    Label(groups.first { $0.id == entry.groupID }?.name ?? "Ungrouped", systemImage: "folder")
                        .font(TrailTypography.subheadline).foregroundStyle(TrailTheme.mutedInk)
                    Button("Edit Note", systemImage: "pencil") {
                        inputMode = .type
                        showingDetails = false
                    }.buttonStyle(.bordered)
                }
                Divider()
                Label(entry.isArchived ? "Archived · available offline" : "Active note", systemImage: entry.isArchived ? "archivebox" : "tray")
                    .font(TrailTypography.caption).foregroundStyle(TrailTheme.mutedInk)
                ArchiveNoteButton(isArchived: entry.isArchived) {
                    entry.setArchived(!entry.isArchived)
                    save()
                    showingDetails = false
                    TrailFeedback.completedAction()
                }
                .frame(minHeight: TrailLayout.touchTarget)
                Divider()
                DeleteNoteButton {
                    showingDetails = false
                    deleteNote()
                }
            }
        }
        .trailPrivacyShield(theme: theme)
    }

    private func removeImage(_ id: UUID) {
        guard inputMode.editsPage else { return }
        pageBinding.wrappedValue.images.removeAll { $0.id == id }
        if selectedImage == id { selectedImage = nil }
        if activePage.images.isEmpty { arrangingImages = false }
        save()
    }

    private var inkSettings: some View {
        TrailEditorPanel(theme: theme, compactPresentation: compactPanelPresentation) {
            VStack(alignment: .leading, spacing: TrailLayout.sectionSpacing) {
                HStack {
                    Text("Writing tools").font(TrailTypography.headline)
                    Spacer(minLength: 0)
                    Button { showingInkSettings = false } label: {
                        Text("Done").frame(minWidth: TrailLayout.touchTarget, minHeight: TrailLayout.touchTarget)
                    }.buttonStyle(.plain).accessibilityLabel("Close writing tools")
                }
                Picker("Tool", selection: $writing.style) {
                    ForEach(WritingStyle.allCases, id: \.self) { style in
                        Label(style.title, systemImage: style.icon).tag(style).help(style.title)
                    }
                }.pickerStyle(.segmented).labelsHidden().labelStyle(.iconOnly)
                    .accessibilityLabel("Writing tool").accessibilityValue(writing.style.title)
                if writing.style == .eraser {
                    Text("Drag over the part of the ink you want to erase. The rest of the stroke stays. Undo restores your last erasing gesture.")
                        .font(TrailTypography.footnote).foregroundStyle(TrailPalette.secondaryText)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: TrailLayout.touchTarget), spacing: 0)], spacing: 0) {
                        ForEach(WritingColor.allCases, id: \.self) { color in
                            Button { writing.color = color } label: {
                                Circle().fill(color.color).frame(width: 25, height: 25)
                                    .padding(4)
                                    .overlay { Circle().strokeBorder(writing.color == color ? theme.accent : .clear, lineWidth: 2) }
                                    .frame(width: TrailLayout.touchTarget, height: TrailLayout.touchTarget).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("\(color.title) ink")
                            .accessibilityAddTraits(writing.color == color ? .isSelected : [])
                            .help(color.title)
                        }
                    }
                }
            VStack(alignment: .leading, spacing: TrailLayout.libraryControlSpacing) {
                HStack {
                    Text(writing.style == .eraser ? "Size" : "Thickness").font(TrailTypography.subheadline)
                    Spacer(minLength: TrailLayout.controlGap)
                    Text("\(Int(writing.width)) pt").font(TrailTypography.caption)
                        .fixedSize(horizontal: true, vertical: false)
                }
                    Slider(value: $writing.width, in: writing.style.widthRange, step: 1) { editing in
                        if !editing { TrailFeedback.changedSelection() }
                    }
                        .accessibilityLabel(writing.style == .eraser ? "Eraser size" : "Stroke thickness")
                }
                #if os(iOS)
                Divider()
                Button("Apple Drawing Tools", systemImage: "pencil.tip.crop.circle") {
                    showAppleTools.toggle()
                    showingInkSettings = false
                }
                #endif
            }
        }
        .trailPrivacyShield(theme: theme)
    }

    private func addImage(_ data: Data, to pageID: UUID? = nil, offset destinationOffset: CGFloat? = nil) {
        guard inputMode.editsPage else { return }
        let destination = pageID ?? currentPageID
        guard var updatedPage = entry.page(id: destination) else { return }
        guard data.count <= JournalSecurityLimits.maximumImageBytes,
              entry.allImages.count < JournalSecurityLimits.maximumImages else {
            imageIssue = "Use an image smaller than 8 MB, with at most 24 images per note."; return
        }
        do { try JournalSecurityLimits.validateImage(data) }
        catch { imageIssue = error.localizedDescription; return }
        guard journalPlatformImage(data) != nil else {
            imageIssue = "This image could not be opened."; return
        }
        var image = JournalImage(data: data)
        let offset = destinationOffset ?? (destination == currentPageID ? activeSheet.sourceOffset : 0)
        image.move(to: CGPoint(x: image.x, y: image.y + offset),
                   pageHeight: offset + TrailLayout.pageContentBottom,
                   minimumY: offset + TrailLayout.pageContentTop + TrailLayout.pageEdgeInset)
        updatedPage.images.append(image)
        var updated = entry; updated.updatePage(updatedPage)
        do { try JournalSecurityLimits.validate(updated) }
        catch { imageIssue = error.localizedDescription; return }
        entry = updated
        if destination == currentPageID {
            selectedImage = image.id; arrangingImages = true
        }
        imageIssue = nil
        save()
    }

    private func pasteImages() {
        guard inputMode.editsPage else { return }
        #if os(iOS)
        let images = UIPasteboard.general.images ?? []
        let data = images.compactMap { $0.pngData() }
        #else
        let images = NSPasteboard.general.readObjects(forClasses: [NSImage.self]) as? [NSImage] ?? []
        let data = images.compactMap { image in
            image.tiffRepresentation.flatMap { NSBitmapImageRep(data: $0)?.representation(using: .png, properties: [:]) }
        }
        #endif
        guard !data.isEmpty else { imageIssue = "Copy an image first, then choose Paste."; return }
        for image in data { addImage(image) }
    }
}

#if os(iOS)
struct PencilLayer: UIViewRepresentable {
    @Binding var ink: Data
    let appearance: InkAppearance
    let showTools: Bool
    let undo: Int
    let erase: Bool
    let save: () -> Void
    var allowsDrawing = true
    var isReadOnly = false
    var sourceRect = CGRect(x: 0, y: 0, width: TrailLayout.pageWidth, height: TrailLayout.minimumPageHeight)
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> PKCanvasView {
        let canvas = JournalPageCanvas()
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.isScrollEnabled = false
        canvas.isUserInteractionEnabled = allowsDrawing && !isReadOnly
        canvas.drawingPolicy = .anyInput
        canvas.tool = appearance.pencilTool
        canvas.drawing = (try? PKDrawing(data: ink)) ?? PKDrawing()
        canvas.pageOrigin = sourceRect.minY
        context.coordinator.appliedInk = ink
        canvas.delegate = context.coordinator
        context.coordinator.configureInput(canvas)
        return canvas
    }
    func updateUIView(_ canvas: PKCanvasView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        if let canvas = canvas as? JournalPageCanvas { canvas.pageOrigin = sourceRect.minY }
        // An empty PKDrawing has CGRect.null bounds (maxY is infinity).
        // Passing that to UIScrollView creates nonfinite native hit-test geometry.
        let inkBounds = canvas.drawing.bounds
        let inkBottom = inkBounds.isNull || !inkBounds.maxY.isFinite ? 0 : max(0, inkBounds.maxY)
        let contentSize = CGSize(width: TrailLayout.pageWidth, height: max(sourceRect.maxY, inkBottom))
        if canvas.contentSize != contentSize { canvas.contentSize = contentSize }
        let pageOffset = CGPoint(x: 0, y: sourceRect.minY)
        if canvas.contentOffset != pageOffset { canvas.setContentOffset(pageOffset, animated: false) }
        coordinator.configureInput(canvas)
        if coordinator.appliedInk != ink {
            coordinator.appliedInk = ink
            canvas.drawing = (try? PKDrawing(data: ink)) ?? PKDrawing()
        }
        if coordinator.lastUndo != undo {
            coordinator.lastUndo = undo
            DispatchQueue.main.async {
                guard !coordinator.parent.isReadOnly else { return }
                canvas.undoManager?.undo()
            }
        }
        if coordinator.lastErase != erase {
            coordinator.lastErase = erase
            DispatchQueue.main.async {
                guard !coordinator.parent.isReadOnly else { return }
                let cleared = JournalInkPageClear.pencil(canvas.drawing, in: coordinator.parent.sourceRect)
                let before = canvas.drawing
                canvas.undoManager?.registerUndo(withTarget: canvas) { $0.drawing = before }
                canvas.drawing = cleared
            }
        }
    }
    static func dismantleUIView(_ canvas: PKCanvasView, coordinator: Coordinator) {
        coordinator.isDismantled = true
        coordinator.toolPicker.setVisible(false, forFirstResponder: canvas)
        if coordinator.observingToolPicker { coordinator.toolPicker.removeObserver(canvas) }
        coordinator.observingToolPicker = false
    }
    final class Coordinator: NSObject, PKCanvasViewDelegate {
        var parent: PencilLayer
        var lastUndo: Int
        var lastErase: Bool
        var appliedInk: Data
        let toolPicker = PKToolPicker()
        var showingTools = false
        var observingToolPicker = false
        var drawingWasAllowed = false
        var isDismantled = false
        var appliedAppearance: InkAppearance
        init(_ parent: PencilLayer) {
            self.parent = parent
            lastUndo = parent.undo
            lastErase = parent.erase
            appliedInk = parent.ink
            appliedAppearance = parent.appearance
        }
        // The app palette owns hidden-picker input. PencilKit owns visible
        // picker input, including items that intentionally don't draw ink.
        func configureInput(_ canvas: PKCanvasView) {
            let allowsDrawing = parent.allowsDrawing && !parent.isReadOnly
            let usesNativeTools = parent.showTools && allowsDrawing
            let returningToApp = observingToolPicker && !usesNativeTools
            let appearanceChanged = appliedAppearance != parent.appearance
            let activateCanvas = allowsDrawing && (!drawingWasAllowed || showingTools != usesNativeTools)

            if usesNativeTools {
                if !observingToolPicker {
                    toolPicker.selectedTool = parent.appearance.pencilTool
                    toolPicker.addObserver(canvas)
                    observingToolPicker = true
                } else if appearanceChanged {
                    toolPicker.selectedTool = parent.appearance.pencilTool
                }
                // Do not override drawingEnabled here: native navigation and
                // other non-inking picker items legitimately disable drawing.
            } else {
                if observingToolPicker {
                    toolPicker.setVisible(false, forFirstResponder: canvas)
                    toolPicker.removeObserver(canvas)
                    observingToolPicker = false
                }
                if appearanceChanged || returningToApp { canvas.tool = parent.appearance.pencilTool }
                restoreAppInput(canvas, allowsDrawing: allowsDrawing)
            }
            appliedAppearance = parent.appearance
            canvas.isUserInteractionEnabled = allowsDrawing
            if !allowsDrawing, canvas.isFirstResponder { canvas.resignFirstResponder() }

            let presentationChanged = showingTools != usesNativeTools
            showingTools = usesNativeTools
            drawingWasAllowed = allowsDrawing
            if presentationChanged || activateCanvas {
                DispatchQueue.main.async { [weak self, weak canvas] in
                    guard let self, let canvas, !self.isDismantled else { return }
                    let allowed = self.parent.allowsDrawing && !self.parent.isReadOnly
                    let visible = self.parent.showTools && allowed
                    if allowed && canvas.window != nil && (visible || activateCanvas) { canvas.becomeFirstResponder() }
                    self.toolPicker.setVisible(visible, forFirstResponder: canvas)
                    if !visible { self.restoreAppInput(canvas, allowsDrawing: allowed) }
                }
            }
        }

        private func restoreAppInput(_ canvas: PKCanvasView, allowsDrawing: Bool) {
            canvas.drawingPolicy = .anyInput
            if #available(iOS 18.0, *) { canvas.isDrawingEnabled = allowsDrawing }
            canvas.drawingGestureRecognizer.isEnabled = allowsDrawing
        }

        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
            guard !parent.isReadOnly else { return }
            let data = canvasView.drawing.strokes.isEmpty ? Data() : canvasView.drawing.dataRepresentation()
            guard data != appliedInk else { return }
            appliedInk = data
            parent.ink = data
            parent.save()
        }
    }
}

final class JournalPageCanvas: PKCanvasView {
    var pageOrigin: CGFloat = 0 { didSet { if pageOrigin != oldValue { setNeedsLayout() } } }
    override func layoutSubviews() {
        super.layoutSubviews()
        if contentOffset.y != pageOrigin { setContentOffset(CGPoint(x: 0, y: pageOrigin), animated: false) }
    }
}
#else
struct DesktopLayer: View {
    @Binding var strokes: [InkStroke]
    let appearance: InkAppearance
    let undo: Int
    let erase: Bool
    let save: () -> Void
    var allowsDrawing = true
    var isReadOnly = false
    var pageOffset: CGFloat = 0
    var sourceRect = CGRect(x: 0, y: 0, width: TrailLayout.pageWidth, height: TrailLayout.minimumPageHeight)
    @State private var current = InkStroke()
    @State private var gestureStart: [InkStroke]?
    @State private var lastPoint: InkPoint?
    @State private var gestureExpectedIDs: [UUID]?
    @State private var history = JournalInkHistory()
    var body: some View {
        JournalStrokeDrawing(strokes: strokes + [current])
        .offset(y: -pageOffset)
        .overlay {
            if current.appearance.style == .eraser, let lastPoint {
                Circle().strokeBorder(TrailPalette.secondaryText, lineWidth: TrailLayout.controlBorderWidth)
                    .frame(width: current.appearance.width, height: current.appearance.width)
                    .position(x: lastPoint.x, y: lastPoint.y - pageOffset)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged {
                guard allowsDrawing else { return }
                guard sourceRect.contains(CGPoint(x: $0.location.x, y: $0.location.y + pageOffset)) else {
                    if current.appearance.style == .eraser { lastPoint = nil }
                    else { finishGesture() }
                    return
                }
                if gestureStart == nil { gestureStart = strokes; current = InkStroke(appearance: appearance) }
                if let gestureExpectedIDs, gestureExpectedIDs != strokes.map(\.id) {
                    gestureStart = strokes
                    if current.appearance.style == .eraser { lastPoint = nil }
                }
                let point = InkPoint(x: $0.location.x, y: $0.location.y + pageOffset)
                if current.appearance.style == .eraser {
                    let remaining = JournalStrokeEraser.removing(from: strokes, start: lastPoint ?? point, end: point,
                                                                 width: current.appearance.width, within: sourceRect)
                    if remaining.map(\.id) != strokes.map(\.id) { strokes = remaining; save() }
                } else { current.points.append(point) }
                lastPoint = point
                gestureExpectedIDs = strokes.map(\.id)
            }
            .onEnded { _ in
                finishGesture()
            }, including: allowsDrawing ? .all : .none)
        .onChange(of: allowsDrawing) { _, editing in if !editing { finishGesture() } }
        .onChange(of: undo) { _, _ in
            guard !isReadOnly else { return }
            finishGesture()
            var restored = strokes
            if history.undo(&restored) { strokes = restored; save() }
        }
        .onChange(of: erase) { _, _ in
            guard !isReadOnly else { return }
            finishGesture()
            let remaining = JournalInkPageClear.desktop(strokes, in: sourceRect)
            history.record(before: strokes, after: remaining)
            strokes = remaining; save()
        }
    }

    private func finishGesture() {
        guard let before = gestureStart else { return }
        // Preserve a sync update that arrived during a gesture. Only this editor's
        // own changes belong in its Undo history.
        let original = gestureExpectedIDs == strokes.map(\.id) ? before : strokes
        if !current.points.isEmpty { strokes.append(current); save() }
        history.record(before: original, after: strokes)
        current = InkStroke(); gestureStart = nil; lastPoint = nil; gestureExpectedIDs = nil
    }
}
#endif
