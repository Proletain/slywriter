# slywriter — Update Plan (Outstanding Work)

> Version: **v8 (2026-11-30)** · Scope: **only work that is still outstanding**. Features already shipped have been removed from this document.
> No source files were modified; this document is the only artifact.
> Related: `docs/GOALS_AND_DEMANDS.md`, `docs/UI_SPEC.md`.
> Changelog: §8.

---

## 0. Outstanding Work

| # | Area | Current state | Required change |
|---|---|---|---|
| 1 | Open safety & error visibility | `NovelProject.open` scaffolds (writes) the chosen folder; failures surface only inside the Cowriter panel; ⌘O is unbound | §1 |
| 2 | Library root | `NovelLibrary.defaultRoot` is `~/Documents`, not `~/Documents/SlywriterNovels` | §2 |
| 3 | Novel title & rename | Title is read from `project.json`, not the folder name; no novel-level rename | §2 |
| 4 | Chat tab | Only Continue and Suggest exist | §3 |
| 5 | Memory table editor | Raw-markdown `TextEditor` only | §4 |
| 6 | Draft result actions | Two duplicated action sets: a whole-draft row and a selection bar | One scope-aware row; selection wins when present | §5 |

### 0.1 Decisions still in force

| ID | Decision |
|---|---|
| **D-06** | Library root is `~/Documents/SlywriterNovels`, one folder per novel. **The folder name is the title.** |
| **D-07** | Renaming a novel renames its folder, reloads the project, and restores the active chapter and cursor offset. |
| **D-08** | A third tab, **Chat**, sits beside Continue and Suggest: three equal buttons in one row, descriptions only on hover. Chats persist per project, resume the last session, and a draggable slider caps only the manuscript excerpt. |
| **D-09** | The memory chart gets a simple **table editor** over the existing markdown table; unparseable charts fall back to raw markdown. Markdown remains the storage format. |
| **D-10** | Draft actions collapse to **one scope-aware row**: no selection → the whole draft; a selection → only that selection. |

> Decision IDs D-01…D-05 belonged to work that is now shipped and are intentionally omitted.

---

## 1. Prerequisites (blocking)

### 1.1 Opening must not write
`NovelProject.open` (`Core/NovelProject.swift:7-10`) calls `ProjectBootstrap.ensureLayout`, which creates directories, `project.json`, and default prompt files inside whatever folder the user selects. Split the API:

- `NovelProject.load(root)` — read-only; used by `WorkspaceStore.open`.
- `NovelProject.create(root:title:)` — scaffolds; used by New Novel and Import only.
- Import may scaffold, but only after the user confirms.

### 1.2 Surface errors outside the Cowriter panel
`actionFeedback` is rendered only at `CowriterPanel.swift:339`, which exists only when a project and a chapter are open. Every `showFeedback` from `open()`, rename, trash, or duplicate is therefore invisible on the home screen. Add a root-level alert/banner (in `RootView`, mirrored in `HomeView`) and use it for all file-operation failures.

### 1.3 Restore ⌘O
`CommandGroup(replacing: .newItem)` (`SlyWriterApp.swift:16`) removes the system **Open…** item together with New. Add an explicit `Open Folder…` command with `⌘O` (keep `⇧⌘O` as the alias) so the standard shortcut works.

### 1.4 Stop swallowing listing errors
`ChapterIndex.list` (`Core/Chapter.swift:127`) and `NovelLibrary.scan` (`Core/NovelLibrary.swift:51`) both use `try?` and return an empty result. A permission failure then looks like an empty novel. Return an error (or throw) and let the UI say "couldn't read this folder" instead of showing zero chapters.

---

## 2. Library Root and Novel Rename (D-06 / D-07)

### 2.1 Current state
- `NovelLibrary.defaultRoot` returns the user's Documents directory, so the library root is `~/Documents` itself.
- `isNovelFolder` accepts a folder with `project.json` or `chapters/`.
- Titles come from `project.json` (`NovelLibrary.readTitle`); the folder name is used only as a fallback.
- Home cards offer only **Open** and **Reveal in Finder**; there is no novel-level rename.
- On this machine the existing novel currently sits directly in `~/Documents` (`chapters/`, `notes/`, `prompts/`, `project.json` at the top level).

