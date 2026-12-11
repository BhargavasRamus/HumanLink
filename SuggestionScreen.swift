import SwiftUI
import UniformTypeIdentifiers

@MainActor final class JournalSuggestionSession: ObservableObject {
    @Published var sources: [JournalSuggestionSource]
    @Published var selectedIDs = Set<String>()
    @Published var drafts: [JournalSuggestionDraft] = []
    @Published private(set) var generatedWith: String?
    @Published var issue: String?
    @Published private(set) var generating = false
    @Published private(set) var importing = false
    @Published private(set) var lastAddedID: UUID?
    @Published private(set) var notice: String?
    private var task: Task<Void, Never>?
    private var operation = UUID()
    private var added: [UUID: UUID] = [:]

    init(sources: [JournalSuggestionSource] = []) { self.sources = sources }

    var selectedSources: [JournalSuggestionSource] { sources.filter { selectedIDs.contains($0.id) } }
    var context: [JournalSuggestionSource] { (try? JournalSuggestions.context(selectedSources)) ?? [] }

    func append(_ incoming: [JournalSuggestionSource], select: Bool = false) {
        var count = 0
        for source in incoming where !sources.contains(where: { $0.kind == source.kind && $0.title == source.title && $0.text == source.text }) {
            sources.append(source)
            if select && selectedIDs.count < JournalSuggestions.maximumSources { selectedIDs.insert(source.id) }
            count += 1
        }
        notice = count == 0 ? "These sources are already available." : "Added \(count) \(count == 1 ? "source" : "sources"). Choose what to use below."
        issue = nil
    }

    func generate(connectionLabel: String? = nil, using request: @escaping ([JournalSuggestionSource]) async throws -> [JournalSuggestionDraft]) {
        guard !generating, !importing, drafts.isEmpty else { return }
        let prepared: [JournalSuggestionSource]
        do { prepared = try JournalSuggestions.context(selectedSources) }
        catch { issue = error.localizedDescription; return }
        let expected = UUID(); operation = expected
        generatedWith = connectionLabel
        issue = nil; notice = nil; generating = true
        task = Task {
            do {
                let result = try await request(prepared)
                try Task.checkCancellation()
                guard operation == expected else { return }
                drafts = result
                if result.isEmpty { notice = "No supported topics were found. Try another conversation or add more context." }
            } catch {
                if operation == expected && !Task.isCancelled { issue = error.localizedDescription }
            }
            if operation == expected { generating = false; task = nil }
        }
    }

    func importFile(_ url: URL) {
        guard !generating, !importing else { return }
        let expected = UUID(); operation = expected
        importing = true; issue = nil
        task = Task {
            do {
                let imported = try await Task.detached(priority: .userInitiated) { try JournalSuggestions.read(url) }.value
                try Task.checkCancellation()
                guard operation == expected else { return }
                append(imported)
            } catch {
                if operation == expected && !Task.isCancelled { issue = error.localizedDescription }
            }
            if operation == expected { importing = false; task = nil }
        }
    }

    func cancel() {
        operation = UUID(); task?.cancel(); task = nil
        generating = false; importing = false
    }

    @discardableResult func add(_ draft: JournalSuggestionDraft, to journal: Journal) -> UUID? {
        if let id = added[draft.id] { return id }
        guard let id = journal.addSuggestion(draft, sources: sources) else {
            issue = "This draft could not be added. Check its title and field lengths, then try again."
            return nil
        }
        added[draft.id] = id
        drafts.removeAll { $0.id == draft.id }
        lastAddedID = id
        notice = "Added “\(draft.title)” to your journal."
        TrailFeedback.completedAction()
        return id
    }
}

private enum SuggestionPanel: Identifiable {
    case sources, connection, draft(JournalSuggestionDraft)
    var id: String {
        switch self {
        case .sources: "sources"
        case .connection: "connection"
        case .draft(let draft): draft.id.uuidString
        }
    }
}

struct JournalSuggestionScreen: View {
    @ObservedObject var journal: Journal
    @ObservedObject var connection: ChatGPTConnection
    @Binding var automaticGrouping: Bool
    let theme: TrailTheme
    let openEntry: (UUID) -> Void
    @StateObject private var session: JournalSuggestionSession
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var pastedText = ""
    @State private var sourceTitle = ""
    @State private var focus = ""
    @State private var importing = false
    @State private var panel: SuggestionPanel?
    @FocusState private var pastedTextFocused: Bool

