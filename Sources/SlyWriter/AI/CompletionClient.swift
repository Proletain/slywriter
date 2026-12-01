import Foundation

struct CompletionClient {
    var transportOverride: (([ChatMessage], AISettings, String) async throws -> String)? = nil

    struct Payload: Encodable, Equatable {
        struct Msg: Encodable, Equatable { let role: String; let content: String }
        let model: String
        let messages: [Msg]
        let stream: Bool?
        let temperature: Double
        let max_tokens: Int?
        let top_p: Double?
        let repetition_penalty: Double?
    }

    struct DZMMCardChatPayload: Encodable, Equatable {
        struct Card: Encodable, Equatable {
            let name: String
            let description: String
            let personality: String
            let scenario: String
            let first_message: String
            let system_prompt: String
        }
        struct ContextItem: Encodable, Equatable {
            let title: String
            let content: String
        }
        struct Msg: Encodable, Equatable {
            let role: String
            let content: String
        }

        let model: String
        let style: String
        let user_name: String
        let user_id: String
        let conversation_id: String
        let request_id: String
        let card: Card
        let context: [ContextItem]
        let messages: [Msg]
        let max_tokens: Int?
        let temperature: Double
    }

    private struct StandardReply: Decodable {
        struct Choice: Decodable {
            struct Message: Decodable { let content: String? }
            struct Delta: Decodable { let content: String? }
            let message: Message?
            let delta: Delta?
        }
        struct APIError: Decodable {
            let message: String?
        }
        let choices: [Choice]?
        let error: APIError?
    }

    static func isDZMMEndpoint(settings: AISettings, endpoint: URL? = nil) -> Bool {
        if settings.providerID == APIConfig.dzmmProviderID { return true }
        let url = endpoint ?? resolvedEndpoint(for: settings)
        return url.host?.lowercased().contains(APIConfig.dzmmHostKeyword) == true
    }

    static func resolvedEndpoint(for settings: AISettings) -> URL {
        let trimmedCustom = settings.customBaseURL?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !trimmedCustom.isEmpty, let customURL = URL(string: trimmedCustom) {
            if customURL.path.lowercased().hasSuffix("/\(APIConfig.chatCompletionsPath)") {
                return customURL
            }
            if settings.providerID == APIConfig.dzmmProviderID {
                let last = customURL.lastPathComponent.lowercased()
                if last == "v1" || last == "v2" {
                    return customURL.deletingLastPathComponent()
                        .appendingPathComponent(settings.dzmmMode.rawValue)
                        .appendingPathComponent(APIConfig.chatCompletionsPath)
                }
                if last == "ai" {
                    return customURL
                        .appendingPathComponent(settings.dzmmMode.rawValue)
                        .appendingPathComponent(APIConfig.chatCompletionsPath)
                }
            }
            return customURL.appendingPathComponent(APIConfig.chatCompletionsPath)
        }

        if settings.providerID == APIConfig.dzmmProviderID {
            return APIConfig.dzmmAPIRoot
                .appendingPathComponent(settings.dzmmMode.rawValue)
                .appendingPathComponent(APIConfig.chatCompletionsPath)
        }

        let profile = ProviderProfile.find(settings.providerID)
        return profile.baseURL.appendingPathComponent(APIConfig.chatCompletionsPath)
    }

    static func makePayload(messages: [ChatMessage], settings: AISettings) -> Payload {
        let dzmm = isDZMMEndpoint(settings: settings)
        return Payload(
            model: settings.model.trimmingCharacters(in: .whitespacesAndNewlines),
            messages: messages.map { .init(role: $0.role.rawValue, content: $0.content) },
            stream: dzmm ? true : nil,
            temperature: dzmm ? 0.7 : 0.75,
            max_tokens: settings.maxTokens > 0 ? settings.maxTokens : nil,
            top_p: dzmm ? 0.35 : nil,
            repetition_penalty: dzmm ? 1.05 : nil
        )
    }

    static func makeDZMMCardPayload(
        messages: [ChatMessage],
        settings: AISettings,
        conversationID: String = "slywriter_default",
        requestID: String? = nil,
        userID: String? = nil
    ) -> DZMMCardChatPayload {
        let sysMessages = messages.filter { $0.role == .system }.map(\.content)
        let chatTurns = messages.filter { $0.role != .system }

        var basePrompts: [String] = []
        var contextItems: [DZMMCardChatPayload.ContextItem] = []

        for sysText in sysMessages {
            for section in sysText.components(separatedBy: "\n\n---\n\n") {
                let trimmed = section.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { continue }
                if trimmed.hasPrefix("## ") || trimmed.hasPrefix("### ") {
                    let lines = trimmed.components(separatedBy: "\n")
                    let rawHeader = lines.first ?? "Context"
                    let cleanTitle = rawHeader
                        .trimmingCharacters(in: CharacterSet(charactersIn: "# "))
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    let body = lines.dropFirst().joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                    if !body.isEmpty {
                        contextItems.append(.init(title: cleanTitle.isEmpty ? "Context" : cleanTitle, content: body))
                    }
                } else {
                    basePrompts.append(trimmed)
                }
            }
        }

        let description = basePrompts.indices.contains(1) ? basePrompts[1] : "专业、敏锐的小说协同创作搭档。"
        let personality = basePrompts.indices.contains(2) ? basePrompts[2] : "贴合原作语感与叙事视角，不擅自改写正文。"
        let scenario = basePrompts.indices.contains(3) ? basePrompts[3] : "正在与作者共同打磨小说手稿与世界观设定。"
        let sysCombined = basePrompts.isEmpty ? "严格遵循创作指令输出结果。" : basePrompts.joined(separator: "\n\n")

        let resolvedUserID = userID ?? persistentDZMMUserID()
        let resolvedReqID = requestID ?? "sly_\(Int(Date().timeIntervalSince1970 * 1_000))_\(UUID().uuidString.prefix(6))"
        let mappedTurns: [DZMMCardChatPayload.Msg] = chatTurns.isEmpty
            ? [.init(role: "user", content: "你好")]
            : chatTurns.map { .init(role: $0.role.rawValue, content: $0.content) }

        return DZMMCardChatPayload(
            model: settings.model.trimmingCharacters(in: .whitespacesAndNewlines),
            style: "standard",
            user_name: "作者",
            user_id: resolvedUserID,
            conversation_id: conversationID,
            request_id: resolvedReqID,
            card: .init(
                name: "SlyWriter",
                description: description,
                personality: personality,
                scenario: scenario,
                first_message: "准备好继续创作了。",
                system_prompt: sysCombined
            ),
            context: contextItems,
            messages: mappedTurns,
            max_tokens: settings.maxTokens > 0 ? settings.maxTokens : nil,
            temperature: 0.8
        )
    }

