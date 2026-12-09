import AppKit
import SwiftUI

@main struct JournalProviderChecks {
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        let fixture = ProviderFixture()
        ProviderProtocol.fixture = fixture
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ProviderProtocol.self]
        let session = URLSession(configuration: configuration, delegate: AIProviderSessionDelegate(), delegateQueue: nil)
        let credentials = ProviderCredentials()
        let future = Date().addingTimeInterval(3600).timeIntervalSinceReferenceDate
        credentials.data = try JSONSerialization.data(withJSONObject: ["hostID": "fixture-host", "selectedID": "client-a", "registrations": [
            ["clientID": "client-a", "email": "first@example.invalid", "tokens": ["accessToken": "fixture-account-a", "expiresAt": future, "scopes": ["chatgpt.tokens.use.direct"]]],
            ["clientID": "client-b", "email": "second@example.invalid", "tokens": ["accessToken": "fixture-account-b", "expiresAt": future, "scopes": ["chatgpt.tokens.use.direct"]]]]])
        let connection = ChatGPTConnection(credentials: credentials, legacyURL: nil, providerSession: session, chatGPTSession: session,
            providerSessionFactory: { URLSession(configuration: configuration, delegate: AIProviderSessionDelegate(), delegateQueue: nil) })
        precondition(connection.provider == .chatGPT && connection.ready && connection.accounts.count == 2, "Existing ChatGPT connections must migrate without losing sign-in")
        await connection.refreshModels()
        connection.setCurrentModel("fixture-model-a")
        connection.selectAccount("client-b")
        try await waitForModels(connection)
        connection.setCurrentModel("fixture-model-b")
        connection.selectAccount("client-a")
        try await waitForModels(connection)
        precondition(connection.currentModel == "fixture-model-a", "ChatGPT model preferences belong to the signed-in account")
        credentials.failWrites = true
        connection.selectAccount("client-b")
        precondition(connection.activeID == "client-a" && connection.currentModel == "fixture-model-a")
        credentials.failWrites = false
        var entry = Entry(); entry.title = "Fixture note"; entry.bodyText = "A synthetic observation about learning."
        _ = try await connection.suggest(entry: entry, groups: [])
        precondition(fixture.last?.value(forHTTPHeaderField: "Authorization") == "Bearer fixture-account-a")
        let count = fixture.count
        connection.selectProvider(.gemini)
        precondition(!connection.ready && connection.accounts.count == 2)
        do { _ = try await connection.suggest(entry: entry, groups: []); preconditionFailure("An unconfigured provider must not fall back to ChatGPT") } catch {}
        precondition(fixture.count == count)

        var personalID: UUID?
        for provider in AIProvider.allCases where provider != .chatGPT {
            connection.selectProvider(provider)
            let id = try connection.saveAPIAccount(provider: provider, label: "Personal \(provider.name)", model: "fixture-model-a",
                baseURL: "https://inference.example.invalid/v1", key: "fixture-key-\(provider.rawValue)")
            if provider == .gemini { personalID = id }
            precondition(connection.ready && connection.selectedAPIAccount?.id == id)
            _ = try await connection.suggest(entry: entry, groups: [])
            var target = Entry(); target.title = "Related fixture note"
            let threads = try await connection.suggestThreads(entry: entry, candidates: [target])
            precondition(threads.count == 1 && threads[0].targetID == target.id)
            let source = JournalSuggestionSource(title: "Fixture conversation", text: "User: I want to keep a record of the things I learn each week.", kind: .conversation)
            let topics = try await connection.suggestJournalTopics(sources: [source], focus: "Learning", groups: [])
            precondition(topics.count == 1 && topics[0].evidence[0].sourceID == source.id)
            let request = fixture.last!
            if provider == .gemini {
                precondition(request.url?.host == "generativelanguage.googleapis.com")
                precondition(request.value(forHTTPHeaderField: "x-goog-api-key") == "fixture-key-gemini")
                precondition(request.value(forHTTPHeaderField: "Authorization") == nil)
            } else {
                precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture-key-\(provider.rawValue)")
                precondition(request.value(forHTTPHeaderField: "x-goog-api-key") == nil)
            }
            if provider == .claude { precondition(request.value(forHTTPHeaderField: "anthropic-version") == "2026-10-21") }
            if provider == .openAI {
                let body = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any]
                precondition(body["store"] as? Bool == false && request.url?.path == "/v1/responses")
            }
            if provider == .compatible { precondition(request.url?.absoluteString == "https://inference.example.invalid/v1/chat/completions") }
        }
        connection.selectProvider(.gemini)
        let work = try connection.saveAPIAccount(provider: .gemini, label: "Work project", model: "fixture-work-model", key: "fixture-work-key")
        connection.selectAPIAccount(personalID!)
        precondition(connection.currentModel == "fixture-model-a")
        _ = try await connection.suggest(entry: entry, groups: [])
        precondition(fixture.last?.value(forHTTPHeaderField: "x-goog-api-key") == "fixture-key-gemini")
        connection.selectAPIAccount(work)
        _ = try await connection.suggest(entry: entry, groups: [])
        precondition(fixture.last?.value(forHTTPHeaderField: "x-goog-api-key") == "fixture-work-key")
        precondition(fixture.last?.url?.path.contains("fixture-work-model") == true)
        connection.setCurrentModel("fixture-work-model-2")
        let reloaded = ChatGPTConnection(credentials: credentials, legacyURL: nil, providerSession: session, chatGPTSession: session)
        precondition(reloaded.provider == .gemini && reloaded.selectedAPIAccount?.id == work && reloaded.currentModel == "fixture-work-model-2")
        let publicData = try JSONEncoder().encode(reloaded.apiAccounts)
        precondition(!String(decoding: publicData, as: UTF8.self).contains("fixture-work-key"), "Published account details cannot expose API keys")
        let before = credentials.data
        credentials.failWrites = true
        try rejects { try connection.saveAPIAccount(id: work, provider: .gemini, label: "Uncommitted rename", model: "other", key: "replacement-key") }
        precondition(credentials.data == before && connection.selectedAPIAccount?.label == "Work project")
        credentials.failWrites = false
        try connection.saveAPIAccount(id: work, provider: .gemini, label: "Work renamed", model: "fixture-work-model-2", key: "")
        _ = try await connection.suggest(entry: entry, groups: [])
        precondition(fixture.last?.value(forHTTPHeaderField: "x-goog-api-key") == "fixture-work-key", "Editing a model or label keeps that connection's key")
        try connection.saveAPIAccount(id: work, provider: .gemini, label: "Work renamed", model: "fixture-work-model-2", key: "fixture-rotated-key")
        _ = try await connection.suggest(entry: entry, groups: [])
        precondition(fixture.last?.value(forHTTPHeaderField: "x-goog-api-key") == "fixture-rotated-key")
        let available = try await connection.fetchAPIModels(id: work, provider: .gemini, label: "Work renamed", model: "", baseURL: "", key: "")
        precondition(available.count == 2 && available.allSatisfy { !$0.id.hasPrefix("models/") })
        connection.removeAPIAccount(work)
        precondition(!connection.ready && connection.provider == .gemini && connection.apiAccounts.contains { $0.id == personalID })
        connection.selectAPIAccount(personalID!)
        connection.lockForPrivacy()
        precondition(!connection.ready && connection.apiAccounts.isEmpty && connection.models.isEmpty)
        connection.unlockForPrivacy()
        precondition(connection.ready && connection.provider == .gemini && connection.selectedAPIAccount?.id == personalID)
        try checkInputsAndOutputs()
        // A cancelled request cannot return content after a privacy lock.
        fixture.delay = 0.1
        let beforeCancellation = fixture.count
        let cancelled = Task { try await connection.suggest(entry: entry, groups: []) }
        for _ in 0..<100 where fixture.count == beforeCancellation { try await Task.sleep(for: .milliseconds(1)) }
        precondition(fixture.count == beforeCancellation + 1, "Cancellation must exercise the injected provider transport")
        connection.lockForPrivacy()
        do { _ = try await cancelled.value; preconditionFailure("Locked requests must not return content") } catch {}
        precondition(!connection.ready && !connection.busy)
        if let index = CommandLine.arguments.firstIndex(of: "--render"), CommandLine.arguments.count > index + 1 {
            let output = URL(fileURLWithPath: CommandLine.arguments[index + 1])
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
            connection.unlockForPrivacy()
            NSApplication.shared.appearance = NSAppearance(named: .aqua)
            try render(AIConnectionSettings(connection: connection, automatic: .constant(false)), size: CGSize(width: 560, height: 900), to: output.appendingPathComponent("ai-connections.png"))
            try render(AIAccountEditor(connection: connection, provider: .gemini, account: connection.selectedAPIAccount, saved: {}),
                size: CGSize(width: 560, height: 800), to: output.appendingPathComponent("ai-account-editor.png"))
        }
        print("Passed: legacy ChatGPT migration, per-account models, four API transports across grouping/threads/drafts, credential isolation, no fallback, secure-save rollback, key rotation, account removal, privacy locking, cancellation and bounded response validation.")
    }

    @MainActor static func waitForModels(_ connection: ChatGPTConnection) async throws {
        for _ in 0..<100 {
            if !connection.busy && !connection.models.isEmpty { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        preconditionFailure("Fixture models were not loaded")
    }

    static func rejects<T>(_ operation: () throws -> T) throws {
        do { _ = try operation(); preconditionFailure("Invalid provider input must be rejected") } catch {}
    }

    static func checkInputsAndOutputs() throws {
        for endpoint in ["http://example.invalid/v1", "https://user:password@example.invalid/v1", "https://example.invalid/v1?key=secret", "https://example.invalid/v1#fragment"] {
            try rejects { try AIProviderCredential.validated(provider: .compatible, label: "Test", model: "model", baseURL: endpoint, key: "fixture-key") }
        }
        try rejects { try AIProviderCredential.validated(provider: .gemini, label: "Test", model: "models/wrong", baseURL: "", key: "fixture-key") }
        try rejects { try AIProviderCredential.validated(provider: .claude, label: "Test", model: "model", baseURL: "", key: "key\r\nInjected: header") }
        let outputs: [(AIProvider, [String: Any])] = [
            (.gemini, ["candidates": [["finishReason": "MAX_TOKENS", "content": ["parts": [["text": "partial"]]]]]]),
            (.claude, ["stop_reason": "max_tokens", "content": [["type": "text", "text": "partial"]]]),
            (.openAI, ["status": "incomplete", "output": []]),
            (.compatible, ["choices": [["finish_reason": "length", "message": ["content": "partial"]]]])]
        for (provider, output) in outputs { try rejects { try AIProviderClient.output(output, provider: provider) } }
        let thoughts = try AIProviderClient.output(["candidates": [["finishReason": "STOP", "content": ["parts": [
            ["text": "hidden", "thought": true], ["text": "{}"]]]]]], provider: .gemini)
        precondition(thoughts == "{}")
        let error = AIProviderClient.statusError(401, provider: .claude).localizedDescription
        precondition(error.contains("Claude") && !error.contains("fixture-key"))
    }

    @MainActor static func render<V: View>(_ content: V, size: CGSize, to output: URL) throws {
        let view = NSHostingView(rootView: content.font(TrailTypography.body).frame(width: size.width, height: size.height))
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view; window.orderFront(nil)
        RunLoop.current.run(until: Date().addingTimeInterval(0.4)); view.layoutSubtreeIfNeeded()
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw CocoaError(.fileReadUnknown) }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])!.write(to: output); window.orderOut(nil)
    }
}

