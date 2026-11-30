import Foundation

struct CompletionClient {
    private struct Payload: Encodable {
        struct Msg: Encodable { let role: String; let content: String }
        let model: String
        let messages: [Msg]
        let temperature: Double
    }

    private struct Reply: Decodable {
        struct Choice: Decodable {
            struct Message: Decodable { let content: String? }
            let message: Message
        }
        let choices: [Choice]
    }

    func complete(messages: [ChatMessage], settings: AISettings) async throws -> String {
        let profile = ProviderProfile.find(settings.providerID)
        let key = APIKeyVault.load(provider: settings.providerID)
        if settings.providerID != "ollama", (key == nil || key?.isEmpty == true) {
            throw ClientError.noKey
        }
        let trimmedCustom = settings.customBaseURL?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let base = (!trimmedCustom.isEmpty ? URL(string: trimmedCustom) : nil) ?? profile.baseURL
        let endpoint = base.appendingPathComponent("chat/completions")

        var req = URLRequest(url: endpoint)
        req.httpMethod = "POST"
        req.timeoutInterval = 120
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let key, !key.isEmpty {
            req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }

        let body = Payload(
            model: settings.model.trimmingCharacters(in: .whitespacesAndNewlines),
            messages: messages.map { .init(role: $0.role.rawValue, content: $0.content) },
            temperature: 0.75
        )
        req.httpBody = try JSONEncoder().encode(body)

        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200 ..< 300).contains(http.statusCode) else {
            let bodyText = String(data: data, encoding: .utf8) ?? ""
            throw ClientError.http(bodyText.isEmpty ? "HTTP \((resp as? HTTPURLResponse)?.statusCode ?? 0)" : bodyText)
        }
        guard let text = try JSONDecoder().decode(Reply.self, from: data).choices.first?.message.content,
              !text.isEmpty else {
            throw ClientError.empty
        }
        return text
    }

    enum ClientError: LocalizedError {
        case noKey, empty, http(String)
        var errorDescription: String? {
            switch self {
            case .noKey: return "Add an API key in Settings (⌘,)."
            case .empty: return "Empty response from model."
            case .http(let m): return "API error: \(m.prefix(240))"
            }
        }
    }
}