    init(journal: Journal, connection: ChatGPTConnection, automaticGrouping: Binding<Bool>, theme: TrailTheme,
         session: JournalSuggestionSession? = nil, openEntry: @escaping (UUID) -> Void) {
        self.journal = journal; self.connection = connection; _automaticGrouping = automaticGrouping
        self.theme = theme; self.openEntry = openEntry
        _session = StateObject(wrappedValue: session ?? JournalSuggestionSession(sources:
            journal.entries.reversed().filter { !journal.isCloudOnly($0.id) && !$0.threadTextSnapshot.joined().trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                .map { JournalSuggestionSource(id: "journal-\($0.id)", title: $0.threadTitle,
                    text: $0.threadTextSnapshot.joined(separator: "\n\n"), kind: .journal) }))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: TrailLayout.homeSectionSpacing) {
                    heading
                    material
                    findTopics
                    feedback
                    if !session.drafts.isEmpty { draftList }
                    starters
                }
                .padding(TrailLayout.homePadding)
                .frame(maxWidth: TrailLayout.contentMaxWidth, alignment: .leading).frame(maxWidth: .infinity)
            }
            .background { TrailSurface(theme: theme).ignoresSafeArea() }
            .navigationTitle("Suggestions")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .sheet(item: $panel) { destination in
                switch destination {
                case .sources: SuggestionSourcePicker(session: session, theme: theme)
                case .connection: ChatGPTSettings(connection: connection, automatic: $automaticGrouping)
                case .draft(let draft):
                    SuggestionDraftReview(draft: draft, sources: session.sources, groups: journal.groups, theme: theme) { edited in
                        session.add(edited, to: journal) != nil
                    }
                }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.plainText, .json, UTType(filenameExtension: "md") ?? .text]) { result in
                switch result {
                case .success(let url): session.importFile(url)
                case .failure(let error):
                    if (error as NSError).code != NSUserCancelledError { session.issue = error.localizedDescription }
                }
            }
            .onDisappear { session.cancel() }
            .onChange(of: scenePhase) { _, phase in if phase != .active { session.cancel() } }
        }
        .tint(theme.accent).trailDialog(width: TrailLayout.suggestionsWidth, height: TrailLayout.suggestionsHeight)
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: TrailLayout.homeRowSpacing) {
            FolioLabel(title: "FOLLOW YOUR CURIOSITY", color: theme.accent)
            Text("More of your thoughts,\non the page.").font(TrailTypography.hero)
                .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
            Text("Find topics in your conversations, notes and things you are learning. Start with a filled-out draft, then make it your own.")
                .foregroundStyle(TrailTheme.mutedInk)
        }
    }

    private var material: some View {
        VStack(alignment: .leading, spacing: TrailLayout.fieldSpacing) {
            Label("Bring something in", systemImage: "text.bubble").font(TrailTypography.headline)
            Text("Paste a ChatGPT conversation, meeting notes, a reading excerpt, or a thought of your own.")
                .font(TrailTypography.subheadline).foregroundStyle(TrailTheme.mutedInk)
            TextField("Source title (optional)", text: $sourceTitle).textFieldStyle(.roundedBorder)
                .accessibilityLabel("Title for pasted source")
            TextEditor(text: $pastedText)
                .font(TrailTypography.body).scrollContentBackground(.hidden)
                .focused($pastedTextFocused)
                .frame(minHeight: TrailLayout.suggestionTextHeight)
                .padding(TrailLayout.collectionRowInset)
                .background { TrailInputSurface(theme: theme, focused: pastedTextFocused) }
                .accessibilityLabel("Conversation or other text to use for suggestions")
            ViewThatFits(in: .horizontal) {
                HStack(spacing: TrailLayout.controlGap) { sourceButtons }.fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading, spacing: TrailLayout.controlGap) { sourceButtons }
            }
            Text("ChatGPT sign-in does not import your history. Choose conversations.json from an extracted export, or a TXT or Markdown file. Imports stay in this screen until you choose sources and find topics.")
                .font(TrailTypography.footnote).foregroundStyle(TrailTheme.mutedInk)
            if session.importing { HStack { ProgressView(); Text("Reading sources on this device…").font(TrailTypography.footnote) } }
        }
        .padding(TrailLayout.panelPadding).background { TrailPanel(theme: theme) }
        .disabled(session.generating || session.importing)
    }

    @ViewBuilder private var sourceButtons: some View {
        Button("Use Pasted Text", systemImage: "plus") {
            let title = JournalThread.oneLine(sourceTitle)
            session.append([JournalSuggestionSource(title: String((title.isEmpty ? "Pasted text" : title).prefix(200)),
                text: pastedText, kind: .text)], select: true)
            pastedText = ""; sourceTitle = ""
        }
        .buttonStyle(TrailButtonStyle(theme: theme))
        .disabled(pastedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || session.selectedIDs.count >= JournalSuggestions.maximumSources)
        Button("Import File", systemImage: "square.and.arrow.down") { importing = true }
            .buttonStyle(TrailButtonStyle(theme: theme))
    }

    private var findTopics: some View {
        VStack(alignment: .leading, spacing: TrailLayout.fieldSpacing) {
            Label("Choose what inspires the drafts", systemImage: "sparkles").font(TrailTypography.headline)
            Button { panel = .sources } label: {
                HStack {
                    Label("Choose Sources", systemImage: "checklist")
                    Spacer()
                    Text("\(session.selectedIDs.count) selected").font(TrailTypography.caption).monospacedDigit()
                }.frame(maxWidth: .infinity)
            }.buttonStyle(TrailButtonStyle(theme: theme)).disabled(session.generating || session.importing)
            if !session.context.isEmpty {
                Text("\(session.context.count) sources · \(session.context.reduce(0) { $0 + $1.text.count }) characters. Review the exact excerpts in Choose Sources. Long sources use their most recent text.")
                    .font(TrailTypography.footnote).foregroundStyle(TrailTheme.mutedInk)
            }
            TextField("A topic to focus on (optional)", text: $focus).textFieldStyle(.roundedBorder)
                .disabled(session.generating).accessibilityLabel("Optional focus for suggestions")
            Button { panel = .connection } label: {
                HStack(spacing: TrailLayout.controlGap) {
                    VStack(alignment: .leading, spacing: TrailLayout.toolbarSpacing) {
                        Label("AI Connection", systemImage: "sparkles")
                        Text(connection.connectionSummary).font(TrailTypography.caption)
                            .foregroundStyle(TrailTheme.mutedInk).multilineTextAlignment(.leading)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.right").font(TrailTypography.caption).foregroundStyle(theme.accent)
                }.padding(.vertical, TrailLayout.multilineControlPadding)
            }.buttonStyle(TrailButtonStyle(theme: theme)).disabled(session.generating || connection.busy)
            if connection.ready {
                HStack(spacing: TrailLayout.controlGap) {
                    if session.generating { ProgressView().controlSize(.small) }
                    Button(session.generating ? "Finding topics…" : "Find Topics", systemImage: "sparkles") {
                        let requestedFocus = String(focus.prefix(600))
                        let groups = journal.groups
                        session.generate(connectionLabel: connection.connectionSummary) { sources in
                            try await connection.suggestJournalTopics(sources: sources, focus: requestedFocus, groups: groups)
                        }
                    }
                    .buttonStyle(TrailButtonStyle(theme: theme, prominent: true))
                    .disabled(session.selectedIDs.isEmpty || session.generating || session.importing || connection.busy || !session.drafts.isEmpty || !journal.isReady)
                    if session.generating {
                        Button("Cancel") { session.cancel() }.buttonStyle(TrailButtonStyle(theme: theme))
                    }
                }
            } else {
                Text("Choose an AI provider and account connection to find topics. The starter prompts below work without an account.")
                    .font(TrailTypography.footnote).foregroundStyle(TrailTheme.mutedInk)
            }
            Text(session.drafts.isEmpty ? "Find Topics sends only your selected excerpts, focus and group names to \(connection.dataRecipient). Images and handwriting stay on your device. Nothing is added to your journal until you review a draft." : "Review or dismiss these drafts before finding more topics.")
                .font(TrailTypography.footnote).foregroundStyle(TrailTheme.mutedInk)
            if !pastedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text("Choose Use Pasted Text to include the text above.").font(TrailTypography.footnote).foregroundStyle(theme.accent)
            }
        }
        .padding(TrailLayout.panelPadding).background { TrailPanel(theme: theme) }
    }

    @ViewBuilder private var feedback: some View {
        if let issue = session.issue {
            Label(issue, systemImage: "exclamationmark.circle").font(TrailTypography.footnote).foregroundStyle(TrailPalette.error)
        }
        if let notice = session.notice {
            VStack(alignment: .leading, spacing: TrailLayout.controlGap) {
                Text(notice).font(TrailTypography.footnote)
                if let id = session.lastAddedID, journal.entries.contains(where: { $0.id == id }) {
                    if journal.hasPendingSave {
                        Text(journal.issue ?? "Changes are waiting to save.").font(TrailTypography.footnote).foregroundStyle(TrailPalette.error)
                        Button("Retry Save") { journal.save() }.buttonStyle(TrailButtonStyle(theme: theme))
                    }
                    Button("Open Added Note", systemImage: "arrow.up.right") { openEntry(id); dismiss() }
                        .buttonStyle(TrailButtonStyle(theme: theme))
                }
            }
        }
    }

    private var draftList: some View {
        VStack(alignment: .leading, spacing: TrailLayout.fieldSpacing) {
            FolioLabel(title: "TOPICS TO KEEP", color: theme.accent)
            Text("AI drafts · review the details").font(TrailTypography.subheadline).foregroundStyle(TrailTheme.mutedInk)
            if let source = session.generatedWith {
                Text("Drafted with \(source)").font(TrailTypography.caption).foregroundStyle(TrailTheme.mutedInk)
            }
            ForEach(session.drafts) { draft in
                VStack(alignment: .leading, spacing: TrailLayout.controlGap) {
                    Text(draft.title).font(TrailTypography.headline)
                    Text(draft.question).font(TrailTypography.body)
                    Text(draft.reason).font(TrailTypography.footnote).foregroundStyle(TrailTheme.mutedInk)
                    HStack {
                        Button("Review Draft", systemImage: "doc.text") { panel = .draft(draft) }
                            .buttonStyle(TrailButtonStyle(theme: theme))
                        Spacer(minLength: 0)
                        Button("Dismiss") { session.drafts.removeAll { $0.id == draft.id } }
                            .buttonStyle(TrailButtonStyle(theme: theme, row: true))
                    }
                }.padding(TrailLayout.panelPadding).background { TrailPanel(theme: theme) }
            }
        }
    }

    private var starters: some View {
        VStack(alignment: .leading, spacing: TrailLayout.fieldSpacing) {
            FolioLabel(title: "A PLACE TO START", color: theme.accent)
            Text("No history needed. Give a new thought some room.").foregroundStyle(TrailTheme.mutedInk)
            ForEach(JournalSuggestions.starters) { draft in
                Button { panel = .draft(draft) } label: {
                    HStack(spacing: TrailLayout.homeRowSpacing) {
                        VStack(alignment: .leading, spacing: TrailLayout.toolbarSpacing) {
                            Text(draft.title).font(TrailTypography.headline)
                            Text(draft.reason).font(TrailTypography.caption).foregroundStyle(TrailTheme.mutedInk)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: "arrow.up.right").foregroundStyle(theme.accent)
                    }.multilineTextAlignment(.leading).padding(TrailLayout.panelPadding).contentShape(Rectangle())
                }.buttonStyle(TrailButtonStyle(theme: theme, row: true)).background { TrailPanel(theme: theme) }
                .disabled(!journal.isReady)
            }
        }
    }
}

