import Foundation

/// Single source of truth for all provider endpoints, base URLs, curated model IDs, context windows, and defaults (§1.1 / R3).
enum APIConfig {
    struct ProviderSpec: Equatable {
        let id: String
        let label: String
        let baseURL: URL
        let helpURL: URL
        let defaultModels: [String]
        let isThirdPartyProxy: Bool
        let isPrivate: Bool

        init(
            id: String,
            label: String,
            baseURL: URL,
            helpURL: URL,
            defaultModels: [String],
            isThirdPartyProxy: Bool = false,
            isPrivate: Bool = false
        ) {
            self.id = id
            self.label = label
            self.baseURL = baseURL
            self.helpURL = helpURL
            self.defaultModels = defaultModels
            self.isThirdPartyProxy = isThirdPartyProxy
            self.isPrivate = isPrivate
        }
    }

    struct CuratedModelSpec: Equatable {
        let id: String
        let name: String
        let contextWindow: Int
    }

    // MARK: - Provider IDs & Defaults

    static let dzmmProviderID = "dzmm"
    static let legacySillyTravenProviderID = "sillytraven"
    static let ollamaProviderID = "ollama"

    static let defaultProviderID = "deepseek"
    static let defaultModelID = "deepseek-chat"
    static let defaultMaxTokens = 1_200
    static let maxTokensPresets: [Int] = [0, 800, 1_200, 2_048, 4_096, 8_192]
    static let conservativeUnknownWindow = 16_384

    // MARK: - DZMM Endpoints & Host Matching

    static let dzmmAPIRoot = URL(string: "https://api.sillytraven.dev/api/ai")!
    static let dzmmV1BaseURL = URL(string: "https://api.sillytraven.dev/api/ai/v1")!
    static let dzmmHelpURL = URL(string: "https://api.sillytraven.dev/")!
    static let dzmmHostKeyword = "sillytraven.dev"

    static let chatCompletionsPath = "chat/completions"
    static let v1ModelsPath = "v1/models"
    static let v2ModelsPath = "v2/models"
    static let genericModelsPath = "models"

    // MARK: - Curated DZMM Models

    static let curatedDZMMModels: [CuratedModelSpec] = [
        .init(id: "x-apex-surge-0505-16k", name: "X-Apex Surge 16K", contextWindow: 16_384),
        .init(id: "x-apex-dash-0826-128k", name: "X-Apex Dash 128K", contextWindow: 131_072),
        .init(id: "x-apex-pulse-0731-128k", name: "X-Apex Pulse 128K", contextWindow: 131_072),
        .init(id: "x-apex-xl-1110", name: "X-Apex XL 32K", contextWindow: 32_768),
        .init(id: "x-apex-sigma-0829", name: "X-Apex Sigma 32K", contextWindow: 32_768),
        .init(id: "nalang-turbo-1115", name: "Nalang Turbo 32K", contextWindow: 32_768),
        .init(id: "nalang-max-0826", name: "Nalang Max 32K", contextWindow: 32_768)
    ]

    // MARK: - Provider Catalogue

    static let providers: [ProviderSpec] = [
        .init(
            id: "deepseek",
            label: "DeepSeek",
            baseURL: URL(string: "https://api.deepseek.com/v1")!,
            helpURL: URL(string: "https://platform.deepseek.com/")!,
            defaultModels: ["deepseek-chat", "deepseek-reasoner"],
            isThirdPartyProxy: false
        ),
        .init(
            id: "gemini",
            label: "Gemini",
            baseURL: URL(string: "https://generativelanguage.googleapis.com/v1beta/openai/")!,
            helpURL: URL(string: "https://aistudio.google.com/apikey")!,
            defaultModels: ["gemini-2.5-flash", "gemini-2.5-pro", "gemini-2.0-flash"],
            isThirdPartyProxy: false
        ),
        .init(
            id: "grok",
            label: "Grok",
            baseURL: URL(string: "https://api.x.ai/v1")!,
            helpURL: URL(string: "https://console.x.ai/")!,
            defaultModels: ["grok-3", "grok-3-mini", "grok-2-latest"],
            isThirdPartyProxy: false
        ),
        .init(
            id: "kimi",
            label: "Kimi",
            baseURL: URL(string: "https://api.moonshot.cn/v1")!,
            helpURL: URL(string: "https://platform.moonshot.cn/")!,
            defaultModels: ["moonshot-v1-8k", "moonshot-v1-32k", "kimi-latest"],
            isThirdPartyProxy: false
        ),
        .init(
            id: "qwen",
            label: "Qwen",
            baseURL: URL(string: "https://dashscope.aliyuncs.com/compatible-mode/v1")!,
            helpURL: URL(string: "https://dashscope.aliyun.com/")!,
            defaultModels: ["qwen-plus", "qwen-max", "qwen-turbo"],
            isThirdPartyProxy: false
        ),
        .init(
            id: "openai",
            label: "OpenAI",
            baseURL: URL(string: "https://api.openai.com/v1")!,
            helpURL: URL(string: "https://platform.openai.com/api-keys")!,
            defaultModels: ["gpt-4.1", "gpt-4.1-mini", "gpt-4o"],
            isThirdPartyProxy: false
        ),
        .init(
            id: ollamaProviderID,
            label: "Local (Ollama)",
            baseURL: URL(string: "http://localhost:11434/v1")!,
            helpURL: URL(string: "https://ollama.com/")!,
            defaultModels: ["llama3.2", "qwen2.5"],
            isThirdPartyProxy: false
        ),
        .init(
            id: dzmmProviderID,
            label: "DZMM",
            baseURL: dzmmV1BaseURL,
            helpURL: dzmmHelpURL,
            defaultModels: curatedDZMMModels.map(\.id),
            isThirdPartyProxy: true,
            isPrivate: true
        )
    ]

    // MARK: - Known Context Windows

    static let curatedWindows: [String: Int] = {
        var map: [String: Int] = [
            "deepseek-chat": 65_536,
            "deepseek-reasoner": 65_536,
            "gemini-2.5-flash": 1_048_576,
            "gemini-2.5-pro": 1_048_576,
            "gemini-2.0-flash": 1_048_576,
            "grok-3": 131_072,
            "grok-3-mini": 131_072,
            "grok-2-latest": 131_072,
            "moonshot-v1-8k": 8_192,
            "moonshot-v1-32k": 32_768,
            "kimi-latest": 131_072,
            "qwen-plus": 131_072,
            "qwen-max": 32_768,
            "qwen-turbo": 131_072,
            "gpt-4.1": 1_048_576,
            "gpt-4.1-mini": 1_048_576,
            "gpt-4o": 131_072,
            "llama3.2": 32_768,
            "qwen2.5": 32_768
        ]
        for item in curatedDZMMModels {
            map[item.id.lowercased()] = item.contextWindow
        }
        return map
    }()
}
