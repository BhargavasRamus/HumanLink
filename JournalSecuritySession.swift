import SwiftUI
import LocalAuthentication

@MainActor final class JournalSecuritySession: ObservableObject {
    @Published private(set) var isUnlocked = false
    @Published private(set) var authenticating = false
    @Published private(set) var issue: String?
    private var context: LAContext?
    private var generation = UUID()
    private var idleTask: Task<Void, Never>?
    private var idleAction: (() -> Void)?
    private(set) var lastActivity = Date()
    let idleInterval: TimeInterval
    private let authenticateForTesting: (() async throws -> Void)?

    init(idleInterval: TimeInterval = 300, authenticate: (() async throws -> Void)? = nil) {
        self.idleInterval = max(1, idleInterval); authenticateForTesting = authenticate
    }
    func activity(at date: Date = Date()) { if isUnlocked { lastActivity = date } }
    func checkInactivity(at date: Date = Date()) {
        if isUnlocked && date.timeIntervalSince(lastActivity) >= idleInterval { idleAction?() }
    }

    func unlock(journal: Journal, connection: any JournalPrivateConnection) async {
        guard !authenticating, !isUnlocked else { return }
        authenticating = true
        issue = nil
        let expected = generation
        let authentication = LAContext()
        context = authentication
        defer {
            if generation == expected {
                authenticating = false
                if !isUnlocked { authentication.invalidate(); context = nil }
            }
        }
        do {
            if let authenticateForTesting { try await authenticateForTesting() }
            else {
                var error: NSError?
                guard authentication.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
                    throw JournalStorageError.problem("Set a device passcode or login password to unlock your private journal.")
                }
                guard try await authentication.evaluatePolicy(.deviceOwnerAuthentication,
                    localizedReason: "Unlock your private HumanTrail journal") else { throw CancellationError() }
            }
            guard generation == expected else { return }
            journal.authorizeKeyAccess(authentication)
            AppRuntime.unlockJournal(journal)
            guard journal.isReady else { throw JournalStorageError.problem(journal.issue ?? "The journal could not be opened.") }
            connection.unlockForPrivacy()
            isUnlocked = true
            activity()
            idleAction = { [weak self, weak journal, weak connection] in
                if let self, let journal, let connection { self.lock(journal: journal, connection: connection) }
            }
            idleTask?.cancel()
            idleTask = Task { [weak self] in
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .seconds(1)) } catch { return }
                    self?.checkInactivity()
                }
            }
        } catch {
            guard generation == expected else { return }
            issue = error is CancellationError ? "Unlock cancelled." : error.localizedDescription
        }
    }

    func lock(journal: Journal, connection: any JournalPrivateConnection) {
        generation = UUID()
        idleTask?.cancel(); idleTask = nil; idleAction = nil
        authenticating = false
        isUnlocked = false
        journal.lockForPrivacy()
        context?.invalidate(); context = nil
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
        .modifier(JournalActivityObserver { session.activity() })
        .onChange(of: scenePhase) { _, phase in
            if phase == .background || (phase == .inactive && !session.authenticating) {
                session.lock(journal: journal, connection: connection)
            }
        }
        .onDisappear { session.lock(journal: journal, connection: connection) }
    }
}
