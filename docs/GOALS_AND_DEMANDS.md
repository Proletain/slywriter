# slywriter — goals, demands, mechanisms

A concise product contract for **slywriter**: what we must achieve, what we insist on, and *optional* ways to implement (choose as needed).

---

## 1. Vision (one line)

A **Mac-first, minimal novel studio** where the manuscript lives on disk, **AI is a cowriter** (steer → draft → pick → insert), and **prompts / lore / memory** behave like a writing-focused SillyTavern stack—not a chat RP client.

---

## 1.1 Current reality — UI is a stopstone

The **application as generated today is not usable as a product surface**. The interface is confusing: unclear hierarchy (chapters vs notes vs cowriter), too much exposed at once, weak affordances for the core loop (steer → generate → cherry-pick → insert), and no obvious path for a first-time writer. That creates a **stopstone**—many users will not get past launch and open folder to discover what the tool actually does.

**This is acknowledged in the contract:**

- The **alpha UI is throwaway scaffolding**—it proves engine wiring, not UX.
- **We will design the interface manually** (flows, layout, copy, progressive disclosure) before treating slywriter as shippable.
- Until that redesign lands, **goals/demands in §2–3 still define correct behavior**; the current SwiftUI layout does not define how that behavior should *feel* or *read*.
- Backend/file-model/prompt logic may continue in parallel; **UI work is a deliberate design pass**, not incremental polish on the existing three-column shell.

---

## 2. Goals

| ID | Goal | Success looks like |
|----|------|-------------------|
| G1 | **Write with low ceremony** | Chapters and notes are plain text files; opening a folder = opening a book. |
| G2 | **Chapter order without a database** | Chapters discovered and sorted from filenames (`chapter 2`, `第3章`, etc.). |
| G3 | **Controlled AI** | User leads (guide / plan / ideas), retries until satisfied; **novel file changes only on explicit insert**. |
| G4 | **Three destinations for AI output** | Prose → chapter; ideas/suggestions → notes; **unused Continue** → inspiration bank (later use). |
| G5 | **Cherry-pick, not all-or-nothing** | User selects part of a draft **or** uses one click on the full block. |
| G6 | **Selection-aware suggestions** | Highlight passage in chapter; AI sees paragraphs **above and below** the selection. |
| G7 | **Style & continuity via files** | Persona, scenario, CoT, worldbook, memory chart, scene steering—all **editable `.md`** (and tables where needed). |
| G8 | **API once** | User pastes provider key **once** (Keychain); mainstream OpenAI-compatible hosts (Gemini, DeepSeek, Grok, Kimi, Qwen, …). |
| G9 | **Iterate like ST** | Regenerate, multiple attempts, short follow-up steers in-session—not one-shot generation. |
| G10 | **Memory the user owns** | Story-state chart editable by hand; AI may **regenerate / update** on demand (with review). |
| G11 | **Native Mac alpha** | Runs as a real **`.app`** with bundle ID—not a bare CLI binary for daily use. |
| G12 | **Interface worth trying** | A **manually designed** UI: first session explains the loop; cowriter is easy to find; actions are obvious—**replacing** the current generated layout. |

---

## 3. Demands (non-negotiable behavior)

### 3.1 Filesystem & structure

- **D1** One **project folder** per novel; app is a shell over that tree.
- **D2** Minimum areas: `chapters/`, `notes/`, `inspiration/`, `prompts/`, `worldbook/`, `memory/`, `scene/`, `style/` (names may vary slightly; roles must exist).
- **D3** Autosave (debounced) for active chapter; no silent loss on chapter switch.

### 3.2 AI result → one click → one place

- **D4** Every AI outcome offers **Insert** and **→ Notes**. **Continue** prose also offers **→ Inspiration** for deferred use; Suggest output is not inspiration.
- **D5** **Partial**: select text in result → action (menu or equivalent) applies **only that selection**.
- **D6** **Whole**: buttons below the result card apply to the **entire** generation.
- **D7** **Inspiration** and **notes** never auto-modify the open chapter.

### 3.3 Before each AI call

- **D8** User may set **Guide** (how), **Plan** (beat), **Ideas** (seeds); injected for **this request** unless pinned to chapter/scene.
- **D9** **Continue** extends from cursor context; **Suggest** targets **selection** with explicit above/below context markers in the prompt.

