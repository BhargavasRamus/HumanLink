import SwiftUI
import LocalAuthentication

@MainActor final class JournalSecuritySession: ObservableObject {
    @Published private(set) var isUnlocked = false
    @Published private(set) var authenticating = false
    @Published private(set) var issue: String?
    private var context: LAContext?
    private var generation = UUID()
    private let authenticateForTesting: (() async throws -> Void)?

    init(authenticate: (() async throws -> Void)? = nil) { authenticateForTesting = authenticate }

    func unlock(journal: Journal, connection: any JournalPrivateConnection) async {
        guard !authenticating, !isUnlocked else { return }
        authenticating = true
        issue = nil
        let expected = generation
        defer { if generation == expected { authenticating = false; context = nil } }
        do {
            if let authenticateForTesting { try await authenticateForTesting() }
            else {
                let authentication = LAContext()
                context = authentication
                var error: NSError?
                guard authentication.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
                    throw JournalStorageError.problem("Set a device passcode or login password to unlock your private journal.")
                }
                guard try await authentication.evaluatePolicy(.deviceOwnerAuthentication,
                    localizedReason: "Unlock your private HumanTrail journal") else { throw CancellationError() }
            }
            guard generation == expected else { return }
            AppRuntime.unlockJournal(journal)
            guard journal.isReady else { throw JournalStorageError.problem(journal.issue ?? "The journal could not be opened.") }
            connection.unlockForPrivacy()
            isUnlocked = true
        } catch {
            guard generation == expected else { return }
            issue = error is CancellationError ? "Unlock cancelled." : error.localizedDescription
        }
    }

    func lock(journal: Journal, connection: any JournalPrivateConnection) {
        generation = UUID()
        context?.invalidate()
        context = nil
        authenticating = false
        isUnlocked = false
        journal.lockForPrivacy()
        connection.lockForPrivacy(preservingSignIn: connection.signingIn)
    }
}

struct JournalSecurityGate: View {
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject var session: JournalSecuritySession
    @ObservedObject var journal: Journal
    @ObservedObject var connection: ChatGPTConnection
    var body: some View {
        ZStack {
            if session.isUnlocked {
                JournalView(journal: journal, chatGPT: connection)
            } else {
                VStack(spacing: 16) {
                    Image(systemName: "lock.fill").font(TrailTypography.hero)
                    Text("Your journal is locked").font(TrailTypography.fieldTitle)
                    Text("Use Face ID, Touch ID, or your device password to open it.")
                        .font(TrailTypography.body).multilineTextAlignment(.center)
                    Button("Unlock Journal") { Task { await session.unlock(journal: journal, connection: connection) } }
                        .buttonStyle(.borderedProminent).disabled(session.authenticating)
                    if session.authenticating { ProgressView() }
                    if connection.signingIn {
                        Button("Cancel ChatGPT Sign-in") { connection.cancelSignIn() }
                    }
                    if let issue = session.issue { Text(issue).font(TrailTypography.footnote).multilineTextAlignment(.center) }
                }
                .padding(TrailLayout.popoverPadding).frame(maxWidth: .infinity, maxHeight: .infinity)
                .foregroundStyle(TrailPalette.primaryText).background(TrailPalette.fieldJournal.paper)
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background || (phase == .inactive && !session.authenticating) {
                session.lock(journal: journal, connection: connection)
            }
        }
        .onDisappear { session.lock(journal: journal, connection: connection) }
    }
}
