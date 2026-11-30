# slywriter — UI & Interaction Specification

This document fulfills **D20**, **D21**, **F1–F9**, and **C1–C8** from `docs/GOALS_AND_DEMANDS.md`. It specifies the screen map, layout geometry, responsive rules, first-run onboarding, file navigation, cursor/selection semantics, cowriter tab structure, destination rules, and reviewed memory updates before implementation.

---

## 1. Screen Map & Window Chrome

### Window Minimums & Chrome
- **Main Window** (`slywriter` — `<Project Title>`):
  - Minimum window size: `820 × 560` (default launch: `1280 × 780`).
  - Top toolbar (compact, single row):
    - **Left cluster**: Toggle Navigator (`⌘⌥1`), Project title + **Open Folder…** (`⇧⌘O`).
    - **Center cluster**: Active file badge (`Chapter` vs `File: <area>`) + live **Save Status** pill (`Saved`, `Editing…`, `Saving…`, `Save Failed` with Retry).
    - **Right cluster**: **Memory Chart** (`⌘M`) badge/button, **Settings** (`⌘,`), Toggle Cowriter (`⌘⌥2`).

### Responsive Three-Pane Architecture (F1, C2)
Replacing `NavigationSplitView` with a custom, deterministic `HSplitView` / collapsible pane container (`WorkspaceShellView`):

1. **Left Pane — Project Navigator** (`min: 200`, `ideal: 230`, `max: 320`, independently collapsible):
   - **Manuscript (`chapters/`)**: Sorted by `ChapterIndex`. `+ New Chapter` button in header.
   - **Story Files** (grouped collapsible sections per D2 / F3):
     - `notes/` (ideas, stashed suggestions, scratchpads) + `+ New Note`
     - `inspiration/` (deferred Continue prose)
     - `worldbook/` (keyword-triggered `.md` lore files) + `+ New Entry`
     - `memory/` (`chart.md` — opens inline or triggers Memory Chart review sheet)
     - `prompts/` (`main.md`, `persona.md`, `narrator.md`, `scenario.md`, `cot.md`, `presets/continue.md`, `presets/suggest.md`)
     - `scene/` (pinned `.scene.md` steering files)
     - `style/` (`examples.md`)
2. **Center Pane — Primary Writing Surface** (`min: 380`, `flexible`, always preserved as primary):
   - **Chapter Mode**: Clean manuscript editor (`ChapterTextView` backed by `NSTextView`), warm/neutral writing margins, live word/character count, cursor line/offset indicator, and subtle inline banner when text is selected (`N chars selected · Ready for Suggest`).
   - **Auxiliary File Mode** (F3 / C3): Clearly distinct header banner indicating the folder role (e.g., `Worldbook · Keyword Lore` or `Prompt Stack · System Instruction` or `Inspiration Bank · Read/Edit`), explicit `Save Now (⌘S)` + debounced autosave, and a quick `Back to Chapter` pill if a chapter was previously active.
   - **Empty / First-Run State** (D21 / F9): When no project is open, or when a project has no chapters yet.
3. **Right Pane — Cowriter Studio** (`min: 310`, `ideal: 370`, `max: 480`, independently collapsible):
   - Always shows **Vertically Stacked Mode Tabs** at the top of the pane (F2 / C8):
     - Tab 1 (top): **Continue** — *"Write forward from your cursor"*
     - Tab 2 (bottom): **Suggest** — *"Revise or explore alternatives for selected text"*
   - Only the **selected tab** owns the Cowriter panel body below the tab switcher.

### Narrow-Window Rules (C2)
- Minimum editor width (`380pt`) is protected at all times.
- If window width drops below `960pt` while both side panes are open, the right Cowriter pane stays open if actively focused, or the left Navigator auto-collapses first (with a clear toolbar restore toggle).
- If window width drops below `740pt` (should user force narrow layout or split-screen), whichever secondary pane was opened least recently auto-collapses so the Editor never shrinks below `380pt`.
- Left and right panes each keep independent `@AppStorage` / state flags (`isNavigatorOpen`, `isCowriterOpen`) and restore predictably when toggled back.

