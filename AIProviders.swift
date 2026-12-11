import Foundation

enum AIProvider: String, Codable, CaseIterable, Identifiable {
    case chatGPT, gemini, claude, openAI, compatible
    var id: String { rawValue }
    var name: String {
        switch self {
        case .chatGPT: "ChatGPT"
        case .gemini: "Gemini"
        case .claude: "Claude"
        case .openAI: "OpenAI API"
        case .compatible: "Other compatible provider"
        }
    }
    var recipient: String {
        switch self {
        case .chatGPT, .openAI: "OpenAI"
        case .gemini: "Google"
        case .claude: "Anthropic"
        case .compatible: "your configured provider"
        }
    }
    var keyURL: URL? {
        switch self {
        case .chatGPT: URL(string: "https://chatgpt.com/settings/usage")
        case .gemini: URL(string: "https://aistudio.google.com/apikey")
        case .claude: URL(string: "https://platform.claude.com/settings/keys")
        case .openAI: URL(string: "https://platform.openai.com/api-keys")
        case .compatible: nil
        }
    }
    var baseURL: String {
        switch self {
        case .chatGPT, .openAI: "https://api.openai.com/v1"
        case .gemini: "https://generativelanguage.googleapis.com/v1beta"
        case .claude: "https://api.anthropic.com/v1"
        case .compatible: ""
        }
    }
}

// Only non-secret connection details are published to views.
struct AIProviderAccount: Codable, Identifiable, Equatable {
    var id = UUID()
    var provider: AIProvider
    var label: String
    var model: String
    var baseURL: String
}

struct AIProviderCredential: Codable, Equatable {
    var account: AIProviderAccount
    var key: String

    static func validated(id: UUID = UUID(), provider: AIProvider, label: String, model: String,
                          baseURL: String, key: String, requireModel: Bool = true) throws -> Self {
        let label = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let model = model.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard provider != .chatGPT, !label.isEmpty, label.count <= 80,
              !label.contains(where: \.isNewline), !key.isEmpty, key.utf8.count <= 8192,
              key.utf8.allSatisfy({ $0 >= 33 && $0 <= 126 }) else {
            throw AIProviderFailure.problem("Enter a connection name and a valid API key. Keys cannot contain spaces or line breaks.")
        }
        guard (!requireModel && model.isEmpty) || validModel(model) else {
            throw AIProviderFailure.problem("Choose a model or enter its exact model ID, up to 200 characters.")
        }
        if provider == .gemini && model.contains("/") {
            throw AIProviderFailure.problem("Use the Gemini model ID without a models/ prefix.")
        }
        let endpoint = (provider == .compatible ? baseURL : provider.baseURL).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: endpoint), components.scheme?.lowercased() == "https",
              let host = components.host, !host.isEmpty, components.user == nil, components.password == nil,
              components.query == nil, components.fragment == nil, let url = components.url,
              endpoint.utf8.count <= 2048 else {
            throw AIProviderFailure.problem("Enter an HTTPS API base URL without a username, password, query or fragment.")
        }
        return Self(account: AIProviderAccount(id: id, provider: provider, label: label, model: model,
            baseURL: url.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))), key: key)
    }

    static func validModel(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.count <= 200 && value.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || [45, 46, 47, 58, 95].contains($0)
        }
    }
}

enum AIProviderFailure: LocalizedError {
    case problem(String)
    var errorDescription: String? { if case .problem(let message) = self { return message }; return nil }
}

// Credentials never follow redirects, including x-goog-api-key headers.
final class AIProviderSessionDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

enum AIProviderClient {
    static let maximumResponseBytes = 1024 * 1024
    static let maximumTextBytes = 32768