    /// Parses either an OpenAI/DZMM SSE stream (`data: {...}\n` ... `data: [DONE]`) or a standard JSON reply.
    static func parseResponse(data: Data, contentType: String? = nil) throws -> String {
        let rawText = String(decoding: data, as: UTF8.self)
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw ClientError.empty
        }

        let looksLikeSSE = (contentType?.lowercased().contains("text/event-stream") == true)
            || trimmed.hasPrefix("data:")
            || trimmed.contains("\ndata:")

        if !looksLikeSSE && trimmed.hasPrefix("{") {
            let decoded = try JSONDecoder().decode(StandardReply.self, from: data)
            if let errMsg = decoded.error?.message, !errMsg.isEmpty {
                throw ClientError.http(errMsg)
            }
            if let text = decoded.choices?.first?.message?.content ?? decoded.choices?.first?.delta?.content,
               !text.isEmpty {
                return text
            }
            throw ClientError.empty
        }

        var accumulated = ""
        let decoder = JSONDecoder()

        for rawLine in rawText.components(separatedBy: "\n") {
            let line = rawLine.trimmingCharacters(in: CharacterSet(charactersIn: "\r "))
            guard line.hasPrefix("data:") else { continue }
            let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            if payload.isEmpty || payload == "[DONE]" { continue }

            guard let eventData = payload.data(using: .utf8),
                  let event = try? decoder.decode(StandardReply.self, from: eventData)
            else { continue }

            if let errMsg = event.error?.message, !errMsg.isEmpty {
                throw ClientError.http(errMsg)
            }
            if let piece = event.choices?.first?.delta?.content ?? event.choices?.first?.message?.content {
                accumulated += piece
            }
        }

        guard !accumulated.isEmpty else {
            throw ClientError.empty
        }
        return accumulated
    }

    func complete(
        messages: [ChatMessage],
        settings: AISettings,
        apiToken: String? = nil,
        conversationID: String = "slywriter_default"
    ) async throws -> String {
        if let transportOverride {
            return try await transportOverride(messages, settings, conversationID)
        }
        let key = apiToken ?? SecretsStore.shared.token(for: settings.providerID)
        if settings.providerID != APIConfig.ollamaProviderID, (key == nil || key?.isEmpty == true) {
            throw ClientError.noKey
        }
        let endpoint = Self.resolvedEndpoint(for: settings)
        let useCardV2 = settings.providerID == APIConfig.dzmmProviderID && settings.dzmmMode == .v2CardChat
        let expectsStream = Self.isDZMMEndpoint(settings: settings, endpoint: endpoint)

        var req = URLRequest(url: endpoint)
        req.httpMethod = "POST"
        req.timeoutInterval = 180
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if expectsStream {
            req.setValue("text/event-stream, application/json", forHTTPHeaderField: "Accept")
        }
        if let key, !key.isEmpty {
            req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }

        if useCardV2 {
            let cardBody = Self.makeDZMMCardPayload(
                messages: messages,
                settings: settings,
                conversationID: conversationID
            )
            req.httpBody = try JSONEncoder().encode(cardBody)
        } else {
            let body = Self.makePayload(messages: messages, settings: settings)
            req.httpBody = try JSONEncoder().encode(body)
        }

        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200 ..< 300).contains(http.statusCode) else {
            let statusCode = (resp as? HTTPURLResponse)?.statusCode ?? 0
            let bodyText = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            throw ClientError.http(bodyText.isEmpty ? "HTTP \(statusCode)" : "HTTP \(statusCode): \(bodyText)")
        }

        let contentType = http.value(forHTTPHeaderField: "Content-Type")
        return try Self.parseResponse(data: data, contentType: contentType)
    }

    private static func persistentDZMMUserID(_ defaults: UserDefaults = .standard) -> String {
        let key = "slywriter.dzmm.userID"
        if let existing = defaults.string(forKey: key), !existing.isEmpty {
            return existing
        }
        let created = "slywriter_\(UUID().uuidString.lowercased().prefix(12))"
        defaults.set(created, forKey: key)
        return created
    }

    enum ClientError: LocalizedError {
        case noKey, empty, http(String)
        var errorDescription: String? {
            switch self {
            case .noKey: return "Add an API key in Settings (⌘,)."
            case .empty: return "Empty response from model."
            case .http(let m): return "API error: \(m.prefix(320))"
            }
        }
    }
}
