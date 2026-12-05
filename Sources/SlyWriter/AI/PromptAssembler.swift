import Foundation

struct PromptBundle: Equatable {
    let messages: [ChatMessage]
    let matchedLorebookTitles: [String]
    let estimatedTokens: Int
}

enum PromptAssembler {
    struct Input {
        let root: URL
        let action: CoworkerAction
        var targetArea: ProjectArea = .chapters
        var targetName: String = "Chapter"
        var targetURL: URL? = nil
        let chapter: String
        let cursorOffset: Int
        let selection: String?
        let above: String
        let below: String
        let steering: Steering
        let steers: [String]
        let priorDraftProse: String?
    }

    struct ChatInput {
        let root: URL
        var targetArea: ProjectArea = .chapters
        var targetName: String = "Chapter"
        let chapter: String
        let cursorOffset: Int
        let chapterContextLimit: Int
        let steering: Steering
        let turns: [ChatTurn]
    }

    static func bundle(_ input: Input) -> PromptBundle {
        let loreText = input.chapter + "\n" + (input.selection ?? "")
        var (sysParts, matchedLore) = baseSystemParts(
            root: input.root,
            loreContext: loreText,
            steering: input.steering,
            excludingLoreTitle: input.targetArea == .worldbook
                ? input.targetURL?.deletingPathExtension().lastPathComponent
                : nil
        )

        if input.targetArea != .chapters {
            sysParts.append(areaRoleGuidance(area: input.targetArea, name: input.targetName))
        }

        let user: String
        switch input.action {
        case .continueProse, .chat:
            let docWithCursor = ParagraphContext.withCursor(input.chapter, utf16Offset: input.cursorOffset)
            if input.targetArea == .chapters {
                let task = read(input.root, "prompts/presets/continue.md") ?? ""
                user = """
                ### Chapter
                \(docWithCursor)

                ### Task
                \(task)
                """
            } else {
                user = """
                ### \(input.targetArea.canonicalTitle) (\(input.targetName))
                \(docWithCursor)

                ### Task
                Continue directly from <<<CURSOR>>> for this \(input.targetArea.canonicalTitle.lowercased()) document. Output ONLY the new text to insert at <<<CURSOR>>>, matching the file's structure, language, and purpose (no extra commentary or code fences).
                """
            }

        case .suggestOnSelection:
            if input.targetArea == .chapters {
                let task = readNonEmpty(input.root, "prompts/presets/suggest.md")
                    ?? ProjectBootstrap.DefaultFiles.defaultSuggestPreset
                user = """
                <<<CONTEXT_ABOVE>>>
                \(input.above)

                <<<SELECTION>>>
                \(input.selection ?? "")

                <<<CONTEXT_BELOW>>>
                \(input.below)

                ### Task
                \(task)
                """
            } else {
                user = """
                ### Target File: \(input.targetArea.canonicalTitle) (\(input.targetName))

                <<<CONTEXT_ABOVE>>>
                \(input.above)

                <<<SELECTION>>>
                \(input.selection ?? "")

                <<<CONTEXT_BELOW>>>
                \(input.below)

                ### Task
                Critique <<<SELECTION>>> for this \(input.targetArea.canonicalTitle.lowercased()) file in light of <<<CONTEXT_ABOVE>>>, <<<CONTEXT_BELOW>>>, and established story canon. Reply in the document's language within 300–500 words (or 300–500 字) covering **Strengths**, **Weaknesses**, and **3–5 actionable Suggestions** (with at most one brief marked illustrative snippet if helpful).
                """
            }
        }

        var messages: [ChatMessage] = [
            ChatMessage(role: .system, content: sysParts.joined(separator: "\n\n---\n\n")),
            ChatMessage(role: .user, content: user)
        ]

        if !input.steers.isEmpty {
            if let prior = input.priorDraftProse, !prior.isEmpty {
                messages.append(ChatMessage(role: .assistant, content: prior))
            }
            let steerBlock = input.steers.enumerated()
                .map { "\($0.offset + 1). \($0.element)" }
                .joined(separator: "\n")
            messages.append(ChatMessage(
                role: .user,
                content: "Follow-up direction for the next attempt (apply all):\n\(steerBlock)"
            ))
        }

        return makeBundle(messages: messages, matchedLore: matchedLore)
    }

