import Foundation

enum ProjectBootstrap {
    static let dirs = [
        "chapters", "notes", "inspiration", "memory", "worldbook",
        "prompts/presets", "scene", "style", "chat"
    ]

    static let importableEntryNames = [
        "project.json",
        "chapters", "notes", "inspiration", "memory",
        "worldbook", "prompts", "scene", "style", "chat"
    ]

    static func ensureLayout(at root: URL, contentLanguage: ContentLanguage? = nil) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for d in dirs {
            try FileManager.default.createDirectory(
                at: root.appendingPathComponent(d, isDirectory: true),
                withIntermediateDirectories: true
            )
        }
        let json = root.appendingPathComponent("project.json")
        if !FileManager.default.fileExists(atPath: json.path) {
            if let contentLanguage {
                try NovelProject.saveContentLanguage(contentLanguage, at: root)
            } else {
                // Marker file only (§2.2 / §2.3); folder name is the sole title.
                try "{\n  \"version\": 1\n}\n".write(to: json, atomically: true, encoding: .utf8)
            }
        } else if let contentLanguage {
            var meta = NovelProject.readMetadata(at: root) ?? ProjectMetadata()
            if meta.contentLanguage == nil {
                meta.contentLanguage = contentLanguage
                try NovelProject.saveContentLanguage(contentLanguage, at: root)
            }
        }
        for (rel, text) in DefaultFiles.all where !exists(root, rel) {
            let url = root.appendingPathComponent(rel)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    /// Full starter tree (chapters, worldbook, scene, style) — same depth as Templates/SampleNovel.
    static func seedFullNovel(at root: URL, contentLanguage: ContentLanguage = .en) throws {
        try ensureLayout(at: root, contentLanguage: contentLanguage)

        let ch1Filename = ChapterNaming.filename(number: 1, language: contentLanguage)
        let ch1Heading = ChapterNaming.heading(number: 1, language: contentLanguage)
        let ch1 = root.appendingPathComponent("chapters/\(ch1Filename)")
        if !FileManager.default.fileExists(atPath: ch1.path) {
            try """
            \(ch1Heading)

            The rain had not stopped for three days.

            She waited by the window, turning a broken watch over in her palm.
            """.write(to: ch1, atomically: true, encoding: .utf8)
        }

        if contentLanguage == .en {
            let chZh = root.appendingPathComponent("chapters/第一章.md")
            if !FileManager.default.fileExists(atPath: chZh.path) {
                try """
                # 第一章

                （示例：「第N章」文件名会参与排序。）
                """.write(to: chZh, atomically: true, encoding: .utf8)
            }
        }

        let sceneSlug = ChapterNaming.sceneSlug(number: 1, language: contentLanguage)
        let scene1 = root.appendingPathComponent("scene/\(sceneSlug).scene.md")
        if !FileManager.default.fileExists(atPath: scene1.path) {
            try """
            ---
            pinned_steering: |
              Sparse prose; rainy mood.

              Establish watch motif; no dialogue yet.

              broken watch, grey light
            ---
            """.write(to: scene1, atomically: true, encoding: .utf8)
        }

        let wbRain = root.appendingPathComponent("worldbook/rain-omen.md")
        if !FileManager.default.fileExists(atPath: wbRain.path) {
            try """
            ---
            keys: [rain, storm, 雨]
            priority: 5
            ---

            Ongoing storms — mood, travel delays, and unease in the valley.
            """.write(to: wbRain, atomically: true, encoding: .utf8)
        }

        let wbHero = root.appendingPathComponent("worldbook/hero.md")
        if !FileManager.default.fileExists(atPath: wbHero.path) {
            try """
            ---
            keys: [she, 女主]
            priority: 8
            ---

            **Protagonist** — Watches the weather from the upper room; carries a broken watch.
            """.write(to: wbHero, atomically: true, encoding: .utf8)
        }

        let style = root.appendingPathComponent("style/examples.md")
        if !FileManager.default.fileExists(atPath: style.path)
            || (try? String(contentsOf: style, encoding: .utf8))?.contains("Paste voice") == true {
            try """
            (Replace with 1–2 paragraphs of your prose for voice matching.)

            The rain had not stopped for three days. She waited by the window, turning a broken watch over in her palm.
            """.write(to: style, atomically: true, encoding: .utf8)
        }
    }

    static func createSampleNovel(at root: URL, contentLanguage: ContentLanguage = .en) throws {
        try seedFullNovel(at: root, contentLanguage: contentLanguage)
    }

    private static func exists(_ root: URL, _ rel: String) -> Bool {
        FileManager.default.fileExists(atPath: root.appendingPathComponent(rel).path)
    }

    enum DefaultFiles {
        static let legacySuggestPreset = "Propose an improved or alternative version of <<<SELECTION>>>, respecting <<<CONTEXT_ABOVE>>> and <<<CONTEXT_BELOW>>>."

        static let defaultSuggestPreset = """
        Critique <<<SELECTION>>> using <<<CONTEXT_ABOVE>>> and <<<CONTEXT_BELOW>>>. Reply in the manuscript's language within 300–500 words (or 300–500 字):
        1. **Strengths** — what works well, briefly.
        2. **Weaknesses** — concrete issues in voice, pacing, clarity, logic, or repetition.
        3. **Suggestions** — 3–5 actionable edits, quoting phrases from <<<SELECTION>>> when helpful.
        4. Optional: one short, clearly marked illustrative rewrite only when it helps. Do not output a full replacement passage.
        """

        static let all: [(String, String)] = [
            ("prompts/main.md", "You help write fiction. Maintain voice, continuity, and pacing. Never rewrite prose unless asked."),
            ("prompts/persona.md", "You are a cowriter: write vivid scenes for Continue; give concise, constructive editorial critique for Suggest."),
            ("prompts/narrator.md", "Third-person limited, past tense."),
            ("prompts/scenario.md", "(Describe book premise, tone, and boundaries here.)"),
            ("prompts/cot.md", "Optional planning inside <thinking>...</thinking>, followed by your response."),
            ("prompts/presets/continue.md", "Continue directly from <<<CURSOR>>>. Output new prose only, matching the surrounding scene."),
            ("prompts/presets/suggest.md", defaultSuggestPreset),
            ("prompts/presets/chat.md", defaultChatPreset),
            ("style/examples.md", "(Paste voice samples or dialogue excerpts here.)"),
            ("memory/chart.md", defaultMemory),
            ("notes/suggestions.md", "# Notes\n\n"),
            ("inspiration/bank.md", "# Inspiration (unused Continue)\n\n")
        ]

        static let defaultChatPreset = "Discuss the story, characters, plot beats, or phrasing with the writer. Be direct, thoughtful, and grounded in the story's lore and memory."

        static let defaultMemory = """
        ---
        version: 1
        ---

        # Story memory

        | id | type | subject | fact | chapter | status |
        |----|------|---------|------|---------|--------|
        """
    }
}