### 3.4 Prompts & context injection

- **D10** Prompt stack assembled from **`.md` files** (persona, narrator, scenario, presets, CoT, style examples).
- **D11** **Worldbook**: keyword-triggered lore chunks when terms appear in context (ST World Info behavior).
- **D12** **Memory chart**: injected as authoritative story state; user can edit table/markdown manually.
- **D13** **CoT**: model may think in tagged blocks; **UI shows prose** for insert/notes/inspiration by default.

### 3.5 Session & steering

- **D14** **Regenerate** and **attempt history** without rewriting the chapter until user inserts.
- **D15** **Follow-up steer** (e.g. “shorter”, “more tension”) within the same cowriter session, token-bounded.
- **D16** Provider key stored in **OS secure storage**, not in project files or git.

### 3.6 Platform (current phase)

- **D17** **macOS first**; deliver as **`.app`** with `CFBundleIdentifier` for normal GUI lifecycle.
- **D18** User picks novel folder via standard **Open Folder** (sandbox/bookmarks optional later).

### 3.7 Interface (planned — not satisfied by current build)

- **D19** **Do not** treat the auto-generated alpha UI as the target experience; it fails **G12**.
- **D20** Ship interaction design via **manual** spec: primary tasks, screen map, labels, empty states, and where Guide / Plan / Ideas / Continue / Suggest / result actions live—**before** wide use.
- **D21** First-run path must answer: *where do I write?*, *how do I ask AI?*, *what happens to the text?*—without reading docs.

---

## 4. Mechanisms (optional — pick how to realize)

Mechanisms are **implementation choices**, not product law. Swap any row without changing goals/demands if behavior is preserved.

### 4.1 App shell

| Option | Mechanism | Notes |
|--------|-----------|--------|
| **A (current)** | SwiftPM executable + `scripts/build-app.sh` → `dist/SlyWriter.app` | Simple; `make run`. |
| B | Native **Xcode `.xcodeproj`** target | Better scheme signing; more setup. |
| C | Tauri / Electron | Cross-platform; heavier; not current goal. |

### 4.2 Editor

| Option | Mechanism | Notes |
|--------|-----------|--------|
| **A (current)** | `NSTextView` via `NSViewRepresentable` | Selection, context menu on drafts. |
| B | CodeMirror 6 (webview) | Richer diff/ghost text; more work. |
| C | SwiftUI `TextEditor` only | Faster MVP; weaker selection UX. |

### 4.3 Partial-result actions

| Option | Mechanism | Notes |
|--------|-----------|--------|
| **A (current)** | Right-click context menu on draft `NSTextView` | ST-adjacent muscle memory. |
| B | Floating bar near selection | More visible; more UI code. |
| C | Separate “selection buffer” + buttons | Fallback if menu is awkward. |

### 4.4 Chapter indexing

| Option | Mechanism | Notes |
|--------|-----------|--------|
| **A (current)** | Regex set: `chapter N`, `第N章`, `ch.N`, leading digits | Extend with user rules later. |
| B | Numeric prefix only (`01-title.md`) | Stricter; less natural language. |
| C | Manual reorder file (`order.json`) | Overrides sort when regex fails. |

### 4.5 Prompt assembly (SillyTavern-like)

| Option | Mechanism | Notes |
|--------|-----------|--------|
| **A (current)** | Ordered list of `.md` paths + string join into `system` / `user` | Easy to edit in Finder. |
| B | Preset JSON with slot order + `{{macros}}` | Closer to ST presets; import/export. |
| C | Single `prompt.md` per action | Minimal; less flexible. |

### 4.6 Worldbook

| Option | Mechanism | Notes |
|--------|-----------|--------|
| **A (current)** | One `.md` per entry; YAML `keys` + `priority`; scan context string | Matches ST “body only” injection rule. |
| B | Single `worldbook.jsonl` | Easier to tool; worse for hand-editing. |
| C | ST-compatible lorebook JSON import | Interop with ST ecosystem. |

### 4.7 Memory chart (st-memory-enhancement-like)