    static func chatBundle(_ input: ChatInput) -> PromptBundle {
        let trimmedTurns = ChatStore.trimTurns(input.turns)
        let recentChatText = trimmedTurns.map(\.content).joined(separator: "\n")
        var (sysParts, matchedLore) = baseSystemParts(
            root: input.root,
            loreContext: input.chapter + "\n" + recentChatText,
            steering: input.steering,
            excludingLoreTitle: nil
        )

        let chatPreset = readNonEmpty(input.root, "prompts/presets/chat.md")
            ?? ProjectBootstrap.DefaultFiles.defaultChatPreset
        sysParts.append("### Cowriter Chat Role\n\n\(chatPreset)")

        let excerpt = ChatStore.chapterExcerpt(
            chapter: input.chapter,
            cursorOffset: input.cursorOffset,
            maxChars: input.chapterContextLimit
        )
        if !excerpt.isEmpty {
            let heading = input.targetArea == .chapters
                ? "### Manuscript Excerpt (up to \(input.chapterContextLimit) chars)"
                : "### Active \(input.targetArea.canonicalTitle) Excerpt (\(input.targetName), up to \(input.chapterContextLimit) chars)"
            sysParts.append("\(heading)\n\n\(excerpt)")
        }

        var messages: [ChatMessage] = [
            ChatMessage(role: .system, content: sysParts.joined(separator: "\n\n---\n\n"))
        ]
        for turn in trimmedTurns {
            messages.append(ChatMessage(role: turn.role, content: turn.content))
        }
        return makeBundle(messages: messages, matchedLore: matchedLore)
    }

    static func messages(_ input: Input) -> [ChatMessage] {
        bundle(input).messages
    }

    static func memoryRegen(root: URL, currentChart: String, excerpt: String) -> [ChatMessage] {
        [
            ChatMessage(
                role: .system,
                content: read(root, "prompts/main.md") ?? "Maintain an accurate story memory markdown table."
            ),
            ChatMessage(role: .user, content: """
            Update the story memory markdown chart below using the chapter excerpt.
            Preserve existing facts that remain true, update changed facts, and add newly introduced characters, threads, or states.
            Output ONLY the complete updated markdown document (including frontmatter and table `| id | type | subject | fact | chapter | status |`), with no extra commentary.

            ### Current memory chart
            \(currentChart)

            ### Chapter excerpt
            \(excerpt)
            """)
        ]
    }

    private static func areaRoleGuidance(area: ProjectArea, name: String) -> String {
        let detail: String
        switch area {
        case .chapters:
            detail = "Write narrative manuscript prose."
        case .worldbook:
            detail = "You are co-writing a Worldbook / Lorebook entry (`\(name)`). Write clear, evocative lore facts, rules, history, character traits, or setting details consistent with the story's world and memory — NOT scene narrative unless asked. Do not repeat YAML `---` frontmatter."
        case .notes:
            detail = "You are co-writing a Story Notes / Outline document (`\(name)`). Write actionable plot beats, character ideas, outlines, or brainstormed notes matching the document's style."
        case .inspiration:
            detail = "You are co-writing in the Inspiration Bank (`\(name)`). Write vivid prose fragments, dialogue sparks, or atmospheric seeds."
        case .memory:
            detail = "You are co-writing in the Story Memory file (`\(name)`). Keep facts concise, accurate, and formatted consistently with the existing chart or notes."
        case .prompts:
            detail = "You are co-writing an AI Prompt / Persona template (`\(name)`). Write clear, direct system/task instructions for a fiction writing assistant."
        case .scene:
            detail = "You are co-writing Scene Steering notes (`\(name)`). Write concise tone, pacing, and beat guidance for the scene."
        case .style:
            detail = "You are co-writing Style & Voice Examples (`\(name)`). Write or refine sample passages that exemplify the desired narrative voice."
        }
        return "### Active Document Role\n\n\(detail)"
    }

    private static func baseSystemParts(
        root: URL,
        loreContext: String,
        steering: Steering,
        excludingLoreTitle: String?
    ) -> ([String], [LoreEntry]) {
        var sys: [String] = []
        for rel in ["prompts/main.md", "prompts/persona.md", "prompts/narrator.md", "prompts/scenario.md"] {
            if let t = readNonEmpty(root, rel) { sys.append(t) }
        }
        let matchedLore = Lorebook.matchedEntries(root: root, in: loreContext)
            .filter { $0.title != excludingLoreTitle }
        if !matchedLore.isEmpty {
            var out = "## Lorebook\n\n"
            for e in matchedLore {
                out += "### \(e.title)\n\(e.body)\n\n"
            }
            sys.append(out.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        if let mem = readNonEmpty(root, "memory/chart.md") {
            sys.append("### Story memory\n\n\(mem)")
        }
        if let style = readNonEmpty(root, "style/examples.md") {
            sys.append("### Style\n\n\(style)")
        }
        if let steer = steering.block { sys.append(steer) }
        if let cot = readNonEmpty(root, "prompts/cot.md") { sys.append(cot) }
        return (sys, matchedLore)
    }

    private static func makeBundle(messages: [ChatMessage], matchedLore: [LoreEntry]) -> PromptBundle {
        let totalChars = messages.reduce(0) { $0 + $1.content.count }
        let estTokens = max(1, Int(ceil(Double(totalChars) / 3.5)))
        return PromptBundle(
            messages: messages,
            matchedLorebookTitles: matchedLore.map(\.title),
            estimatedTokens: estTokens
        )
    }

    private static func read(_ root: URL, _ rel: String) -> String? {
        try? String(contentsOf: root.appendingPathComponent(rel), encoding: .utf8)
    }

    private static func readNonEmpty(_ root: URL, _ rel: String) -> String? {
        guard let s = read(root, rel)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else {
            return nil
        }
        return s
    }
}