### 2.2 Target layout

```
~/Documents/SlywriterNovels/              library root (default)
  └─ 男娘风华录/                          ← folder name = novel title
     ├─ project.json                       folder marker only
     ├─ chapters/ notes/ inspiration/ memory/
     ├─ worldbook/ prompts/ scene/ style/
     └─ chat/                              saved conversations (§3)
```

- Default root becomes `~/Documents/SlywriterNovels`; create it on first launch. Keep the existing `@AppStorage("slywriter.libraryRoot")` override.
- `isNovelFolder` keeps accepting a folder with `project.json` or `chapters/`.
- New Novel creates `<root>/<sanitized title>/` via `NovelLibrary.uniqueFolder`.
- `~/Documents` is TCC-protected and the app is ad-hoc signed (`codesign -dv` shows `Signature=adhoc`), so a permission prompt can reappear after each rebuild. Every denial must be visible, never silent.

### 2.3 Title rules
- **The folder name is the only title.** There is no separate title record anywhere: the library, window title, navigator header, home cards, and import sheet all use `root.lastPathComponent`.
- `NovelLibrary.readTitle` is removed from the display path; `scan` uses the folder name directly. `project.json` remains only as a folder marker for `isNovelFolder` and as a home for possible future metadata; its `title` field is not read.
- Existing projects whose stored title differs from the folder name will display the folder name. That is intended; no migration is performed.
- Sanitization applies only to names created or renamed in-app: reject `/ : \0`, trim spaces and dots, forbid `.` / `..`, max 100 characters; an empty name falls back to the current one.

### 2.4 Novel rename flow
Entry points: the home card context menu and the navigator header title.

1. Sheet prefilled with the current folder name; live validation.
2. `cancelAI()`; `flushAllPendingSaves()`; abort with a visible alert on failure.
3. Target = `libraryRoot/<sanitized name>`; case-insensitive collision check → error or auto-suffix ` 2`.
4. Case-only change → two-hop move via `<name>.tmp` (APFS is case-insensitive).
5. `FileManager.moveItem(oldRoot → newRoot)`.
6. `await open(newRoot)` — full reload.
7. Restore the previous `activeDocument` (relative path) and `cursorOffset`; update recents.

- Failure at any step → roll back the move and surface the error; never leave a half-moved project.
- Rename moves the folder and nothing else; it performs no title write-back of any kind.
- Why reload: `project.root`, `activeDocument`, `currentChapter`, `chapters[].url`, `areaFiles[].url`, and `chapterMetrics` keys are all absolute paths tied to the old root. Reloading rebuilds them from disk instead of patching dozens of references.
- `applyOpenedProject` currently resets to the first chapter; the restore step must run after it.

### 2.5 Adopting the existing project
The current manuscript lives at `~/Documents` root, which is no longer inside the default library. Add an explicit **Import into Library** action for folders opened outside the root:

- Ask Move vs Copy (default Copy).
- Move/copy `chapters/ notes/ inspiration/ memory/ worldbook/ prompts/ scene/ style/` plus `project.json`.
- Target `NovelLibrary.uniqueFolder(named: <current folder name>)`, then open the copy.
- The imported folder keeps its own name as the title; rename afterwards if the name is awkward.
- Never auto-move on launch.

---

## 3. Third Cowriter Tab: Chat (D-08)

### 3.1 Tabs
Continue / Suggest / Chat as three equal-width buttons in one row, icon + label only. The current subtitles become `.help()` tooltips and accessibility labels. Remove the vertical stack layout.

### 3.2 Semantics
- Free-form conversation, not a draft. System prompt reuses the existing stack (prompts, matched lorebook, memory chart, style, steering) plus a new `prompts/presets/chat.md`; then the chat turns.
- Assistant replies are insertable: hover/context menu on a bubble → Copy, Insert at Cursor, → Notes, → Inspiration. A selection inside a bubble can be cherry-picked like a draft.
- No streaming in v1 (`CompletionClient` is one-shot). Cancel reuses `cancelAI()`. Streaming is P2.
- History sent to the model is trimmed by whole turns (default ~12k characters); the system prompt is never dropped. The full log stays on disk.

