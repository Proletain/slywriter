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
        let chapter: String
        let cursorOffset: Int
        let chapterContextLimit: Int
        let steering: Steering
        let turns: [ChatTurn]
    }

    static func bundle(_ input: Input) -> PromptBundle {
        let loreText = input.chapter + "\n" + (input.selection ?? "")
        let (sysParts, matchedLore) = baseSystemParts(root: input.root, loreContext: loreText, steering: input.steering)

        let preset = input.action == .continueProse ? "prompts/presets/continue.md" : "prompts/presets/suggest.md"
        let task = read(input.root, preset) ?? ""

        let user: String
        switch input.action {
        case .continueProse, .chat:
            let chapterWithCursor = ParagraphContext.withCursor(input.chapter, utf16Offset: input.cursorOffset)
            user = """
            ### Chapter
            \(chapterWithCursor)

            ### Task
            \(task)
            """
        case .suggestOnSelection:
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
        // Lorebook, memory chart, style, prompts, and steering are always included in full (§3.4).
        var (sysParts, matchedLore) = baseSystemParts(
            root: input.root,
            loreContext: input.chapter + "\n" + recentChatText,
            steering: input.steering
        )

        let chatPreset = readNonEmpty(input.root, "prompts/presets/chat.md")
            ?? ProjectBootstrap.DefaultFiles.defaultChatPreset
        sysParts.append("### Cowriter Chat Role\n\n\(chatPreset)")

        // Only the manuscript excerpt is capped by the slider (§3.4).
        let excerpt = ChatStore.chapterExcerpt(
            chapter: input.chapter,
            cursorOffset: input.cursorOffset,
            maxChars: input.chapterContextLimit
        )
        if !excerpt.isEmpty {
            sysParts.append("### Manuscript Excerpt (up to \(input.chapterContextLimit) chars)\n\n\(excerpt)")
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

    private static func baseSystemParts(root: URL, loreContext: String, steering: Steering) -> ([String], [LoreEntry]) {
        var sys: [String] = []
        for rel in ["prompts/main.md", "prompts/persona.md", "prompts/narrator.md", "prompts/scenario.md"] {
            if let t = readNonEmpty(root, rel) { sys.append(t) }
        }
        let matchedLore = Lorebook.matchedEntries(root: root, in: loreContext)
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