| Option | Mechanism | Notes |
|--------|-----------|--------|
| **A (current)** | `memory/chart.md` markdown table; manual edit + **Regenerate from chapter** | Alpha-simple. |
| B | Multi-sheet `template.json` + tables | Closer to ST memory plugin. |
| C | **Diff-before-apply** on AI updates | Stronger safety; required for “production” feel. |
| D | Separate cheap model for memory-only API calls | Cost control (plugin’s 主副 API idea). |

### 4.8 AI providers

| Option | Mechanism | Notes |
|--------|-----------|--------|
| **A (current)** | One **OpenAI-compatible** HTTP client; preset table per vendor | Covers most listed providers. |
| B | Per-vendor native SDKs | Only when compatible mode is insufficient (e.g. some Gemini flows). |
| C | Local **Ollama** endpoint | Offline; add as another preset URL. |

### 4.9 Scene steering persistence

| Option | Mechanism | Notes |
|--------|-----------|--------|
| **A (current)** | `scene/<chapter-slug>.scene.md` with pinned guide/plan/ideas | File-based Author’s Note. |
| B | YAML front matter in chapter file | One file per chapter; merge conflicts risk. |
| C | Ephemeral only (session RAM) | Simpler; loses pin across launches. |

### 4.10 Security & sandbox

| Option | Mechanism | Notes |
|--------|-----------|--------|
| **A (current)** | No sandbox; full folder access after user picks root | Alpha-frictionless. |
| B | App Sandbox + **security-scoped bookmarks** | Store-required path; more code. |

### 4.11 Interface design (required before “usable”)

| Option | Mechanism | Notes |
|--------|-----------|--------|
| **A (chosen direction)** | **Manual design first**: wireframes / Figma / markdown screen specs → implement in SwiftUI | Fixes stopstone; not iterating on current 3-column shell. |
| B | User-tested paper prototype → single primary column + sheet cowriter | Good for minimal writing-first layout. |
| C | Keep **NavigationSplitView** (current) and add tooltips | **Rejected for product**—insufficient; caused confusion. |
| D | ST-inspired panel naming and preset drawer | Optional metaphor after core loop is clear. |

---

## 5. Out of scope (for now)

- Cloud sync, collaboration, multi-user.
- Full ST preset / lorebook import UI.
- iOS/iPad (possible later via SwiftUI).
- Auto-commit AI prose into canon or memory without user action.
- Rich worldbuilding wiki beyond worldbook + memory.

---

## 6. Alpha → next (demand backlog)

| Priority | Demand gap | Suggested mechanism |
|----------|------------|---------------------|
| **P0** | **Unusable / confusing UI—user stopstone** | **Manual interface design** (§4.11 A); screen map + implement; do not ship current layout as-is |
| **P0b** | **Engine blockers** (fixed in code when possible) | Folder sheet picker; full `seedFullNovel`; chapter editor keyboard/focus (`ChapterTextView` must not clobber NSTextView while typing) |
| P1 | Insert at **real cursor** (not only append) | TextKit cursor offset → `<<<CURSOR>>>` |
| P2 | Memory **diff-before-apply** | Parse table delta UI |
| P3 | Floating one-click menu on draft selection | Mechanism 4.3 B |
| P4 | Prompt **preview** + token estimate | Read-only panel before send |
| P5 | Security-scoped bookmarks | Mechanism 4.10 B |

### 6.1 Audit supplement

The following requirements were added after comparing the product contract with the current source tree. Existing scaffolding is acknowledged below; it does not count as a finished interaction design or as satisfying the gaps.

#### Function supplements

- **F1 — Collapsible three-pane workspace:** Keep the chapter/file navigator, manuscript editor, and cowriter as the three primary areas. Let the left and right panes collapse independently and restore predictably; define narrow-window behavior and preserve the editor as the primary writing surface.
- **F2 — Continue / Suggest tabs:** Put Continue and Suggest in separate tabs in the right cowriter pane. The proposed tab labels are vertically stacked, one above the other. Each tab should expose only the controls and context relevant to that action.
- **F3 — Project file navigation:** The left pane must provide access to chapters and other relevant project files, including notes, inspiration, prompts, worldbook, memory, scene, and style. Opening a non-chapter file must clearly distinguish it from the active manuscript and provide the appropriate editor and save behavior.
- **F4 — Cursor-aware Continue:** Capture the actual editor cursor and surrounding context for Continue. Insert accepted output at that cursor position; do not treat the end of the chapter as the cursor by default.
- **F5 — Selection-aware Suggest result:** Keep the selected passage and its above/below context available. Make the result's relationship to the selection explicit (for example, preview as an alternative and offer an intentional replace/insert action); never silently replace manuscript text.
- **F6 — Destination rules:** Offer Insert and Notes actions on AI results. Offer Inspiration only for unused Continue prose; Suggest output must not be stored as deferred Continue inspiration. Partial selection actions and whole-result actions must follow the same rules.
- **F7 — Reviewed memory updates:** Show the proposed memory-chart changes and require an explicit apply action before writing them to `memory/chart.md`.
- **F8 — Safe switching and save feedback:** Preserve pending edits when switching between chapters, other files, or project folders. Show whether a save succeeded or failed instead of silently ignoring file-write errors.
- **F9 — First-session guidance:** Explain where to write, how to ask Continue or Suggest, and where generated text goes from the first session, with useful empty states and clear action labels.