### 3.3 Persistence
- New project area `chat/`, one JSON per session:
  `chat/<yyyyMMdd-HHmmss>.json` → `{id, title, createdAt, updatedAt, messages:[{role, content, ts}]}`
- Opening the Chat tab resumes the most recently updated session.
- History menu: session list (title + date), New Chat, Delete.
- `chat/` is a log, not an editable story area: keep it out of the sidebar's Story Files, or show a read-only "Chats" section.

### 3.4 Chapter-context slider
- Draggable slider at the bottom of the Chat pane: 0–20,000 characters, default 4,000.
- Caps only the manuscript excerpt sent with chat requests. Prompts, memory chart, worldbook, style, and steering are always included in full.
- Excerpt = up to N characters of chapter text **before the cursor** (chapter start if the cursor is at 0).
- Value persists per project (in `project.json` or an `@AppStorage` key derived from the root path).
- Continue and Suggest are unaffected.

### 3.5 Defaults chosen (change if wrong)
1. Replies are insertable via the bubble menu.
2. Slider means "last N characters before the cursor".
3. Session title derives from the first user message, truncated; renameable in the history menu.
4. Streaming is P2.

---

## 4. Memory Chart: Simple Table Editor (D-09)

### 4.1 Current state
`memory/chart.md` is edited as raw markdown in a `TextEditor` (`MemoryEditor.swift:49-84`). AI updates are row-diffed by `MemoryDiff` (rows keyed by the first column). Template columns: `id | type | subject | fact | chapter | status`.

### 4.2 Approach
- **Keep markdown as the storage format**: prompts inject the file verbatim and `MemoryDiff` parses rows, so switching to paragraphs would touch the whole pipeline.
- Parse GitHub-style tables into `MemoryTable { heading, header, rows, trailing }`; preserve YAML front matter and non-table prose verbatim.
- New **Table** mode in the memory sheet: editable grid (custom layout; SwiftUI `Table` is not suited to inline editing). Tab moves right, Return commits, +/− row, add/remove column; row drag-reorder is P2.
- Toggle **Table | Markdown**; edits serialize back on Save (`|` escaped as `\|`, columns padded).
- **Fallback**: if the file has no well-formed table (prose, malformed pipes, multi-line cells), show a notice and stay in Markdown mode — the "use paragraph text instead" escape hatch; the file still injects verbatim.
- Applying an AI proposal re-parses and refreshes the grid.

### 4.3 Why not SwiftUI `Table`
`Table` is built for read-mostly collections; per-cell text editing needs custom cell views and has focus quirks. A `ScrollView` + aligned `TextField` grid is simpler and fully controllable.

---

## 5. Draft Result Actions: One Scope-Aware Row (D-10)

### 5.1 Current state
`CowriterPanel` renders two action sets for the same draft:
- `wholeResultButtons(prose:)` — a row under the draft that applies to the entire block.
- `selectionActionBar(snippet:)` — a second bar that appears when part of the draft is selected.
- The draft's right-click menu (`DraftTextView`) exposes the same actions again.

So every action exists in two "sizes", the user has to decide which row to click, and the second bar appears and disappears while selecting.

### 5.2 Target
Exactly one action row under the draft, with scope decided by the draft selection:

| Tab | Buttons |
|---|---|
| Continue | **Insert** · **→ Notes** · **→ Inspiration** |
| Suggest | **Replace** · **Insert After** · **→ Notes** |

- **No selection in the draft** → the action applies to the **whole draft**.
- **Non-empty selection** → the action applies to **only that selection**.
- Remove `selectionActionBar` and the duplicate whole-result row; keep a single bar.
- Keep short labels. A scope chip beside the row states the current target, e.g. `Applies to selection · 23 字` or `Applies to whole draft`; `.help()` explains the rule.
- The right-click menu stays as a shortcut but follows the same rule (no separate "selection" menu).
- After an action is applied, clear the draft selection.

### 5.3 Edge cases
- Selection equals the whole draft → identical result; treat as whole.
- Whitespace-only selection → treat as no selection.
- Multi-paragraph selections are allowed; trim leading/trailing newlines as `ParagraphContext.insert` already does.
- Disable the row when the draft is empty or the app is busy.
- **Replace / Insert After** still target the chapter's captured selection; if the chapter selection is gone, fall back to insert-at-cursor and say so in the tooltip.

