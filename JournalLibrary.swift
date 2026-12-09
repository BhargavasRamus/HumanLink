import SwiftUI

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
    static func matches(_ entry: Entry, query: String, groups: [JournalGroup]) -> Bool {
        let tokens = query.split(whereSeparator: \.isWhitespace)
        let group = groups.first { $0.id == entry.groupID }?.name ?? ""
        let text = [entry.title, entry.question, entry.bodyText, group].joined(separator: " ")
        return tokens.allSatisfy { text.range(of: String($0), options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }
}

extension Entry {
    var isBlank: Bool {
        JournalThread.oneLine(title + question + bodyText).isEmpty && ink.isEmpty && photoInk.isEmpty &&
        desktopInk.isEmpty && desktopPhotoInk.isEmpty && images.isEmpty && photo == nil
    }
    var libraryPreview: String {
        let question = JournalThread.oneLine(question)
        if !question.isEmpty { return question }
        let text = JournalThread.oneLine(bodyText)
        return text.isEmpty ? (images.isEmpty ? "A new observation awaits" : "\(images.count) \(images.count == 1 ? "image" : "images") on the page") : text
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

    private var entries: [Entry] {
        Array(journal.entries.filter { scope.includes($0) && JournalSearch.matches($0, query: search, groups: journal.groups) }.reversed())
    }
    private var suggestedCount: Int { journal.threads.filter { $0.status.isSuggested }.count }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 12) {
                Button(action: newNote) {
                    Label("New Field Note", systemImage: "plus")
                        .frame(maxWidth: .infinity, minHeight: TrailLayout.touchTarget)
                }.buttonStyle(.borderedProminent).disabled(!journal.isReady)
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(TrailTheme.mutedInk)
                    TextField("Search notes", text: $search).textFieldStyle(.plain)
                        .accessibilityLabel("Search note titles, questions, text and groups")
                    if !search.isEmpty {
                        Button { search = "" } label: {
                            Image(systemName: "xmark.circle.fill").frame(width: TrailLayout.touchTarget, height: TrailLayout.touchTarget)
                        }.buttonStyle(.plain).accessibilityLabel("Clear search")
                    }
                }
                .padding(.horizontal, 12).frame(minHeight: TrailLayout.touchTarget)
                .background(theme.paper.opacity(0.8), in: RoundedRectangle(cornerRadius: TrailLayout.panelRadius))
                .overlay { RoundedRectangle(cornerRadius: TrailLayout.panelRadius).strokeBorder(theme.accent.opacity(TrailPalette.borderOpacity)) }
                Button(action: showThreads) {
                    HStack(spacing: 10) {
                        Image(systemName: "point.3.connected.trianglepath.dotted").foregroundStyle(TrailPalette.confirmedThread)
                        Text("Red Threads").font(TrailTypography.subheadline)
                        Spacer(minLength: 4)
                        if suggestedCount > 0 {
                            Text("\(suggestedCount)").font(TrailTypography.caption)
                                .padding(.horizontal, 7).padding(.vertical, 3)
                                .background(TrailPalette.suggestedThread.opacity(0.3), in: Capsule())
                        }
                        Image(systemName: "chevron.right").font(TrailTypography.caption)
                    }.frame(minHeight: TrailLayout.touchTarget).contentShape(Rectangle())
                }
                .buttonStyle(.plain).disabled(!journal.isReady)
                .accessibilityLabel("Red Threads. \(suggestedCount) AI suggestions to review")
                if !journal.isReady {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Your journal is protected", systemImage: "lock.doc").font(TrailTypography.subheadline)
                        Text(journal.issue ?? "Unlock your device, then try opening it again.")
                            .font(TrailTypography.caption).foregroundStyle(TrailTheme.mutedInk).lineLimit(4)
                        Button("Try Again", systemImage: "arrow.clockwise") { journal.retryOpening() }.buttonStyle(.bordered)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }.padding(TrailLayout.panelPadding)

            List(selection: $selected) {
                Section {
                    scopeButton("All Notes", icon: "tray.full", value: .all, count: journal.entries.count)
                    scopeButton("Ungrouped", icon: "tray", value: .ungrouped, count: journal.entries.filter { $0.groupID == nil }.count)
                    ForEach(journal.groups) { group in
                        scopeButton(group.name, icon: "folder", value: .group(group.id),
                                    count: journal.entries.filter { $0.groupID == group.id }.count)
                    }
                } header: {
                    HStack {
                        FolioLabel(title: "COLLECTIONS", color: theme.accent)
                        Spacer()
                        Button(action: manageGroups) {
                            Image(systemName: "folder.badge.plus").frame(width: TrailLayout.touchTarget, height: TrailLayout.touchTarget)
                        }.buttonStyle(.plain).help("Add or rename groups").accessibilityLabel("Manage groups")
                    }
                }
                Section {
                    ForEach(entries) { entry in
                        NavigationLink(value: entry.id) {
                            JournalLibraryRow(entry: entry, cloudOnly: journal.isCloudOnly(entry.id), theme: theme)
                        }
                        .listRowBackground(selected == entry.id ? theme.accent.opacity(TrailPalette.selectionOpacity) : .clear)
                        .contextMenu {
                            DeleteNoteButton { deleteNote(entry.id) }
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button("Delete", systemImage: "xmark.circle.fill", role: .destructive) { deleteNote(entry.id) }
                                .tint(TrailPalette.error)
                        }
                        .accessibilityAction(named: "Delete Note") { deleteNote(entry.id) }
                    }
                    if entries.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(search.isEmpty ? "No notes in this collection" : "No matching notes").font(TrailTypography.subheadline)
                            Text(search.isEmpty ? "Add a field note to start exploring." : "Try a title, a question, or a different word.")
                                .font(TrailTypography.caption).foregroundStyle(TrailTheme.mutedInk)
                            if !search.isEmpty { Button("Clear Search") { search = "" } }
                        }.padding(.vertical, 12).listRowSeparator(.hidden)
                    }
                } header: {
                    HStack { FolioLabel(title: "FIELD NOTES", color: theme.accent); Spacer(); Text("\(entries.count)").font(TrailTypography.caption) }
                }
            }
            .listStyle(.sidebar).scrollContentBackground(.hidden).disabled(!journal.isReady)
            Divider()
            VStack(alignment: .leading, spacing: 10) {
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
                HStack {
                    Button(action: showChatGPT) {
                        Label("ChatGPT", systemImage: "sparkles").frame(minHeight: TrailLayout.touchTarget).contentShape(Rectangle())
                    }
                    Spacer()
                    Button(action: showStorage) {
                        Image(systemName: "lock.icloud").frame(width: TrailLayout.touchTarget, height: TrailLayout.touchTarget)
                    }.help("Storage & Privacy").accessibilityLabel("Storage & Privacy")
                }.buttonStyle(.plain).font(TrailTypography.subheadline)
            }.padding(.horizontal, TrailLayout.panelPadding).padding(.top, 12).padding(.bottom, 8)
        }
        .foregroundStyle(TrailTheme.ink)
        .background { TrailSurface(theme: theme).ignoresSafeArea() }
    }

    private func scopeButton(_ title: String, icon: String, value: JournalScope, count: Int) -> some View {
        Button { scope = value; selected = nil } label: {
            HStack(spacing: 10) {
                Label(title, systemImage: scope == value ? icon + ".fill" : icon).lineLimit(1)
                Spacer(minLength: 4)
                Text("\(count)").font(TrailTypography.caption).monospacedDigit()
            }
            .foregroundStyle(scope == value ? theme.accent : TrailTheme.ink)
            .frame(minHeight: TrailLayout.touchTarget).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(scope == value ? .isSelected : [])
    }
}

