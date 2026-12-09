import SwiftUI

struct ThreadBoard: View {
    @ObservedObject var journal: Journal
    @ObservedObject var chatGPT: ChatGPTConnection
    @Binding var automaticGrouping: Bool
    let theme: TrailTheme
    let openEntry: (UUID) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var focusedID: UUID?
    @State private var creatingThread = false
    @State private var editingThread: JournalThread?
    @State private var showingChatGPT = false
    @State private var requestID: UUID?
    @State private var findingConnections = false
    @State private var message: String?

    init(journal: Journal, chatGPT: ChatGPTConnection, automaticGrouping: Binding<Bool>,
         theme: TrailTheme, initialEntryID: UUID?, openEntry: @escaping (UUID) -> Void) {
        self.journal = journal
        self.chatGPT = chatGPT
        _automaticGrouping = automaticGrouping
        self.theme = theme
        self.openEntry = openEntry
        _focusedID = State(initialValue: initialEntryID ?? journal.entries.first?.id)
    }

    private var focusedEntry: Entry? { journal.entries.first { $0.id == focusedID } }
    private var visibleThreads: [JournalThread] {
        guard let focusedID else { return [] }
        return journal.threads.filter { $0.otherEntryID(from: focusedID) != nil }
    }
    private var candidates: [Entry] {
        guard let focusedID else { return [] }
        return journal.entries.filter { entry in
            entry.id != focusedID && !journal.isCloudOnly(entry.id) &&
            !journal.threads.contains(where: { $0.connects(focusedID, entry.id) }) &&
            !JournalThread.oneLine(entry.title + " " + entry.question + " " + entry.bodyText).isEmpty
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                controls
                Divider()
                GeometryReader { proxy in
                    if let entry = focusedEntry, !visibleThreads.isEmpty {
                        if proxy.size.width >= 800 && !dynamicTypeSize.isAccessibilitySize {
                            wideBoard(entry: entry, size: proxy.size)
                        } else {
                            compactBoard(entry: entry)
                        }
                    } else {
                        emptyBoard
                    }
                }
                if let message = journal.issue ?? message {
                    HStack {
                        Text(message).font(TrailTypography.footnote)
                        Spacer(minLength: 4)
                        if journal.issue != nil {
                            Button("Retry Save") { journal.save() }.buttonStyle(.bordered)
                        } else {
                            Button { self.message = nil } label: {
                                Image(systemName: "xmark").frame(width: TrailLayout.touchTarget, height: TrailLayout.touchTarget)
                            }.buttonStyle(.plain).accessibilityLabel("Dismiss message")
                        }
                    }.padding(12).background(.regularMaterial)
                }
            }
            .background { TrailSurface(theme: theme).ignoresSafeArea() }
            .foregroundStyle(TrailTheme.ink)
            .navigationTitle("Red Threads")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.keyboardShortcut(.cancelAction) } }
            .sheet(isPresented: $creatingThread) {
                ThreadComposer(journal: journal, theme: theme, initialSourceID: focusedID) { sourceID in
                    focusedID = sourceID
                }
            }
            .sheet(item: $editingThread) { thread in ThreadEditor(journal: journal, thread: thread) }
            .sheet(isPresented: $showingChatGPT) {
                ChatGPTSettings(connection: chatGPT, automatic: $automaticGrouping)
            }
            .task(id: requestID) {
                guard requestID != nil else { return }
                await findConnections()
            }
            .onChange(of: focusedID) { _, _ in message = nil }
        }
        .font(TrailTypography.body).tint(theme.accent).trailPrivacyShield(theme: theme)
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Connections for", selection: $focusedID) {
                ForEach(journal.entries) { entry in Text(entry.threadTitle).tag(Optional(entry.id)) }
            }
            .pickerStyle(.menu).disabled(findingConnections || journal.entries.isEmpty)
            HStack(spacing: 12) {
                Button("New Thread", systemImage: "plus") { creatingThread = true }
                    .buttonStyle(.borderedProminent).disabled(journal.entries.count < 2)
                #if os(macOS)
                Button(findingConnections ? "Finding…" : "Find AI Connections", systemImage: "sparkles") {
                    if chatGPT.ready { requestID = UUID() } else { showingChatGPT = true }
                }
                .buttonStyle(.bordered)
                .help(focusedID.map(journal.isCloudOnly) == true ? "Open this note to download it before finding connections."
                      : (candidates.isEmpty ? "Add an unlinked note with some text to find more connections." : "Suggest connections for your review."))
                .disabled(chatGPT.busy || findingConnections || focusedEntry == nil ||
                          focusedID.map(journal.isCloudOnly) == true || candidates.isEmpty)
                if findingConnections { ProgressView().controlSize(.small) }
                if findingConnections { Button("Cancel") { requestID = nil } }
                #endif
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 18) {
                    legend("Manual / approved", color: TrailPalette.confirmedThread, suggested: false)
                    legend("AI suggestion", color: TrailPalette.suggestedThread, suggested: true)
                }
                VStack(alignment: .leading, spacing: 6) {
                    legend("Manual / approved", color: TrailPalette.confirmedThread, suggested: false)
                    legend("AI suggestion", color: TrailPalette.suggestedThread, suggested: true)
                }
            }
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading).background(.regularMaterial)
    }

    private func legend(_ title: String, color: Color, suggested: Bool) -> some View {
        HStack(spacing: 6) {
            ThreadLine().stroke(color, style: StrokeStyle(lineWidth: 3, dash: suggested ? [6, 4] : []))
                .frame(width: 26, height: 4).accessibilityHidden(true)
            Label(title, systemImage: suggested ? "sparkles" : "checkmark.circle.fill")
        }.font(TrailTypography.caption)
    }

    private var emptyBoard: some View {
        VStack(spacing: 16) {
            Image(systemName: "point.3.connected.trianglepath.dotted")
                .font(.system(size: 36)).foregroundStyle(TrailPalette.confirmedThread)
            Text(journal.entries.count < 2 ? "Start with two notes" : "Follow a connection")
                .font(TrailTypography.fieldTitle)
            Text(journal.entries.count < 2
                 ? "Create another field note, then connect the ideas you find."
                 : "Create a thread and describe what links the notes. AI suggestions appear in yellow until you approve them.")
                .font(TrailTypography.body).foregroundStyle(TrailTheme.mutedInk)
                .multilineTextAlignment(.center).frame(maxWidth: 390)
            if journal.entries.count >= 2 {
                Button("Create a Thread", systemImage: "plus") { creatingThread = true }.buttonStyle(.borderedProminent)
            }
        }.padding(28).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func wideBoard(entry: Entry, size: CGSize) -> some View {
        let padding = TrailLayout.threadBoardPadding
        let cardWidth = TrailLayout.threadCardWidth
        let width = max(size.width, cardWidth * 2 + TrailLayout.threadSpan + padding * 2)
        let height = max(size.height, CGFloat(visibleThreads.count) * TrailLayout.threadRowHeight + padding * 2)
        let start = CGPoint(x: padding + cardWidth, y: min(height, size.height) / 2)
        let endX = width - padding - cardWidth
        let elbowX = start.x + 100
        return ScrollView([.horizontal, .vertical]) {
            ZStack(alignment: .topLeading) {
                ForEach(Array(visibleThreads.enumerated()), id: \.element.id) { index, thread in
                    let y = padding + TrailLayout.threadRowHeight * (CGFloat(index) + 0.5)
                    if let targetID = thread.otherEntryID(from: entry.id),
                       let target = journal.entries.first(where: { $0.id == targetID }) {
                        Path { path in
                            path.move(to: start)
                            path.addCurve(to: CGPoint(x: elbowX, y: y),
                                          control1: CGPoint(x: start.x + 60, y: start.y),
                                          control2: CGPoint(x: start.x + 40, y: y))
                            path.addLine(to: CGPoint(x: endX, y: y))
                        }
                        .stroke(thread.status.color, style: StrokeStyle(lineWidth: 3, lineCap: .round,
                                                                       dash: thread.status.isSuggested ? [7, 5] : []))
                        .accessibilityHidden(true)
                        threadLabel(thread, width: endX - elbowX - 28)
                            .position(x: (elbowX + endX) / 2, y: y)
                        targetCard(target, thread: thread)
                            .frame(width: cardWidth, height: TrailLayout.threadCardHeight)
                            .position(x: endX + cardWidth / 2, y: y)
                        Circle().fill(thread.status.color).frame(width: 10, height: 10).position(x: endX, y: y)
                            .accessibilityHidden(true)
                    }
                }
                ThreadNoteCard(entry: entry, theme: theme, caption: "FOCUS NOTE") { open(entry.id) }
                    .frame(width: cardWidth, height: TrailLayout.threadCardHeight)
                    .position(x: padding + cardWidth / 2, y: start.y)
                Circle().fill(theme.accent).frame(width: 12, height: 12).position(start).accessibilityHidden(true)
            }
            .frame(width: width, height: height)
        }
    }

    private func compactBoard(entry: Entry) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                ThreadNoteCard(entry: entry, theme: theme, caption: "FOCUS NOTE") { open(entry.id) }
                ForEach(visibleThreads) { thread in
                    if let targetID = thread.otherEntryID(from: entry.id),
                       let target = journal.entries.first(where: { $0.id == targetID }) {
                        VStack(spacing: 0) {
                            Rectangle().fill(thread.status.color).frame(width: 3, height: 20)
                                .accessibilityHidden(true)
                            GeometryReader { proxy in
                                ThreadLine()
                                    .stroke(thread.status.color, style: StrokeStyle(lineWidth: 3,
                                                                                   dash: thread.status.isSuggested ? [7, 5] : []))
                                    .frame(height: 2).position(x: proxy.size.width / 2, y: 22)
                                threadLabel(thread, width: proxy.size.width - 12)
                                    .position(x: proxy.size.width / 2, y: 22)
                            }.frame(height: 44)
                            Rectangle().fill(thread.status.color).frame(width: 3, height: 20)
                                .accessibilityHidden(true)
                            targetCard(target, thread: thread)
                        }
                    }
                }
            }.padding(20)
        }
    }

    private func threadLabel(_ thread: JournalThread, width: CGFloat) -> some View {
        Button { editingThread = thread } label: {
            Text(thread.explanation)
                .font(TrailTypography.caption).lineLimit(1).minimumScaleFactor(0.75)
                .padding(.horizontal, 10).frame(width: width).frame(minHeight: TrailLayout.touchTarget)
                .background(theme.paper, in: Capsule())
                .overlay { Capsule().strokeBorder(thread.status.color, lineWidth: 1.5) }
        }
        .buttonStyle(.plain)
        .help(thread.explanation)
        .accessibilityLabel("\(thread.status.label). \(thread.explanation). Edit explanation")
    }

    private func targetCard(_ entry: Entry, thread: JournalThread) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { open(entry.id) } label: {
                VStack(alignment: .leading, spacing: 6) {
                    Text(entry.threadTitle).font(TrailTypography.headline).lineLimit(2)
                    if !entry.question.isEmpty {
                        Text(entry.question).font(TrailTypography.caption).foregroundStyle(TrailTheme.mutedInk).lineLimit(2)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).help("Open \(entry.threadTitle)")
            Label(thread.status.label, systemImage: thread.status.icon).font(TrailTypography.caption).lineLimit(2)
            HStack {
                if thread.status.isSuggested {
                    Button { journal.approveThread(thread.id) } label: {
                        Label("Approve", systemImage: "checkmark").frame(minHeight: TrailLayout.touchTarget)
                    }
                        .buttonStyle(.borderedProminent).tint(TrailPalette.confirmedThread)
                        .accessibilityLabel("Approve connection to \(entry.threadTitle)")
                }
                Spacer(minLength: 0)
                Menu {
                    Button("Edit Explanation", systemImage: "pencil") { editingThread = thread }
                    Button("Focus This Note", systemImage: "scope") { focusedID = entry.id }
                    Button(thread.status.isSuggested ? "Dismiss Suggestion" : "Remove Thread", systemImage: "trash", role: .destructive) {
                        journal.removeThread(thread.id)
                    }
                } label: {
                    Image(systemName: "ellipsis").frame(width: TrailLayout.touchTarget, height: TrailLayout.touchTarget)
                }.accessibilityLabel("Connection actions for \(entry.threadTitle)")
            }
        }
        .padding(14).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(theme.paper, in: RoundedRectangle(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(thread.status.color.opacity(0.75), lineWidth: 1.5) }
        .shadow(color: TrailTheme.ink.opacity(0.12), radius: 5, y: 3)
    }

    private func open(_ id: UUID) { openEntry(id); dismiss() }

    @MainActor private func findConnections() async {
        guard let entry = focusedEntry, !journal.isCloudOnly(entry.id) else { return }
        let available = candidates
        let notes = Array(available.prefix(40))
        guard !notes.isEmpty else { return }
        findingConnections = true
        message = nil
        defer { findingConnections = false }
        do {
            let suggestions = try await chatGPT.suggestThreads(entry: entry, candidates: notes)
            try Task.checkCancellation()
            guard let current = journal.entries.first(where: { $0.id == entry.id }),
                  current.threadTextSnapshot == entry.threadTextSnapshot,
                  notes.allSatisfy({ note in journal.entries.contains { $0.id == note.id && $0.threadTextSnapshot == note.threadTextSnapshot } }) else {
                message = "The notes changed while AI was reading them. Find connections again."
                return
            }
            let count = journal.addAIThreads(sourceID: entry.id, suggestions: suggestions)
            message = count == 0 ? "No new supported connections were found. You can still add a manual thread."
                : "\(count) yellow \(count == 1 ? "suggestion" : "suggestions") added. Approve a connection to turn its thread red."
            if available.count > notes.count { message = (message ?? "") + " Checked the first 40 available notes." }
        } catch is CancellationError {} catch { message = error.localizedDescription }
    }
}

