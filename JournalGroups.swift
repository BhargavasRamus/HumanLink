import SwiftUI

struct JournalGroup: Codable, Identifiable {
    var id = UUID()
    var name: String
    static let maximumNameLength = 80
    static func cleanName(_ name: String) -> String { JournalThread.oneLine(name) }
}

struct JournalArchive: Codable {
    var entries: [Entry]
    var groups: [JournalGroup]
    var threads: [JournalThread]

    init(entries: [Entry], groups: [JournalGroup], threads: [JournalThread] = []) {
        self.entries = entries
        self.groups = groups
        self.threads = JournalThread.validThreads(threads, entries: entries)
    }

    private enum CodingKeys: String, CodingKey { case entries, groups, threads }
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        entries = try values.decode([Entry].self, forKey: .entries)
        groups = try values.decodeIfPresent([JournalGroup].self, forKey: .groups) ?? []
        threads = JournalThread.validThreads(try values.decodeIfPresent([JournalThread].self, forKey: .threads) ?? [],
                                             entries: entries)
    }

    static func load(_ data: Data) throws -> JournalArchive {
        if let entries = try? JSONDecoder().decode([Entry].self, from: data) {
            return JournalArchive(entries: entries, groups: [])
        }
        return try JSONDecoder().decode(JournalArchive.self, from: data)
    }
}

extension Journal {
    @discardableResult func addGroup(_ name: String) -> UUID? {
        let name = JournalGroup.cleanName(name)
        guard !name.isEmpty, name.count <= JournalGroup.maximumNameLength else { return nil }
        if let group = groups.first(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) {
            return group.id
        }
        let group = JournalGroup(name: name)
        groups.append(group)
        save()
        return group.id
    }

    @discardableResult func renameGroup(_ id: UUID, to name: String) -> Bool {
        let name = JournalGroup.cleanName(name)
        guard !name.isEmpty, name.count <= JournalGroup.maximumNameLength,
              let index = groups.firstIndex(where: { $0.id == id }),
              !groups.contains(where: { $0.id != id && $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) else { return false }
        groups[index].name = name
        save()
        return true
    }
}

struct JournalGroupManager: View {
    @ObservedObject var journal: Journal
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var issue: String?
    @State private var editing: JournalGroup?
    private var cleanedName: String { JournalGroup.cleanName(name) }
    var body: some View {
        NavigationStack {
            Form {
                Section("New group") {
                    TextField("Culture, tradition, topic, or project", text: $name)
                        .onSubmit(addGroup)
                    Button("Add Group", systemImage: "folder.badge.plus") {
                        addGroup()
                    }.disabled(cleanedName.isEmpty || cleanedName.count > JournalGroup.maximumNameLength)
                    if let issue { Text(issue).font(TrailTypography.footnote).foregroundStyle(TrailPalette.error) }
                    Text("Use a short, unique name. You can assign notes from Note Details.")
                        .font(TrailTypography.footnote).foregroundStyle(TrailTheme.mutedInk)
                }
                Section("Your groups") {
                    if journal.groups.isEmpty { Text("Create any groups that make sense for your research.") }
                    ForEach(journal.groups) { group in
                        HStack(spacing: 12) {
                            Image(systemName: "folder").foregroundStyle(TrailTheme.mutedInk)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(group.name).font(TrailTypography.subheadline)
                                let count = journal.entries.filter { $0.groupID == group.id }.count
                                Text("\(count) \(count == 1 ? "note" : "notes")").font(TrailTypography.caption).foregroundStyle(TrailTheme.mutedInk)
                            }
                            Spacer()
                            Button { editing = group } label: {
                                Image(systemName: "pencil").frame(width: TrailLayout.touchTarget, height: TrailLayout.touchTarget)
                            }.buttonStyle(.plain).accessibilityLabel("Rename \(group.name)")
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Journal Groups")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.keyboardShortcut(.cancelAction) } }
            .sheet(item: $editing) { group in GroupNameEditor(journal: journal, group: group) }
        }
        .trailDialog()
    }
    private func addGroup() {
        guard !cleanedName.isEmpty, cleanedName.count <= JournalGroup.maximumNameLength else { return }
        guard !journal.groups.contains(where: { $0.name.localizedCaseInsensitiveCompare(cleanedName) == .orderedSame }) else {
            issue = "A group with this name already exists."
            return
        }
        if journal.addGroup(cleanedName) != nil { name = ""; issue = nil }
    }
}

private struct GroupNameEditor: View {
    @ObservedObject var journal: Journal
    let group: JournalGroup
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var issue: String?
    init(journal: Journal, group: JournalGroup) {
        self.journal = journal
        self.group = group
        _name = State(initialValue: group.name)
    }
    var body: some View {
        NavigationStack {
            Form {
                TextField("Group name", text: $name).onSubmit(save)
                if let issue { Text(issue).foregroundStyle(TrailPalette.error).font(TrailTypography.footnote) }
            }
            .formStyle(.grouped).navigationTitle("Rename Group")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).keyboardShortcut(.defaultAction)
                        .disabled(JournalGroup.cleanName(name).isEmpty || JournalGroup.cleanName(name).count > JournalGroup.maximumNameLength)
                }
            }
        }.trailDialog(width: 440, height: 240)
    }
    private func save() {
        guard journal.renameGroup(group.id, to: name) else { issue = "Use a unique group name of up to 80 characters."; return }
        dismiss()
    }
}