private struct JournalLibraryRow: View {
    let entry: Entry
    let cloudOnly: Bool
    let theme: TrailTheme
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: entry.images.isEmpty ? "doc.text" : "photo.on.rectangle")
                .foregroundStyle(theme.accent).frame(width: 24).padding(.top, 2)
            VStack(alignment: .leading, spacing: 5) {
                Text(entry.threadTitle).font(TrailTypography.subheadline).lineLimit(2)
                Text(cloudOnly ? "Available in iCloud" : entry.libraryPreview)
                    .font(TrailTypography.caption).foregroundStyle(TrailTheme.mutedInk).lineLimit(2)
            }.frame(maxWidth: .infinity, alignment: .leading)
            if cloudOnly { Image(systemName: "icloud.and.arrow.down").foregroundStyle(TrailTheme.mutedInk).accessibilityLabel("Download to open") }
        }.padding(.vertical, 7).accessibilityElement(children: .combine)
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
    private var notes: [Entry] { entries.filter { scope.includes($0) && !$0.isBlank } }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                VStack(alignment: .leading, spacing: 14) {
                    TrailMark().frame(width: 72, height: 72).accessibilityHidden(true)
                    FolioLabel(title: "THE HUMAN TRAIL", color: theme.accent)
                    Text(scope.title(groups: groups)).font(TrailTypography.hero)
                    Text("Keep your observations. Follow your questions. Connect what you discover.")
                        .font(TrailTypography.body).foregroundStyle(TrailTheme.mutedInk).fixedSize(horizontal: false, vertical: true)
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 12) { homeButtons }.fixedSize(horizontal: true, vertical: false)
                        VStack(alignment: .leading, spacing: 12) { homeButtons }
                    }
                }
                if !notes.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        FolioLabel(title: "PICK UP A THREAD", color: theme.accent)
                        ForEach(Array(notes.reversed().prefix(4))) { entry in
                            Button { openNote(entry.id) } label: {
                                HStack(spacing: 14) {
                                    Image(systemName: "doc.text").foregroundStyle(theme.accent)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(entry.threadTitle).font(TrailTypography.headline).lineLimit(1)
                                        Text(entry.libraryPreview).font(TrailTypography.caption).foregroundStyle(TrailTheme.mutedInk).lineLimit(1)
                                    }
                                    Spacer(minLength: 0)
                                    Image(systemName: "arrow.up.right").foregroundStyle(theme.accent)
                                }.padding(TrailLayout.panelPadding).frame(maxWidth: .infinity, alignment: .leading)
                                    .background(theme.paper.opacity(0.8), in: RoundedRectangle(cornerRadius: TrailLayout.panelRadius))
                            }.buttonStyle(.plain)
                                .contextMenu {
                                    DeleteNoteButton { deleteNote(entry.id) }
                                }
                        }
                    }
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        Label("Write, type, or add a photograph", systemImage: "pencil.tip")
                        Label("Collect notes around a shared question", systemImage: "folder")
                        Label("Draw a thread between connected ideas", systemImage: "point.3.connected.trianglepath.dotted")
                    }.font(TrailTypography.subheadline).foregroundStyle(TrailTheme.mutedInk)
                }
                if !notes.isEmpty {
                    Text("\(notes.count) \(notes.count == 1 ? "field note" : "field notes") · \(threads.count) \(threads.count == 1 ? "connection" : "connections")")
                        .font(TrailTypography.caption).foregroundStyle(TrailTheme.mutedInk)
                }
            }
            .padding(32).frame(maxWidth: TrailLayout.contentMaxWidth, alignment: .leading).frame(maxWidth: .infinity)
        }
        .foregroundStyle(TrailTheme.ink).background { TrailSurface(theme: theme).ignoresSafeArea() }
    }
    @ViewBuilder private var homeButtons: some View {
        Button(notes.isEmpty ? "Start Writing" : "New Field Note", systemImage: "plus", action: newNote)
            .buttonStyle(.borderedProminent).controlSize(.large)
        if entries.count > 1 {
            Button("Explore Threads", systemImage: "point.3.connected.trianglepath.dotted", action: showThreads)
                .buttonStyle(.bordered).controlSize(.large)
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