private struct ThreadLine: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in path.move(to: CGPoint(x: rect.minX, y: rect.midY)); path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY)) }
    }
}

private struct ThreadNoteCard: View {
    let entry: Entry
    let theme: TrailTheme
    let caption: String
    let open: () -> Void
    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 12) {
                FolioLabel(title: caption, color: theme.accent)
                Text(entry.threadTitle).font(TrailTypography.headline).lineLimit(3)
                Text(entry.question.isEmpty ? "Open field note" : entry.question)
                    .font(TrailTypography.caption).foregroundStyle(TrailTheme.mutedInk).lineLimit(3)
            }.padding(18).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .background(theme.paper, in: RoundedRectangle(cornerRadius: 10))
                .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(theme.accent.opacity(0.5), lineWidth: 1.5) }
                .shadow(color: TrailTheme.ink.opacity(0.15), radius: 6, y: 3)
        }.buttonStyle(.plain).help("Open \(entry.threadTitle)")
    }
}

private struct ThreadComposer: View {
    @ObservedObject var journal: Journal
    let theme: TrailTheme
    let created: (UUID) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var sourceID: UUID?
    @State private var targetID: UUID?
    @State private var explanation = ""
    @State private var issue: String?

    init(journal: Journal, theme: TrailTheme, initialSourceID: UUID?, created: @escaping (UUID) -> Void) {
        self.journal = journal
        self.theme = theme
        self.created = created
        let source = initialSourceID ?? journal.entries.first?.id
        _sourceID = State(initialValue: source)
        _targetID = State(initialValue: journal.entries.first(where: { $0.id != source })?.id)
    }