---

## 6. Order and Estimates

**Prerequisites → library root → novel rename → Chat → memory editor → draft action row.**

| Priority | Task | Estimate |
|---|---|---|
| **P0** | §1 prerequisites: read-only open, global errors, ⌘O, listing errors | 2–3 h |
| **P0** | §2.2 root `SlywriterNovels` + folder-name titles | 2–3 h |
| **P0** | §2.4–2.5 novel rename with reload and cursor restore; import existing project | 3–4 h |
| **P1** | §5 single scope-aware action row | 2–3 h |
| **P1** | §3 Chat: three tabs, session store, resume/new, slider | 8–10 h |
| **P1** | §4 memory table editor + Markdown fallback | 6–8 h |
| **P2** | Streaming chat, chat search/rename, table row reorder, chat export | 4–6 h |

P0 ≈ 1 day; P0 + P1 ≈ 2.5 days.

---

## 7. Acceptance Checklist (outstanding work only)

**Prerequisites**
- [ ] Opening a folder writes nothing into it
- [ ] A failed open shows a clear alert on the home screen
- [ ] ⌘O opens the folder panel; ⇧⌘O still works
- [ ] A permission error reads as an error, not as "0 chapters"

**Library & title**
- [ ] First launch creates `~/Documents/SlywriterNovels`
- [ ] New Novel creates `<root>/<title>/` with the standard folders
- [ ] Home cards, window title, and navigator header all show the folder name
- [ ] A folder outside the root can be imported (copy or move) into the library
- [ ] A project with a legacy stored title displays its folder name instead

**Rename**
- [ ] Renaming from the home card moves the folder and reopens the project
- [ ] After rename, the same chapter and cursor offset are restored
- [ ] Case-only rename works; collision is rejected with a clear error
- [ ] A failed move leaves the project at its old path and shows an error
- [ ] Rename touches only the folder name, never file contents

**Draft actions**
- [ ] Exactly one action row under a draft; no second selection bar
- [ ] With no draft selection, Insert / Replace applies to the whole draft
- [ ] With a draft selection, only that selection is inserted or replaced
- [ ] A scope chip or tooltip states whether the action targets the selection or the whole draft
- [ ] The right-click menu produces the same result as the row
- [ ] Applying an action clears the draft selection

**Chat**
- [ ] Three tabs in one row, equal width; descriptions only on hover
- [ ] Messages persist under `chat/`; relaunch resumes the last session
- [ ] New Chat starts empty; the history menu lists and reopens sessions
- [ ] The slider changes only the manuscript excerpt; memory chart and worldbook stay full
- [ ] Slider value survives relaunch; Continue/Suggest ignore it
- [ ] A reply can be inserted at the cursor / sent to Notes / sent to Inspiration
- [ ] Cancel stops an in-flight reply without corrupting the session

**Memory**
- [ ] Table mode renders the chart and edits persist
- [ ] Add/remove row and column work; `|` is escaped correctly
- [ ] A prose or malformed chart falls back to Markdown mode with a notice
- [ ] An AI proposal can still be reviewed and applied; the grid refreshes

---

## 8. Changelog

| Version | Date | Content |
|---|---|---|
| v1 | 2026-11-29 | Read-only audit: shortcuts, sidebar, Steering, word count, sidebar width |
| v2 | 2026-11-29 | Adopted D-01…D-05 |
| v3 | 2026-11-29 | English rewrite; dual-standard word count; prior-art references |
| v4 | 2026-11-30 | Added D-06…D-09: library root, project rename, Chat tab, memory table editor |
| v5 | 2026-11-30 | Removed shipped features; kept only outstanding work |
| v6 | 2026-11-30 | Folder name is the sole title; rename/import/checklist adjusted; rename estimate lowered |
| v7 | 2026-11-30 | Verified against `Sources/`: no separate title storage exists; rename performs no title write-back |
| v8 | 2026-11-30 | Added §5 / D-10: draft actions collapse to one scope-aware row (selection if present, otherwise whole draft); duplicate selection bar removed |
