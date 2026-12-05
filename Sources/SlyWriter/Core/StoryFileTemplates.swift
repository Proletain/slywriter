import Foundation

/// Localized default file templates for story files (`notes/`, `inspiration/`, `memory/`,
/// `style/`, `worldbook/`), keeping canonical machine-readable headers and YAML keys in English.
enum StoryFileTemplates {
    static func defaultFiles(for language: ContentLanguage) -> [(String, String)] {
        [
            ("prompts/main.md", ProjectBootstrap.DefaultFiles.mainPrompt),
            ("prompts/persona.md", ProjectBootstrap.DefaultFiles.personaPrompt),
            ("prompts/narrator.md", ProjectBootstrap.DefaultFiles.narratorPrompt),
            ("prompts/scenario.md", ProjectBootstrap.DefaultFiles.scenarioPrompt),
            ("prompts/cot.md", ProjectBootstrap.DefaultFiles.cotPrompt),
            ("prompts/presets/continue.md", ProjectBootstrap.DefaultFiles.continuePreset),
            ("prompts/presets/suggest.md", ProjectBootstrap.DefaultFiles.defaultSuggestPreset),
            ("prompts/presets/chat.md", ProjectBootstrap.DefaultFiles.defaultChatPreset),
            ("style/examples.md", template(for: .style, contentLanguage: language)),
            ("memory/chart.md", template(for: .memory, contentLanguage: language)),
            ("notes/suggestions.md", template(for: .notes, contentLanguage: language)),
            ("inspiration/bank.md", template(for: .inspiration, contentLanguage: language))
        ]
    }

    static func template(
        for area: ProjectArea,
        name: String? = nil,
        contentLanguage: ContentLanguage
    ) -> String {
        switch area {
        case .notes:
            if let name { return "# \(name)\n\n" }
            switch contentLanguage {
            case .en: return "# Notes\n\n"
            case .zhHans: return "# 笔记\n\n"
            case .zhHK: return "# 筆記\n\n"
            case .de: return "# Notizen\n\n"
            }

        case .inspiration:
            if let name { return "# \(name)\n\n" }
            switch contentLanguage {
            case .en: return "# Inspiration (unused Continue)\n\n"
            case .zhHans: return "# 灵感（未使用的续写）\n\n"
            case .zhHK: return "# 靈感（未使用的續寫）\n\n"
            case .de: return "# Inspiration (ungenutztes Fortsetzen)\n\n"
            }

        case .memory:
            let heading: String
            switch contentLanguage {
            case .en: heading = "# Story memory"
            case .zhHans: heading = "# 故事记忆"
            case .zhHK: heading = "# 故事記憶"
            case .de: heading = "# Story-Gedächtnis"
            }
            return """
            ---
            version: 1
            ---

            \(heading)

            | id | type | subject | fact | chapter | status |
            |----|------|---------|------|---------|--------|
            """

        case .style:
            if let name { return "# \(name)\n\n" }
            switch contentLanguage {
            case .en: return "(Paste voice samples or dialogue excerpts here.)"
            case .zhHans: return "（在此粘贴文风示例或对话片段。）"
            case .zhHK: return "（在此貼上文風範例或對話片段。）"
            case .de: return "(Hier Stilbeispiele oder Dialogausschnitte einfügen.)"
            }

        case .worldbook:
            let entryName = name ?? "entry"
            let body: String
            switch contentLanguage {
            case .en: body = "Lore details here."
            case .zhHans: body = "在此填写设定详情。"
            case .zhHK: body = "在此填寫設定詳情。"
            case .de: body = "Hier Details zum Weltenbau einfügen."
            }
            return """
            ---
            keys: [\(entryName)]
            priority: 5
            ---

            \(body)
            """

        case .chapters, .prompts, .scene:
            let heading = name ?? area.title
            return "# \(heading)\n\n"
        }
    }
}