---

## 2. First-Run & Onboarding Flow (D21, F9)

When `ws.project == nil` (first launch or no folder chosen):
- Present a focused, welcoming **Start Screen** inside the center canvas (instead of immediately blocking with an unexplained `NSOpenPanel`):
  1. **Title & One-Line Pitch**: *"slywriter — Your manuscript on disk, AI as your cowriter."*
  2. **Primary Actions**:
     - **Open Novel Folder…** (`NSOpenPanel`)
     - **Create New Novel…** (pick parent folder + enter novel title → scaffolds `chapters/chapter 1.md` and standard dirs)
     - **Try Sample Novel** (copies bundled/repo `Templates/SampleNovel` or scaffolds sample chapter + worldbook in a chosen folder)
  3. **3-Step Visual Loop Explanation** (answers D21 without reading docs):
     - **1. Where you write**: Chapters are plain `.md` files in `chapters/`, autosaved as you type.
     - **2. How to ask AI**: Place your cursor and use **Continue**, or highlight a passage and use **Suggest**. Steer with Guide / Plan / Ideas.
     - **3. What happens to text**: Drafts stay in the Cowriter until you explicitly click **Insert** (chapter), **→ Notes**, or **→ Inspiration** (Continue only).
  4. **API Key Status Pill**: Shows whether the active provider has a key saved in Keychain, with a one-click **Open Settings (⌘,)** button.

---

## 3. Editor Cursor, Selection & Safe Switching (F4, F5, F8, C3, C4, C7)

### Cursor & Selection Tracking (`TextKit`)
- `ChapterTextView` tracks both:
  - `cursorOffset: Int` (UTF-16 `selectedRange.location` in `NSTextView`, clamped safely to `0...nsString.length`)
  - `selectionRange: NSRange?` (non-empty `selectedRange` when `length > 0`)
- When SwiftUI updates `chapterBody` programmatically (e.g., on Insert or Replace), `updateNSView` updates `tv.string` **only if changed** and restores/adjusts the cursor cleanly to the end of the inserted/replaced span without jumping to EOF or losing scroll position.

### Continue Semantics (F4)
- Captures the live `cursorOffset` at request time (`capturedCursorOffset`).
- `PromptAssembler` splits `chapterBody` at `capturedCursorOffset` and inserts `<<<CURSOR>>>` **at that exact position** (never blindly appending to the end of the file unless the cursor is actually at the end).
- When the user clicks **Insert** (or right-clicks / uses the floating selection action bar on a partial snippet of the Continue draft):
  - Inserts the accepted text into `chapterBody` at `capturedCursorOffset` (with smart paragraph spacing only if needed, or exact cursor insertion) and advances the cursor to the end of the newly inserted text!
  - If the user moved the cursor or edited the chapter after generating, a subtle indicator notes the insertion target (`Inserting at cursor (line X)`), and uses the live cursor if valid or clamped safely.

### Suggest Semantics (F5)
- Requires a non-empty `selectionRange` in the active chapter.
- Captures `(range: NSRange, text: String, above: String, below: String)` using exact `NSRange` bounds (so duplicate phrases elsewhere in the chapter never confuse `ParagraphContext`).
- In the **Suggest** tab:
  - Displays a compact **Target Passage Card** showing the selected text (truncated preview with line info) and expandable `Above` / `Below` context preview.
  - Displays the generated result clearly framed as an **Alternative / Revision Proposal**.
  - **Destinations (F6 / C5)**:
    - Whole result: **Replace Selection** (replaces exact captured `range` if still matching, or current selection with confirmation if text drifted), **Insert After Selection**, **→ Notes**.
    - Partial selection in draft: **Replace Selection**, **Insert After Selection**, **→ Notes**.
    - **NO `→ Inspiration`** anywhere in Suggest mode (disabled/omitted for both whole-result buttons and partial-selection menu/bar).

### Safe Switching & Save Lifecycle (F8, C7)
- A single `DocumentSaveState` tracks the currently open document (`activeDocument: OpenDocument?` — either `.chapter(Chapter)` or `.auxiliaryFile(URL, ProjectArea)`):
  - `isDirty: Bool`
  - `saveStatus: SaveStatus` (`.idle`, `.saving`, `.saved(Date)`, `.failed(String)`)
