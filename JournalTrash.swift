import SwiftUI

struct JournalTrashedEntry: Codable, Identifiable {
    static let retention: TimeInterval = 30 * 24 * 60 * 60
    var entry: Entry
    var deletedAt: Date
    var id: UUID { entry.id }
    var expiresAt: Date { deletedAt.addingTimeInterval(Self.retention) }
    var summary: Self {
        var copy = self
        copy.entry = entry.storageSummary
        return copy
    }
    func validate() throws {
        guard deletedAt.timeIntervalSinceReferenceDate.isFinite,
              deletedAt <= Date().addingTimeInterval(24 * 60 * 60) else {
            throw JournalStorageError.invalidData("A trashed note has an invalid deletion date.")
        }
        try JournalSecurityLimits.validate(entry)
    }
}

struct JournalTrashView: View {
    @ObservedObject var journal: Journal
    let restored: (UUID) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var pendingDeletion: JournalTrashedEntry?
    @State private var emptyingTrash = false
    @State private var emptyIDs: Set<UUID> = []
    @State private var message: String?

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: TrailLayout.sectionSpacing) {
                Text("Deleted notes stay in Trash for 30 days. Restore brings back every page, image and ink stroke.")
                    .font(TrailTypography.footnote).foregroundStyle(TrailPalette.secondaryText)
                    .padding(.horizontal, TrailLayout.panelPadding)
                if journal.syncing {
                    ProgressView("Syncing Trash…").font(TrailTypography.footnote)
                        .padding(.horizontal, TrailLayout.panelPadding)
                }
                if journal.trash.isEmpty {
                    ContentUnavailableView {
                        Label { Text("Trash Is Empty").font(TrailTypography.fieldTitle) } icon: { Image(systemName: "trash") }
                    } description: {
                        Text("Notes you delete will appear here for 30 days.").font(TrailTypography.body)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List(journal.trash) { item in
                        VStack(alignment: .leading, spacing: TrailLayout.fieldSpacing) {
                            Text(item.entry.threadTitle).font(TrailTypography.headline)
                            Text("Deleted \(item.deletedAt.formatted(date: .abbreviated, time: .omitted)) · Removes \(item.expiresAt.formatted(date: .abbreviated, time: .omitted))")
                                .font(TrailTypography.caption).foregroundStyle(TrailPalette.secondaryText)
                            HStack {
                                Button("Restore", systemImage: "arrow.uturn.backward") {
                                    if let id = journal.restoreTrashedEntry(item.id) {
                                        message = "Restored to All Notes."
                                        restored(id)
                                    }
                                }.frame(minHeight: TrailLayout.touchTarget).disabled(journal.syncing)
                                Spacer()
                                Button("Delete Permanently…", systemImage: "trash", role: .destructive) { pendingDeletion = item }
                                    .foregroundStyle(TrailPalette.error).frame(minHeight: TrailLayout.touchTarget)
                            }.buttonStyle(.borderless)
                        }.padding(.vertical, TrailLayout.toolbarVerticalPadding)
                    }
                    .scrollContentBackground(.hidden)
                }
                if let issue = journal.issue {
                    Text(issue).font(TrailTypography.footnote).foregroundStyle(TrailPalette.error)
                        .padding(.horizontal, TrailLayout.panelPadding)
                } else if let message {
                    Text(message).font(TrailTypography.footnote).foregroundStyle(TrailPalette.secondaryText)
                        .padding(.horizontal, TrailLayout.panelPadding)
                }
                Text(journal.syncEnabled ? "Trash syncs with your encrypted iCloud journal." : "Trash stays encrypted on this device. Enable iCloud sync to sync it across devices.")
                    .font(TrailTypography.caption).foregroundStyle(TrailPalette.secondaryText)
                    .padding(.horizontal, TrailLayout.panelPadding)
            }
            .padding(.vertical, TrailLayout.panelPadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(TrailTheme.fieldJournal.paper)
            .navigationTitle("Trash")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Empty Trash…", role: .destructive) {
                        emptyIDs = Set(journal.trash.map(\.id))
                        emptyingTrash = true
                    }
                        .disabled(journal.trash.isEmpty || !journal.isReady)
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.keyboardShortcut(.cancelAction) }
            }
            .disabled(!journal.isReady || journal.maintaining)
        }
        .font(TrailTypography.body).foregroundStyle(TrailPalette.primaryText)
        .alert("Delete this note permanently?", isPresented: Binding(get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } })) {
            Button("Delete Permanently", role: .destructive) {
                if let pendingDeletion { journal.permanentlyDeleteTrashedEntry(pendingDeletion.id) }
                pendingDeletion = nil
            }
            Button("Cancel", role: .cancel) { pendingDeletion = nil }
        } message: {
            Text("\(pendingDeletion?.entry.threadTitle ?? "This note") will be removed from Trash on your synced devices. This cannot be undone.")
        }
        .alert("Empty Trash permanently?", isPresented: $emptyingTrash) {
            Button("Empty Trash", role: .destructive) { journal.emptyTrash(ids: emptyIDs) }
            Button("Cancel", role: .cancel) {}
        } message: { Text("These \(emptyIDs.count) notes will be permanently removed from Trash on your synced devices. This cannot be undone.") }
        .trailDialog()
    }
}