private final class ProviderCredentials: ConnectionCredentialStore {
    var data: Data?
    var failWrites = false
    func read() throws -> Data? { data }
    func write(_ value: Data) throws {
        if failWrites { throw CredentialStoreError.problem("Fixture Keychain write failed") }
        data = value
    }
}

private final class ProviderFixture {
    private let lock = NSLock()
    private var requests: [URLRequest] = []
    var delay: TimeInterval = 0
    var count: Int { lock.lock(); defer { lock.unlock() }; return requests.count }
    var last: URLRequest? { lock.lock(); defer { lock.unlock() }; return requests.last }

    func respond(_ original: URLRequest) throws -> Data {
        var request = original
        if request.httpBody == nil, let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var data = Data(), buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                guard count >= 0 else { throw CocoaError(.fileReadUnknown) }
                if count == 0 { break }
                data.append(contentsOf: buffer.prefix(count))
            }
            request.httpBody = data
        }
        lock.lock(); requests.append(request); lock.unlock()
        if delay > 0 { Thread.sleep(forTimeInterval: delay) }
        if request.httpMethod == "GET" {
            if request.url?.host == "generativelanguage.googleapis.com" {
                return try JSONSerialization.data(withJSONObject: ["models": [
                    ["name": "models/fixture-model-a", "supportedGenerationMethods": ["generateContent"]],
                    ["name": "models/fixture-model-b", "supportedGenerationMethods": ["generateContent"]],
                    ["name": "models/embedding", "supportedGenerationMethods": ["embedContent"]]]])
            }
            return try JSONSerialization.data(withJSONObject: ["models": [
                ["slug": "fixture-model-a", "visibility": "list"], ["slug": "fixture-model-b", "visibility": "list"]],
                "data": [["id": "fixture-model-a"], ["id": "fixture-model-b"]]])
        }
        let body = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any]
        let input = (body["input"] as? [[String: Any]])?.first?["content"] as? String ??
            ((body["contents"] as? [[String: Any]])?.first?["parts"] as? [[String: Any]])?.first?["text"] as? String ??
            (body["messages"] as? [[String: Any]])?.last?["content"] as? String ?? "{}"
        let payload = try JSONSerialization.jsonObject(with: Data(input.utf8)) as! [String: Any]
        let result: [String: Any]
        if let sources = payload["sources"] as? [[String: Any]], let source = sources.first {
            result = ["suggestions": [["title": "A fixture topic", "question": "What would I like to learn?", "body": "A synthetic draft for testing.",
                "reason": "A supported learning topic.", "group_id": NSNull(),
                "evidence": [["source_id": source["id"]!, "quote": String((source["text"] as! String).prefix(40))]]]]]
        } else if let candidates = payload["candidate_notes"] as? [[String: Any]], let candidate = candidates.first {
            result = ["connections": [["note_id": candidate["id"]!, "reason": "Both notes explore learning."]]]
        } else { result = ["group_id": NSNull(), "name": "Learning", "reason": "A synthetic grouping suggestion."] }
        let text = String(decoding: try JSONSerialization.data(withJSONObject: result), as: UTF8.self)
        if body["stream"] as? Bool == true {
            let delta = String(decoding: try JSONSerialization.data(withJSONObject: ["type": "response.output_text.delta", "delta": text]), as: UTF8.self)
            return Data("data: \(delta)\n\ndata: {\"type\":\"response.completed\"}\n\n".utf8)
        }
        let output: [String: Any]
        switch request.url!.host! {
        case "generativelanguage.googleapis.com": output = ["candidates": [["finishReason": "STOP", "content": ["parts": [["text": text]]]]]]
        case "api.anthropic.com": output = ["stop_reason": "end_turn", "content": [["type": "text", "text": text]]]
        case "api.openai.com": output = ["status": "completed", "output": [["type": "message", "content": [["type": "output_text", "text": text]]]]]
        default: output = ["choices": [["finish_reason": "stop", "message": ["content": text]]]]
        }
        return try JSONSerialization.data(withJSONObject: output)
    }
}

private final class ProviderProtocol: URLProtocol {
    static var fixture: ProviderFixture?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            let data = try Self.fixture!.respond(request)
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() {}
}