private struct SuggestionSourcePicker: View {
    @ObservedObject var session: JournalSuggestionSession
    let theme: TrailTheme
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    private var filtered: [JournalSuggestionSource] {
        session.sources.filter { search.isEmpty || $0.title.localizedCaseInsensitiveContains(search) || $0.text.localizedCaseInsensitiveContains(search) }
    }
    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Choose up to \(JournalSuggestions.maximumSources) sources. Nothing is sent until you choose Find Topics.")
                    Text("\(session.selectedIDs.count) selected · \(session.sources.count) available").font(TrailTypography.footnote)
                    Button("Clear Selection") { session.selectedIDs = [] }.disabled(session.selectedIDs.isEmpty)
                }
                Section("Conversations, text & journal notes") {
                    ForEach(filtered) { source in
                        VStack(alignment: .leading, spacing: TrailLayout.controlGap) {
                            Toggle(isOn: Binding(get: { session.selectedIDs.contains(source.id) }, set: { selected in
                                if selected { if session.selectedIDs.count < JournalSuggestions.maximumSources { session.selectedIDs.insert(source.id) } }
                                else { session.selectedIDs.remove(source.id) }
                            })) {
                                VStack(alignment: .leading, spacing: TrailLayout.toolbarSpacing) {
                                    Text(source.title).font(TrailTypography.action)
                                    Text(source.kind.rawValue).font(TrailTypography.caption).foregroundStyle(TrailTheme.mutedInk)
                                }
                            }
                            .disabled(!session.selectedIDs.contains(source.id) && session.selectedIDs.count >= JournalSuggestions.maximumSources)
                            DisclosureGroup(session.selectedIDs.contains(source.id) ? "Excerpt to send" : "Preview") {
                                let excerpt = session.context.first { $0.id == source.id }?.text ?? source.excerpt(limit: JournalSuggestions.maximumSourceCharacters)
                                Text(excerpt).font(TrailTypography.caption).textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }.font(TrailTypography.footnote)
                        }.padding(.vertical, TrailLayout.toolbarSpacing)
                    }
                    if filtered.isEmpty { Text(session.sources.isEmpty ? "Paste or import text to add a source. Your locally available typed journal notes also appear here." : "No matching sources.").foregroundStyle(TrailTheme.mutedInk) }
                }
            }
            .navigationTitle("Choose Sources").searchable(text: $search, prompt: "Search sources")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }.tint(theme.accent).trailDialog()
    }
}