- Every transition:
  - Switching chapter → chapter
  - Switching chapter ↔ auxiliary file
  - Switching auxiliary file ↔ auxiliary file
  - Opening a new project folder
  - App termination / window close (`NSApplication.willTerminateNotification` / scene phase)
  flushes any dirty `activeDocument` synchronously to disk **before** loading the next document.
- If a write fails, `saveStatus` transitions to `.failed(message)`, surfaces a non-silent inline error banner with **Retry Save**, and **aborts** switching away unless the user explicitly chooses to discard unsaved changes.

---

## 4. Cowriter Studio Detail (F2, D8–D15, P3, P4)

### Vertically Stacked Tabs (F2, C8)
Top of right pane:
```
+------------------------------------------+
| [▶ Continue ]  Write from cursor         |
| [✦ Suggest  ]  Alternatives for selection|
+------------------------------------------+
```
Clicking either stacked tab row switches the active mode (`coworkerTab = .continue | .suggest`). The selected tab owns the scroll/content area below.

### Shared Steering Section (Collapsible/Compact)
- `Guide` (how to write: tone, pacing, focus)
- `Plan` (what happens next: beat)
- `Ideas` (optional seeds)
- `Pin to Scene` button (writes `scene/<chapter-slug>.scene.md`, with saved confirmation) + `Clear` button.

### Action & Inspection Bar
- Primary CTA: **Continue from Cursor** (in Continue tab) or **Suggest for Selection** (in Suggest tab, disabled with hint if no text is highlighted).
- Secondary button: **Preview Prompt** (P4) — opens a sheet showing assembled `system` and `user` messages, active Lorebook entries matched, and estimated token count (`~N tokens`).
- While generating: inline progress indicator + **Cancel** button.

### Draft Result Card & Attempts (D13, D14, D15, P3)
- Header: `Attempt X of Y` with `<` `>` stepper + **Regenerate** button.
- Optional **Thinking (`<thinking>`) Disclosure**: If the model emitted `<thinking>`/`<think>` CoT tags, display a collapsed `"Show model thinking"` toggle above the prose; the draft text view itself shows **stripped prose only** (D13).
- **DraftTextView**:
  - Supports right-click context menu **AND** a compact **Floating/Inline Selection Action Bar** (P3) that appears whenever text is selected inside the draft!
  - Selection actions match the current tab's destination rules (Continue: `Insert Selection`, `Selection → Notes`, `Selection → Inspiration`; Suggest: `Replace with Selection`, `Insert After`, `Selection → Notes`).
- **Whole-Result Action Bar** (below draft):
  - Continue tab: `Insert at Cursor` (primary), `→ Notes`, `→ Inspiration`.
  - Suggest tab: `Replace Selection` (primary), `Insert After`, `→ Notes`.
- **Follow-up Steer Bar**:
  - Text field (`e.g. "shorter", "more tension", "keep dialogue crisp"`) + **Steer & Regenerate**.
  - Displays active session steers as removable chips (token-bounded, max recent steers kept).

---

## 5. Memory Chart & Reviewed Updates (G10, D12, F7, C6, P2)

Opening **Memory Chart** (`⌘M` or sidebar `memory/chart.md`):
- **Edit Mode**: Monospaced markdown editor for `memory/chart.md` with live Save status + `Save`.
- **Propose Update from Chapter**:
  - Calls AI (`PromptAssembler.memoryRegen`) with current `memory/chart.md` + current chapter excerpt to propose an updated chart.
  - **Never overwrites `memory/chart.md` automatically.**
  - Transitions the Memory sheet into **Review Proposed Changes** mode:
    - Shows structured row-level diff parsed from the markdown table (`+ Added`, `~ Modified`, `- Removed`, `= Unchanged`) AND an expandable raw markdown comparison.
    - Offers **Apply Proposed Update** (writes to `memory/chart.md` with save verification) and **Discard Proposal**.
