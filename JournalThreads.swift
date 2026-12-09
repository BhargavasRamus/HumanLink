import SwiftUI

enum JournalThreadStatus: String, Codable {
    case manual, aiRecommended, aiApproved

    var isSuggested: Bool { self == .aiRecommended }
    var color: Color { isSuggested ? TrailPalette.suggestedThread : TrailPalette.confirmedThread }
    var label: String {
        switch self {
        case .manual: "Manual connection"
        case .aiRecommended: "AI suggestion · Needs approval"
        case .aiApproved: "Approved AI connection"
        }
    }
    var icon: String { isSuggested ? "sparkles" : "checkmark.circle.fill" }
}

struct JournalThread: Codable, Identifiable {
    static let maximumExplanationLength = 140
    var id = UUID()
    let sourceID: UUID
    let targetID: UUID
    var explanation: String
    var status: JournalThreadStatus

    init(sourceID: UUID, targetID: UUID, explanation: String, status: JournalThreadStatus) {
        self.sourceID = sourceID
        self.targetID = targetID
        self.explanation = Self.oneLine(explanation)
        self.status = status
    }

    static func oneLine(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    func connects(_ first: UUID, _ second: UUID) -> Bool {
        (sourceID == first && targetID == second) || (sourceID == second && targetID == first)
    }

    func otherEntryID(from id: UUID) -> UUID? {
        if sourceID == id { return targetID }
        if targetID == id { return sourceID }
        return nil
    }

    // Keep one undirected connection per pair and ignore broken references on load.
    static func validThreads(_ threads: [JournalThread], entries: [Entry]) -> [JournalThread] {
        let ids = Set(entries.map(\.id))
        var result: [JournalThread] = []
        for var thread in threads {
            thread.explanation = oneLine(thread.explanation)
            guard thread.sourceID != thread.targetID, ids.contains(thread.sourceID), ids.contains(thread.targetID),
                  !thread.explanation.isEmpty, thread.explanation.count <= maximumExplanationLength else { continue }
            if let index = result.firstIndex(where: { $0.connects(thread.sourceID, thread.targetID) }) {
                if result[index].status.isSuggested && !thread.status.isSuggested { result[index] = thread }
            } else if !result.contains(where: { $0.id == thread.id }) {
                result.append(thread)
            }
        }
        return result
    }
}

struct AIThreadSuggestion {
    let targetID: UUID
    let explanation: String
}

extension Entry {
    var threadTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Untitled field note" : title }
    var threadTextSnapshot: [String] { [title, question, allBodyText] }
}

extension Journal {
    @discardableResult func addManualThread(sourceID: UUID, targetID: UUID, explanation: String) -> UUID? {
        let explanation = JournalThread.oneLine(explanation)
        guard sourceID != targetID, entries.contains(where: { $0.id == sourceID }),
              entries.contains(where: { $0.id == targetID }), !explanation.isEmpty,
              explanation.count <= JournalThread.maximumExplanationLength else { return nil }
        if let index = threads.firstIndex(where: { $0.connects(sourceID, targetID) }) {
            threads[index].explanation = explanation
            if threads[index].status.isSuggested { threads[index].status = .manual }
            save()
            return threads[index].id
        }
        let thread = JournalThread(sourceID: sourceID, targetID: targetID, explanation: explanation, status: .manual)
        threads.append(thread)
        save()
        return thread.id
    }

    @discardableResult func addAIThreads(sourceID: UUID, suggestions: [AIThreadSuggestion]) -> Int {
        guard entries.contains(where: { $0.id == sourceID }) else { return 0 }
        var added = 0
        for suggestion in suggestions {
            let explanation = JournalThread.oneLine(suggestion.explanation)
            guard sourceID != suggestion.targetID, entries.contains(where: { $0.id == suggestion.targetID }),
                  !explanation.isEmpty, explanation.count <= JournalThread.maximumExplanationLength,
                  !threads.contains(where: { $0.connects(sourceID, suggestion.targetID) }) else { continue }
            threads.append(JournalThread(sourceID: sourceID, targetID: suggestion.targetID,
                                         explanation: explanation, status: .aiRecommended))
            added += 1
        }
        if added > 0 { save() }
        return added
    }

    func approveThread(_ id: UUID) {
        guard let index = threads.firstIndex(where: { $0.id == id }), threads[index].status.isSuggested else { return }
        threads[index].status = .aiApproved
        save()
    }

    @discardableResult func editThread(_ id: UUID, explanation: String) -> Bool {
        let explanation = JournalThread.oneLine(explanation)
        guard !explanation.isEmpty, explanation.count <= JournalThread.maximumExplanationLength,
              let index = threads.firstIndex(where: { $0.id == id }) else { return false }
        threads[index].explanation = explanation
        save()
        return true
    }

    func removeThread(_ id: UUID) {
        threads.removeAll { $0.id == id }
        save()
    }
}