    private var normalized: String { JournalThread.oneLine(explanation) }
    private var existing: JournalThread? {
        guard let sourceID, let targetID else { return nil }
        return journal.threads.first { $0.connects(sourceID, targetID) }
    }
    var body: some View {
        NavigationStack {
            Form {
                Section("Connect two notes") {
                    Picker("From", selection: $sourceID) {
                        ForEach(journal.entries) { Text($0.threadTitle).tag(Optional($0.id)) }
                    }
                    Picker("To", selection: $targetID) {
                        ForEach(journal.entries.filter { $0.id != sourceID }) { Text($0.threadTitle).tag(Optional($0.id)) }
                    }
                }
                Section("What links these notes?") {
                    TextField("One short sentence about the connection", text: $explanation, axis: .vertical).lineLimit(2...4)
                    Text("\(normalized.count) / \(JournalThread.maximumExplanationLength) characters · One line on the thread")
                        .font(TrailTypography.caption)
                        .foregroundStyle(normalized.count > JournalThread.maximumExplanationLength ? TrailPalette.error : TrailTheme.mutedInk)
                    if let existing {
                        Text(existing.status.isSuggested
                             ? "This will confirm the yellow suggestion as a red manual thread."
                             : "These notes are already connected. You can edit their explanation here.")
                            .font(TrailTypography.footnote)
                    } else {
                        Label("Manual connections appear in red.", systemImage: "checkmark.circle.fill")
                            .font(TrailTypography.footnote)
                    }
                    if let issue { Text(issue).foregroundStyle(TrailPalette.error) }
                }
            }
            .formStyle(.grouped).navigationTitle(existing == nil ? "New Thread" : "Confirm Connection")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save Thread") {
                        guard let sourceID, let targetID,
                              journal.addManualThread(sourceID: sourceID, targetID: targetID, explanation: normalized) != nil else {
                            issue = "Choose two different notes and add a short explanation."
                            return
                        }
                        created(sourceID)
                        dismiss()
                    }.disabled(sourceID == nil || targetID == nil || sourceID == targetID || normalized.isEmpty ||
                               normalized.count > JournalThread.maximumExplanationLength)
                }
            }
            .onChange(of: sourceID) { _, source in
                if targetID == source { targetID = journal.entries.first { $0.id != source }?.id }
            }
        }
        .tint(theme.accent).trailDialog(width: 480, height: 380)
    }
}