struct SuggestionDraftReview: View {
    @State var draft: JournalSuggestionDraft
    let sources: [JournalSuggestionSource]
    let groups: [JournalGroup]
    let theme: TrailTheme
    let add: (JournalSuggestionDraft) -> Bool
    @State private var failed = false
    @FocusState private var bodyFocused: Bool
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            Form {
                Section(draft.isStarter ? "Make this prompt your own" : "Review your AI draft") {
                    Text(draft.isStarter ? "Fill in what you know, or keep the questions for later." : "Check the draft against its sources. Edit anything that does not reflect what you meant.")
                        .font(TrailTypography.footnote).foregroundStyle(TrailTheme.mutedInk)
                    TextField("Title", text: $draft.title)
                    TextField("Question", text: $draft.question, axis: .vertical)
                    Picker("Group", selection: $draft.groupID) {
                        Text("Ungrouped").tag(Optional<UUID>.none)
                        ForEach(groups) { Text($0.name).tag(Optional($0.id)) }
                    }
                    TextEditor(text: $draft.body).font(TrailTypography.body).scrollContentBackground(.hidden)
                        .focused($bodyFocused)
                        .padding(TrailLayout.collectionRowInset)
                        .frame(height: TrailLayout.suggestionDraftHeight)
                        .background { TrailInputSurface(theme: theme, focused: bodyFocused) }
                        .accessibilityLabel("Draft note text")
                    Text("\(draft.body.count) / 4,000 characters").font(TrailTypography.caption).monospacedDigit().foregroundStyle(TrailTheme.mutedInk)
                }
                if !draft.evidence.isEmpty {
                    Section("Supporting excerpts · kept with the note") {
                        ForEach(Array(draft.evidence.enumerated()), id: \.offset) { _, evidence in
                            VStack(alignment: .leading, spacing: TrailLayout.controlGap) {
                                Text(sources.first { $0.id == evidence.sourceID }?.title ?? "Source").font(TrailTypography.action)
                                Text("“\(evidence.quote)”").font(TrailTypography.subheadline).textSelection(.enabled)
                            }
                        }
                    }
                }
                if failed { Text("The draft could not be added. Try again after reopening your journal.").foregroundStyle(TrailPalette.error) }
            }
            .trailGroupedForm(theme: theme)
            .navigationTitle(draft.isStarter ? "Start a Page" : "Review Draft")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add to Journal") { if add(draft) { dismiss() } else { failed = true } }
                        .disabled(draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || draft.title.count > 120 || draft.question.count > 400 || draft.body.count > 4000)
                }
            }
        }.tint(theme.accent).trailDialog(width: TrailLayout.suggestionsWidth)
    }
}