    static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 90
        configuration.timeoutIntervalForResource = 120
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        return URLSession(configuration: configuration, delegate: AIProviderSessionDelegate(), delegateQueue: nil)
    }

    static func request(credential: AIProviderCredential, payload: [String: Any], instructions: String) throws -> URLRequest {
        let profile = credential.account
        let input = String(decoding: try JSONSerialization.data(withJSONObject: payload), as: UTF8.self)
        let path: String
        let body: [String: Any]
        switch profile.provider {
        case .chatGPT: throw AIProviderFailure.problem("Use ChatGPT account sign-in for this connection.")
        case .gemini:
            path = "models/\(profile.model):generateContent"
            body = ["systemInstruction": ["parts": [["text": instructions]]],
                    "contents": [["role": "user", "parts": [["text": input]]]],
                    "generationConfig": ["responseMimeType": "application/json", "maxOutputTokens": 8192]]
        case .claude:
            path = "messages"
            body = ["model": profile.model, "max_tokens": 8192, "stream": false,
                    "system": instructions, "messages": [["role": "user", "content": input]]]
        case .openAI:
            path = "responses"
            body = ["model": profile.model, "store": false, "stream": false, "max_output_tokens": 8192,
                    "instructions": instructions, "input": [["role": "user", "content": input]]]
        case .compatible:
            path = "chat/completions"
            body = ["model": profile.model, "stream": false, "max_tokens": 8192,
                    "messages": [["role": "system", "content": instructions], ["role": "user", "content": input]]]
        }
        var request = try authenticated(credential, path: path)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        guard request.httpBody!.count <= 1024 * 1024 else { throw AIProviderFailure.problem("The selected text is too large. Choose fewer or shorter sources.") }
        return request
    }

    static func authenticated(_ credential: AIProviderCredential, path: String) throws -> URLRequest {
        // Revalidate persisted credentials as well as editor input before sending a secret.
        let profile = credential.account
        let checked = try AIProviderCredential.validated(id: profile.id, provider: profile.provider, label: profile.label,
            model: profile.model, baseURL: profile.baseURL, key: credential.key, requireModel: false)
        guard let base = URL(string: checked.account.baseURL) else { throw AIProviderFailure.problem("The API base URL is invalid.") }
        var request = URLRequest(url: base.appendingPathComponent(path))
        if profile.provider == .gemini {
            request.setValue(checked.key, forHTTPHeaderField: "x-goog-api-key")
        } else { request.setValue("Bearer \(checked.key)", forHTTPHeaderField: "Authorization") }
        if profile.provider == .claude { request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version") }
        return request
    }

    static func json(_ request: URLRequest, provider: AIProvider, session: URLSession) async throws -> [String: Any] {
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else { throw AIProviderFailure.problem("The provider returned an unreadable response.") }
        guard (200...299).contains(http.statusCode) else { throw statusError(http.statusCode, provider: provider) }
        if response.expectedContentLength > maximumResponseBytes { throw AIProviderFailure.problem("The provider response was too large. No journal changes were made.") }
        var data = Data()
        for try await byte in bytes {
            try Task.checkCancellation()
            guard data.count < maximumResponseBytes else { throw AIProviderFailure.problem("The provider response was too large. No journal changes were made.") }
            data.append(byte)
        }
        try Task.checkCancellation()
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AIProviderFailure.problem("The provider returned unreadable JSON. No journal changes were made.")
        }
        return json
    }

    static func complete(credential: AIProviderCredential, payload: [String: Any], instructions: String, session: URLSession) async throws -> String {
        let request = try request(credential: credential, payload: payload, instructions: instructions)
        let object = try await json(request, provider: credential.account.provider, session: session)
        return try output(object, provider: credential.account.provider)
    }

    static func output(_ object: [String: Any], provider: AIProvider) throws -> String {
        func incomplete() -> AIProviderFailure { .problem("\(provider.name) did not return a complete text response. No journal changes were made. Try again or choose another model.") }
        let text: String
        switch provider {
        case .gemini:
            guard let candidate = (object["candidates"] as? [[String: Any]])?.first,
                  candidate["finishReason"] as? String == "STOP",
                  let parts = (candidate["content"] as? [String: Any])?["parts"] as? [[String: Any]] else { throw incomplete() }
            text = parts.filter { $0["thought"] as? Bool != true }.compactMap { $0["text"] as? String }.joined()
        case .claude:
            guard object["stop_reason"] as? String == "end_turn", let content = object["content"] as? [[String: Any]] else { throw incomplete() }
            text = content.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }.joined()
        case .openAI:
            guard object["status"] as? String == "completed", let output = object["output"] as? [[String: Any]] else { throw incomplete() }
            let content = output.filter { $0["type"] as? String == "message" }.flatMap { $0["content"] as? [[String: Any]] ?? [] }
            guard !content.contains(where: { $0["type"] as? String == "refusal" }) else { throw incomplete() }
            text = content.filter { $0["type"] as? String == "output_text" }.compactMap { $0["text"] as? String }.joined()
        case .compatible:
            guard let choice = (object["choices"] as? [[String: Any]])?.first, choice["finish_reason"] as? String == "stop",
                  let message = choice["message"] as? [String: Any], message["refusal"] == nil || message["refusal"] is NSNull,
                  let content = message["content"] as? String else { throw incomplete() }
            text = content
        case .chatGPT: throw incomplete()
        }
        var clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.hasPrefix("```json\n"), clean.hasSuffix("\n```") { clean = String(clean.dropFirst(8).dropLast(4)) }
        guard !clean.isEmpty, clean.utf8.count <= maximumTextBytes else { throw incomplete() }
        return clean
    }

    static func models(credential: AIProviderCredential, session: URLSession) async throws -> [ChatGPTModel] {
        let request = try authenticated(credential, path: "models")
        let object = try await json(request, provider: credential.account.provider, session: session)
        return try modelList(object, provider: credential.account.provider)
    }

    static func modelList(_ object: [String: Any], provider: AIProvider) throws -> [ChatGPTModel] {
        let values = object[provider == .gemini ? "models" : "data"] as? [[String: Any]] ?? []
        var seen = Set<String>()
        let models = values.compactMap { value -> ChatGPTModel? in
            if provider == .gemini && !(value["supportedGenerationMethods"] as? [String] ?? []).contains("generateContent") { return nil }
            guard var id = value[provider == .gemini ? "name" : "id"] as? String else { return nil }
            if provider == .gemini && id.hasPrefix("models/") { id = String(id.dropFirst(7)) }
            guard AIProviderCredential.validModel(id), seen.insert(id).inserted else { return nil }
            return ChatGPTModel(id: id, name: value["displayName"] as? String ?? value["display_name"] as? String ?? id)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        guard !models.isEmpty else { throw AIProviderFailure.problem("No models were listed for this connection. Check API access, or enter the provider's exact model ID manually.") }
        return models
    }

    static func statusError(_ status: Int, provider: AIProvider) -> AIProviderFailure {
        let message: String
        switch status {
        case 300...399: message = "The endpoint redirected the request. Use the provider's direct HTTPS API base URL. Credentials were not forwarded."
        case 401: message = "The API key was not accepted. Check or replace this connection's key."
        case 402: message = "Check API credits and billing for this connection's account or project."
        case 403: message = "This connection does not have access. Check the key's permissions and API billing."
        case 404: message = "The endpoint or model was not found. Check this connection's API base URL and model ID."
        case 429: message = "This connection reached a rate or usage limit. Check its quota or try again later."
        default: message = "The request could not be completed (HTTP \(status)). Check the connection or try again later."
        }
        return .problem("\(provider.name): \(message)")
    }
}