private struct ThreadEditor: View {
    @ObservedObject var journal: Journal
    let thread: JournalThread
    @Environment(\.dismiss) private var dismiss
    @State private var explanation: String
    @State private var issue: String?
    init(journal: Journal, thread: JournalThread) {
        self.journal = journal
        self.thread = thread
        _explanation = State(initialValue: thread.explanation)
    }
    private var normalized: String { JournalThread.oneLine(explanation) }
    private var status: JournalThreadStatus { journal.threads.first { $0.id == thread.id }?.status ?? thread.status }
    var body: some View {
        NavigationStack {
            Form {
                Section("Thread explanation") {
                    Label(status.label, systemImage: status.icon)
                    TextField("What links these notes?", text: $explanation, axis: .vertical).lineLimit(2...4)
                    Text("\(normalized.count) / \(JournalThread.maximumExplanationLength) characters · One line on the thread")
                        .font(TrailTypography.caption)
                        .foregroundStyle(normalized.count > JournalThread.maximumExplanationLength ? TrailPalette.error : TrailTheme.mutedInk)
                    if let issue { Text(issue).font(TrailTypography.footnote).foregroundStyle(TrailPalette.error) }
                }
            }.formStyle(.grouped).navigationTitle("Edit Thread")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") {
                            if journal.editThread(thread.id, explanation: normalized) { dismiss() }
                            else { issue = "This connection is no longer available. Close the editor and review the board." }
                        }
                            .disabled(normalized.isEmpty || normalized.count > JournalThread.maximumExplanationLength)
                    }
                }
        }.trailDialog(width: 480, height: 300)
    }
}