#### Implementation cautions

- **C1 — Design before layout changes:** The current `NavigationSplitView` is engine scaffolding. Do not treat adding collapse buttons, tabs, or tooltips to it as the completed redesign. Specify the screen map, first-run flow, labels, empty states, panel behavior, and result actions first.
- **C2 — Three panes need responsive rules:** Three visible columns consume substantial width. Define minimum widths, independent collapse/restore behavior, and what happens when the window is narrow before implementing the layout.
- **C3 — Chapter and file state differ today:** The workspace currently tracks an active chapter and active note separately. Extending the navigator to prompts, worldbook, memory, and other files requires an explicit selection/editor model and save lifecycle; avoid accidentally saving one file's contents to another path.
- **C4 — TextKit owns cursor and selection details:** Continue-at-cursor and Suggest-on-selection depend on preserving the actual `NSTextView` cursor/selection through SwiftUI updates. The current cursor marker is appended to the chapter text, and current insertion appends output to the chapter; both behaviors must change for F4/F5.
- **C5 — Inspiration scope must stay consistent:** The current result UI offers Inspiration for both Continue and Suggest. The contract defines Inspiration as unused Continue prose, so remove or disable that destination for Suggest and keep the same restriction for partial selections.
- **C6 — Review memory before writing:** The current memory regeneration path replaces the chart immediately. Add a proposal/diff state and explicit confirmation so generated memory does not silently become story canon.
- **C7 — Exercise save transitions:** Chapter switching currently saves synchronously, while notes use an explicit Save button and project opening changes workspace state. Verify every transition (chapter ↔ note/other file, project ↔ project, close) against pending edits and surface write errors.
- **C8 — Clarify tab geometry:** “Vertically stacked tabs” means the Continue and Suggest tab controls are arranged top-to-bottom in the right pane. Keep this separate from stacking both tab contents at once; the selected tab owns the available panel space.

#### Current implementation baseline (source review)

- **Present as scaffolding:** three-column `NavigationSplitView`; chapter list and chapter creation; notes list/editor; debounced chapter save; Continue/Suggest buttons; draft attempts and follow-up field; selected-draft context menu and whole-result actions; prompt files, lorebook, memory chart, Keychain API key, provider settings, and `.app` build script.
- **Partial or missing:** independent pane-collapse behavior; general project-file browser; Continue/Suggest tabs; real-cursor context and insertion; Suggest replacement/preview workflow; restricted Inspiration destination; reviewed memory update; reliable save feedback and first-session guidance.
- This baseline is a static source inspection, not a runtime usability or data-loss test. Recheck the listed save transitions and panel behavior during implementation.

---

## 7. Glossary

| Term | Meaning |
|------|---------|
| **Continue** | AI writes following prose from cursor context. |
| **Suggest** | AI proposes changes/alternatives for **selected** passage. |
| **Inspiration** | Good **Continue** output not used in the current scene; `inspiration/` only. |
| **Worldbook** | Keyword-triggered **static** lore. |
| **Memory chart** | **Dynamic** story state (facts, threads, relationships). |
| **Steering** | Guide / Plan / Ideas for the **current** request. |
| **CoT** | Chain-of-thought in tags; prose stripped for display/actions. |

---

*Document version: aligned with **slywriter** alpha. **UI:** current app = engine scaffold only; **manual UI design** is P0. Update when goals or demands change—not when optional mechanisms switch.*
