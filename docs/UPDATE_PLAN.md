# slywriter — Update Plan: Interface Languages

> Version: **v30 (2026-12-04)** · Scope: localization of the interface plus a per-novel content language for chapter naming.
> Current state: **no localization infrastructure exists.** All UI strings are hardcoded English (`Text`/`Button`/`Label` literals: ~235 call sites, plus alerts, errors, and AppKit panel strings). `Package.swift` declares no resources and no `defaultLocalization`. Chapter generation is hardcoded to `chapter N.md`; only the parser knows `第N章`.
> Changelog: §9.

---

## 0. Target

| Item | Decision |
|---|---|
| Interface languages | **English (base), 简体中文, 繁體中文, Deutsch** |
| Initial language | Follows the macOS system language on first launch |
| User override | Settings ▸ General ▸ Language: **System / English / 简体中文 / 繁體中文 / Deutsch** |
| Applying a change | Takes effect after relaunch (macOS does not re-localize a running app reliably) |
| New chapter naming | Follows the **novel's content language**, not the UI language |
| Content language default | The current UI language when a novel is created |
| Ask on create | Setting: *Ask for content language when creating a novel* (default **on**) |
| Existing novels | Untouched; content language inferred from existing filenames on first use |
| Chapter list | Shows the localized chapter label **plus the chapter name**, not just the raw filename |
| Info hints | Dismissible with one click; the dismissal is persisted per hint and never reappears |
| Settings storage | Non-secret settings live in **`UserDefaults`**; `secrets.json` holds API keys (plus the shipped provider-visibility flag) |
| Localization coverage | 94 keys per language, but ~171 UI literals still hardcoded English | Every user-facing string goes through `L10n` |
| Hints & story files | `ProjectArea.title/roleDescription`, banner copy, and default file headings are English-only | Localize the UI text; localize human-readable template content by content language; keep machine-readable parts canonical |

---

## 1. Localization Architecture

### 1.1 Resource layout
- Add to `Package.swift`:
  - `defaultLocalization: "en"`
  - `resources: [.process("Resources")]` on the `SlyWriter` target
- Resources:
  ```
  Sources/SlyWriter/Resources/
    en.lproj/Localizable.strings
    zh-Hans.lproj/Localizable.strings
    zh-HK.lproj/Localizable.strings
    de.lproj/Localizable.strings
  ```
- Use classic `.strings` rather than a String Catalog: SwiftPM reliably compiles `.strings` resources; `.xcstrings` support depends on the Xcode/SwiftPM version and would make `make run` fragile.
- Keys: **stable dotted keys** (`home.newNovel`, `chat.send`, `settings.language`) rather than English source strings. Stable keys survive copy edits and avoid duplicate-key ambiguity; the extraction is mechanical anyway because every call site changes once.
- Dynamic strings use positional format specifiers (`%1$@`, `%2$d`) so German word order can differ.

### 1.2 Language resolution
```swift
enum AppLanguage: String, CaseIterable {
    case system, en, zhHans = "zh-Hans", zhHK = "zh-HK", de
}
```
- Stored in `@AppStorage("slywriter.ui.language")`, default `.system`.
- Resolution order: explicit override → `Locale.preferredLanguages` mapping → `en`.
- Mapping:
  - `zh-HK` → Traditional (the only Traditional bundle); `zh-Hant`, `zh-TW`, and `zh-MO` are also routed to the same `zh-HK` bundle
  - `zh-Hans`, `zh-CN`, `zh-SG`, `zh` → Simplified
  - `de-*` → German
  - everything else → English
- Traditional Chinese is **translated separately**, not machine-converted from Simplified: wording and punctuation differ (`「」` vs `“”`, `裡` vs `里`, `著` vs `着`).
- The resolved language is also written into `AppleLanguages`-style lookups only for diagnostics; do not mutate system preferences.

### 1.3 Applying a language change
- macOS resolves an app's localization at launch from the bundle; changing it mid-run is unreliable (AppKit menus, `NSAlert`, `NSOpenPanel` prompts won't refresh).
- v1: changing the language writes the override and shows **“Restart to apply”** with a **Restart Now** button (`NSApp.relaunch` after `terminate`).
- SwiftUI-only live switching (re-resolving `LocalizedStringKey` against a chosen `Bundle`) is a possible follow-up, but it would still leave menus and AppKit strings stale, so it is **out of scope**.

### 1.4 Shipping the resource bundle
- SwiftPM builds resources into `SlyWriter_SlyWriter.bundle` (or `SlyWriter_SlyWriter.resources`). The manual `.app` script currently copies only the binary and `Info.plist`.
- `scripts/build-app.sh` must copy the resource bundle into `dist/SlyWriter.app/Contents/Resources/`; otherwise `Bundle.module` crashes or silently falls back to English at runtime.
- `Support/Info.plist` additions:
  - `CFBundleDevelopmentRegion = en`
  - `CFBundleLocalizations = [en, zh-Hans, zh-HK, de]`
  - `CFBundleAllowMixedLocalizations = true` so system-provided menu items pick the right language.

---

## 2. Interface Coverage

### 2.1 Inventory
- ~109 `Text("…")`, ~81 `Button("…")`, ~45 `Label("…")` literals, plus:
  - `CommandMenu` / `Button` labels in `SlyWriterApp.commands`
  - `NSAlert` titles/messages (`NovelProjectError`, save failures, import errors)
  - `NSOpenPanel` `prompt` / `message` strings
  - `Picker`, `Toggle`, `SecureField`, placeholders, `.help()` tooltips, accessibility labels
  - empty states, banners, toasts, stepper labels, chip labels
- Group keys by surface: `app.*`, `home.*`, `sidebar.*`, `editor.*`, `cowriter.*`, `chat.*`, `memory.*`, `settings.*`, `error.*`, `common.*`.

### 2.2 Dynamic and plural strings
- Use format keys for interpolation (`"cowriter.attempt" = "Attempt %1$d of %2$d";`).
- English and German need plural variations (`1 word` / `2 words`, `1 Zeichen` / `2 Zeichen`); Chinese uses no plural. Keep a `.stringsdict` only if plural rules become necessary; for the handful of counters, three explicit keys are acceptable.
- Counters that already compose text at runtime (`TextMetrics.display`, `badgeText`) must switch to localized formats:
  - units: `字` / `characters` / `Zeichen`, `words` / `Wörter`
  - token badge: `~%1$@ / %2$@ tokens`

### 2.3 Dates, numbers, separators
- Use `Locale.current` (which follows the in-app language once the app relaunches) for `DateFormatter` / `NumberFormatter`; the current `TextMetrics` number formatter already uses the system locale.
- Relative dates ("3 days ago") move to `RelativeDateTimeFormatter`.

### 2.4 Not localized (deliberate)
- AI prompt templates under `prompts/` stay English — they are model instructions, and translating them would silently change generation quality.
- API error bodies from providers.
- User content (chapter titles, notes, memory chart).
- Log messages.

---

## 3. Content Language and Chapter Naming

### 3.1 Per-novel language
- `project.json` gains an optional field:
  ```json
  { "contentLanguage": "zh-Hans" }
  ```
- Read precedence: `project.json` → inference from existing chapter filenames → UI language.
- Changing it later affects **new chapters only**; existing filenames are never renamed automatically.
- Inference:
  - any `第…章` file → `zh-Hans` (or `zh-HK` if Traditional-specific characters appear)
  - any `Kapitel …` file → `de`
  - any `chapter …` file → `en`
  - empty `chapters/` → UI language at creation

### 3.2 Naming patterns

| Content language | New chapter file | Heading inside the file | Display label |
|---|---|---|---|
| `en` | `chapter 3.md` | `# Chapter 3` | Chapter |
| `zh-Hans` | `第3章.md` | `# 第3章` | 章 |
| `zh-HK` | `第3章.md` | `# 第3章` | 章 |
| `de` | `Kapitel 3.md` | `# Kapitel 3` | Kapitel |

- Use Arabic numerals in generated names (`第3章`, not `第三章`) — the parser accepts both, but Arabic keeps sorting predictable.
- First chapter on create follows the same table (`chapter 1.md` / `第1章.md` / `Kapitel 1.md`).

### 3.3 Parser and generator changes
- `ChapterIndex.regexes` adds `(?i)kapitel\s*(\d+)`.
- New `ChapterNaming` helper owns the table above and is the only place that formats a chapter filename.
- Replace the hardcoded sites:
  - `ChapterIndex.nextChapterURL` (`chapters/chapter \(n).md`)
  - `WorkspaceStore` new-chapter candidate (line ~1135)
  - `NovelProject.create` first chapter
  - `ProjectBootstrap` first chapter and `scene/chapter 1.scene.md`
- The scene-file slug derives from the chapter filename, so it follows automatically.
- Header/stepper labels (“Chapter”, “Ln/Col”, “Attempt”) come from the localization catalog, not from the content language.

---

## 4. Settings and New-Novel UX

### 4.1 Settings ▸ General
- **Language**: picker — *System (follow macOS)*, English, 简体中文, 繁體中文, Deutsch.
  - Below it: “Takes effect after relaunch.” + **Restart Now** when the resolved language differs from the running one.
- **New novels**: toggle *Ask for content language when creating a novel* (default **on**), plus a default content language picker used when the toggle is off (defaults to the UI language).
- Every choice on this pane is stored in `UserDefaults` (`@AppStorage`), consistent with the other app settings.

### 4.2 New Novel dialog
- When *Ask…* is on: title field + **Content language** picker (default = current UI language) + *Include sample chapter* toggle.
- When off: the dialog is unchanged except the chapter is created in the default content language.
- The sample novel’s chapter is created in the chosen content language too.

### 4.3 Existing novels
- Open a novel without `contentLanguage` and with no chapters: use the UI language and write the field on first chapter creation.
- Open a novel with English chapters while the UI is German: inference keeps `en`; new chapters stay `chapter N.md`. No silent conversion.
- Optional (P2): a per-novel “Content language” row in project settings.

---

## 5. Compatibility and Migration

- `project.json` remains backward compatible; unknown fields are preserved by the current decoder only if modeled — add `contentLanguage` with `decodeIfPresent`.
- Existing chapter regexes already accept `chapter N`, `第N章`, `ch.n`, and leading digits; adding `Kapitel` is additive.
- A user switching UI language does **not** change existing chapter names or content language.
- A user switching content language does **not** rename existing chapters.
- If a novel is renamed by the folder-rename flow, chapter filenames and `contentLanguage` are untouched.

---

## 6. Risks

| Risk | Mitigation |
|---|---|
| Missing `SlyWriter_SlyWriter.bundle` in the `.app` | Copy it in `build-app.sh`; add a smoke test that launches from `dist/` and checks a Chinese label |
| ~300 strings × 3 translations drift | Keep one `Localizable.strings` per language in sync; add a lint test asserting identical key sets |
| German text expands ~30 % | Avoid fixed-width labels; rely on SwiftUI layout; check Settings and Chat composer at min width |
| Runtime switch confusion | Explicit “Restart to apply”; never silently half-localize |
| Traditional vs Simplified quality | Separate translation pass; do not auto-convert |
| Format strings with wrong argument order | Positional specifiers everywhere (`%1$@`), lint for `%@` without index |
| `NSAlert`/`NSOpenPanel` strings missed | Grep for `NSAlert`, `prompt =`, `message =` during extraction; keep a checklist |

---

## 7. Order and Estimates

| Phase | Work | Estimate |
|---|---|---|
| **1** | Package resources, `AppLanguage`, resolution, Settings picker + restart flow, `build-app.sh` bundle copy, `Info.plist` keys | 4–5 h |
| **2** | Extract ~300 strings into keys; English catalog; migrate call sites | 4–6 h |
| **3** | Translate zh-Hans, zh-HK, de; review punctuation and length | 6–8 h |
| **4** | `ChapterNaming`, `project.json` content language, inference, regex, first-chapter scaffolding | 3–5 h |
| **5** | New Novel dialog language picker + ask toggle + default setting | 2–3 h |
| **6** | Tests: language mapping, key parity, naming per language, inference; packaging smoke test | 2–3 h |
| **7** | Chapter display helper + list rows + dismissible hints with persistence | 2–3 h |
| **8** | Home “Move to Trash…” + confirmation + recents cleanup | 1–2 h |
| **9** | Localization coverage completion: extract ~171 literals, translate, lint + review | 15–20 h |
| **10** | Memory chart opens in the table editor by default; raw Markdown secondary | 2–3 h |
| **11** | Hints + Story Files localization (UI labels, role descriptions, default file headings) | 4–6 h |

Total ≈ 21–30 h.

---

## 8. Acceptance

**Language selection**
- [ ] First launch follows the macOS language (en / zh-Hans / zh-HK / de)
- [ ] Settings offers System + the four languages; the choice persists
- [ ] Changing the language prompts a relaunch and the new language is complete afterwards (no mixed English)
- [ ] AppKit strings (open panel, alerts, menus) match the chosen language after relaunch
- [ ] `System` reverts to the macOS language

**Coverage**
- [ ] No hardcoded English remains in user-facing SwiftUI/AppKit strings
- [ ] Key sets are identical across the four `.strings` files
- [ ] Plurals and units read naturally in English and German; Chinese uses no plural
- [ ] Dates and numbers use the active locale
- [ ] Dynamic strings use positional format specifiers

**Chapter naming**
- [ ] New chapter in an English novel → `chapter N.md`, `# Chapter N`
- [ ] New chapter in a Simplified Chinese novel → `第N章.md`, `# 第N章`
- [ ] New chapter in a Traditional Chinese (zh-HK) novel → `第N章.md`
- [ ] New chapter in a German novel → `Kapitel N.md`, `# Kapitel N`
- [ ] First chapter on create follows the same rule
- [ ] `Kapitel N` files are listed and sorted correctly
- [ ] Existing novels keep their naming; inference picks the right language
- [ ] Switching content language affects new chapters only

**New Novel**
- [ ] With *Ask…* on, the dialog shows a content-language picker defaulting to the UI language
- [ ] With it off, no picker appears and the default language is used
- [ ] The sample novel respects the chosen content language

**Packaging**
- [ ] `make run` produces an `.app` whose resources include the localization bundle
- [ ] A clean machine without the repo still opens the localized app (no `Bundle.module` crash)

**Chapter list & hints**
- [ ] Sidebar rows show `第1章 · 晨雾` / `Chapter 1 · 晨雾` / `Kapitel 1 · 晨雾`; empty names show only the label
- [ ] Unnumbered chapters (`序章`) show the name only
- [ ] The chapter label follows the UI language; the name is content and is never translated
- [ ] Clicking a hint's close button hides it immediately and it stays hidden after relaunch
- [ ] Hints dismiss independently; “Restore dismissed hints” brings them back
- [ ] No environment variable is used for dismissal state

---

**Home trash**
- [ ] Right-clicking a novel card offers `Move to Trash…`
- [ ] A confirmation alert names the novel, shows the folder, and defaults to Cancel
- [ ] Cancel leaves the folder and the card untouched
- [ ] Confirm moves the whole folder to the **system Trash** via `NSWorkspace.recycle`; Finder's Put Back restores it
- [ ] Trashing the currently open novel flushes saves, closes the project, then recycles the folder
- [ ] A failed save aborts the trash and shows an error
- [ ] The recent-opened entry is removed; the app keeps no separate trash copy

**Localization coverage**
- [ ] Every UI string goes through `L10n`; the lint test fails on new literals
- [ ] Four language files have identical key sets and no unused keys
- [ ] Settings, Chat, Memory, Navigator, alerts, and open panels are fully translated
- [ ] zh-HK terminology matches macOS (移至垃圾桶, 按一下, 修改建議)
- [ ] German text fits the minimum window width

**Memory table default entry**
- [ ] Selecting `memory/chart.md` opens the table editor sheet in Table mode
- [ ] Closing the sheet leaves the raw Markdown editor for the same file
- [ ] Selecting the file again reopens the sheet
- [ ] Launch restore never auto-presents the sheet
- [ ] The in-sheet Markdown tab and saving still work
- [ ] Toolbar and ⌘M still open the table editor
- [ ] The memory hint no longer shows an Open Table button
- [ ] Its copy explains that this is the raw Markdown view and how to reopen the table editor
- [ ] Hints for notes / worldbook / other areas are unchanged

**Hints & story files**
- [ ] Area names and role descriptions are localized in all four languages
- [ ] The auxiliary banner and memory raw-view copy are localized
- [ ] Default notes / inspiration / memory / style headings follow the novel's content language
- [ ] Machine headers (memory table, YAML keys) stay canonical and parse correctly
- [ ] Prompt templates stay English

## 9. Follow-up UI Fixes

### 9.1 Chapter list shows the chapter name
- The sidebar currently renders `ch.title`, the raw filename stem (`chapter 1`, `第1章`, `Kapitel 1`); when the file has no descriptive part there is nothing to read.
- Row becomes **localized label + parsed name**:
  - label from the UI language: `Chapter 1` / `第1章` / `Kapitel 1`
  - name = stem minus the numeric prefix and separators: `第1章 晨雾` → `晨雾`, `chapter 2 - 雨夜` → `雨夜`, `序章` → `序章`
  - display: `第1章 · 晨雾` on one line (truncating the name), or label above name when the sidebar is wide
  - empty name → label only; unnumbered file → name only
- Add a single `ChapterDisplay` helper (prefix, label, name) shared by the sidebar, the editor header, and the Home cards; do not re-parse in each view.
- The label follows the **UI language**; the name is **content** and never translated.

### 9.2 Dismissible info hints
- The auxiliary-file header (`EditorWorkspaceView.swift:133`, `"\(item.relativePath) — \(roleDescription)"`) is informational and currently permanent.
- Add a trailing close button; clicking it hides the hint immediately and it never returns.
- Persistence: store dismissed ids in `UserDefaults` under `slywriter.dismissedHints` (`[String]`), e.g. `auxiliary.notes`, `auxiliary.worldbook`, `chat.empty`.
- **No password prompt**: `UserDefaults` is an ordinary plist (`~/Library/Preferences/com.slywriter.app.plist`), read and written by the app without any authorization. The prompts users saw came from Keychain (`APIKeyVault`), not from preferences.
- **Environment variables cannot store this**: the app can read them but cannot write them, and they are per-process. Use `UserDefaults` (or `~/Library/Application Support/SlyWriter/secrets.json` if a single file is preferred; hints are not secrets, and rewriting that file on every dismissal is unnecessary).
- Introduce one shared `InfoBanner` view (info icon, text, optional action, trailing close) and use it for every dismissible hint so behaviour is consistent.
- Optional: Settings ▸ Advanced ▸ **Restore dismissed hints**.
- Accessibility: the close button is labelled “Dismiss hint”.

### 9.3 Home card recency (implemented)
- The card previously used `Text(date, style: .relative)` plus “ago”, which re-rendered every second and visibly ticked.
- It now uses a coarse label refreshed by `TimelineView(.periodic(from: .now, by: 60))`: `just now`, `N min ago`, `N h ago`, `yesterday`, then a date without time.
- No seconds at any stage; the strings become localization keys with §2.

### 9.4 Home right-click: Move novel to Trash
- Add `Move to Trash…` to the home card context menu, after a divider and marked destructive.
- **Confirmation before anything moves**:
  - title: `Move “<title>” to the Trash?`
  - message: the folder path plus “the whole folder — chapters, notes, memory, prompts — goes to the macOS Trash and can be restored from Finder.”
  - buttons: **Cancel** (default, Esc) and **Move to Trash** (destructive, not the default).
- If the novel is currently open: flush pending saves first; abort with a visible error if the save fails, close the project, then recycle the folder.
- The Trash is the **system Trash**, not an in-app one: `NSWorkspace.recycle` moves the folder to `~/.Trash` (or the volume's `.Trashes` for external disks). Finder's **Put Back** restores it; emptying the Trash is permanent. The app keeps no copy and no extra state beyond removing the recent entry.
- On success: remove the recent entry, refresh the library, show a feedback toast; the card disappears.
- On failure: present the error and keep the card.
- Add `NovelLibrary.removeRecent(_:)`; reuse the existing `recycleToTrash` helper (async `NSWorkspace.recycle`).
- Localization keys under `home.trash.*`.

### 9.5 Memory chart opens in the table editor
- **Current**: selecting `memory/chart.md` in the navigator loads the raw Markdown into the centre editor; the table editor is only a sheet reached from the toolbar, ⌘M, or the dismissible hint.
- **Target**: selecting `memory/chart.md` opens the table editor sheet in **Table** mode. Raw Markdown becomes the secondary entry:
  - the sheet's existing `Table | Markdown` segmented control,
  - closing the sheet leaves `chart.md` selected and shows the raw editor,
  - selecting the file again reopens the sheet.
- **Implementation**:
  - In `WorkspaceStore.selectAuxiliaryFile`, after a successful load, set `showMemorySheet = true` when the item is `memory/chart.md`. Do this **before** the `activeDocument == item` early return so a second click reopens it.
  - Do not auto-present during launch/session restore; only explicit selection should open the sheet (add a `presentTableEditor: Bool = true` parameter or an internal restore flag).
  - Guard against double presentation (`if !showMemorySheet`).
  - Keep `MemoryEditor.mode` defaulting to `.table`; a parse failure keeps the existing Markdown fallback with its notice.
  - The toolbar button, ⌘M, and menu item remain, but are no longer the only paths.
- **Hint banner**:
  - Drop the `actionTitle` / `onAction` for `.memory` — the banner no longer carries an "Open Table / Diff Editor…" button.
  - Change its copy to explain the raw view and the way back: `memory/chart.md — raw Markdown view. Select the file again to reopen the table editor.` Use a localized key (`hint.memory.rawMarkdown`) so it joins the coverage work.
  - It stays dismissible; the hints for other areas are unchanged.
- **Edge cases**: pending saves flush before the sheet opens; a missing `chart.md` falls back to the default chart; a modal sheet blocks switching files until closed.

## 10. Localization Coverage Completion

### 10.1 Current state
- Each language has **94 keys**; 86 are used and 8 are unused. Every used key is defined, so no raw key leaks — the four bundles themselves are wired correctly.
- But **~171 user-facing English literals remain** across 12 UI files:

| File | Literals |
|---|---|
| `NavigatorSidebar.swift` | 28 |
| `CowriterPanel.swift` | 25 |
| `ChatTabView.swift` | 24 |
| `MemoryEditor.swift` | 20 |
| `SettingsPane.swift` | 18 |
| `EditorWorkspaceView.swift` | 13 |
| `RootView.swift` | 11 |
| `NovelDialogs.swift` | 8 |
| `ModelSelectorViews.swift` | 8 |
| `HomeView.swift` | 7 |
| `PromptPreviewSheet.swift` | 6 |
| `TextKitViews.swift` | 3 |

- Plus **27 English `.help()` tooltips**, **8 accessibility labels**, and AppKit strings (`NSAlert` titles/messages, `NSOpenPanel` prompts, `FolderPicker` messages) that never reach `L10n`.
- Result: switching to zh-Hans / zh-HK / de produces **mixed-language screens**; Settings, Chat, Memory, and the Navigator are the worst.

### 10.2 Rule
Every user-facing string goes through `L10n.string` / `L10n.format` with a stable dotted key. No English literal may remain in:
- `Text`, `Button`, `Label`, `TextField` placeholders, `Picker` labels, `Toggle` labels
- `.help(...)`, `.accessibilityLabel(...)`
- `NSAlert` titles/messages, `NSOpenPanel.prompt` / `message`, `FolderPicker` prompts
- menu commands (`SlyWriterApp.commands`)

Keys stay namespaced by surface (`sidebar.*`, `chat.*`, …); reuse existing keys where possible. Dynamic strings use positional formats (`%1$@`), never concatenation. Remove the 8 unused keys.

### 10.3 Work items
1. Extract and replace the literals file by file, starting with the four worst (Navigator, Cowriter, Chat, Memory).
2. Sweep AppKit surfaces: `RootView` open/switch alerts, `WindowLifecycle` quit-save alert, `HomeView` import errors, `FolderPicker` prompts.
3. Localize the remaining menu item (`Actual Size`) and verify all command labels.
4. Move every `.help()` and accessibility label into keys.
5. Add the new keys to `en`, then translate into zh-Hans, zh-HK, de.
6. Add a lint test:
   - fail on `Text("…"` / `Button("…"` / `Label("…"` / `.help("…` literals containing ASCII letters
   - assert identical key sets across the four `.strings` files
   - assert no key is defined but unused
7. Manual pass per language: check truncation (German +30 %), plurals, and zh-HK wording.

### 10.4 Translation fixes to apply during the pass
zh-HK:
- `移至垃圾桶` instead of `丟到垃圾桶` (match macOS zh-HK; the file already uses 移至 in the confirmation body)
- `按一下編輯章節名稱` instead of `點選…`
- `第 %1$d 次（共 %2$d 次）` instead of `第 %1$d / %2$d 次生成`
- `修改建議` instead of `潤飾建議` (Suggest is a critique)
- `以純文字檔案寫作` instead of `純文字檔案管理`
- `書稿` instead of `書稿目錄`

zh-Hans:
- `书稿` instead of `正文目录`
- unify 新建/创建
- `第 %1$d 次（共 %2$d 次）`
- `以纯文本文件写作`

German:
- `System (macOS)` or `Systemeinstellung folgen` instead of `System (macOS folgen)`

### 10.5 Out of scope
Prompt templates, provider error bodies, user content, and logs stay untranslated.

### 10.6 Acceptance
- [ ] Lint finds zero hardcoded English UI literals
- [ ] Key sets are identical across en / zh-Hans / zh-HK / de; no unused keys
- [ ] Menus, alerts, open panels, tooltips, and accessibility labels are localized
- [ ] No screen mixes Chinese and English after switching languages
- [ ] German labels fit at the minimum window width without truncating critical text
- [ ] The zh-HK wording fixes above are applied

## 11. Hints and Story Files Localization

### 11.1 Scope
Three surfaces, all currently English-only:
1. **Story Files UI** — the `STORY FILES` header, the area names (`Notes`, `Inspiration`, `Worldbook`, `Memory`, `Prompts`, `Scene Steering`, `Style`), their role descriptions, empty states, and the “New … file” sheet.
2. **Info hints** — the banner above an auxiliary file (`EditorWorkspaceView.swift:209`), including the memory raw-view copy from §9.5.
3. **Default story files** — the human-readable content created when a novel is scaffolded or a new file is added.

### 11.2 Story Files UI
- `ProjectArea.title` and `ProjectArea.roleDescription` are hardcoded English (`Core/ProjectArea.swift:15-39`); every `Text(area.title)` and the banner use them directly.
- Replace with localized lookups keyed by the area raw value:
  - `area.notes.title`, `area.notes.role`, … for all eight areas (including chapters).
  - Keep `rawValue` and `folderName` unchanged — they are the filesystem contract.
- Localize the `STORY FILES` header, empty states, new-file sheet title/placeholder, and the memory role description.
- German role text is long; allow two lines and keep the banner wrapping rather than truncating.

### 11.3 Hints
- Build the banner message as `relativePath — L10n(role)`; the memory variant uses the new `hint.memory.rawMarkdown` copy from §9.5.
- Hint IDs stay unchanged (`auxiliary.notes`, …), so existing dismissals keep working.
- The banner remains dismissible; its text is the only explanation of the raw Markdown view, so the copy must be clear.

### 11.4 Default story files
Localize **human-readable** content by the novel's content language; keep **machine-readable** parts canonical.

| File | Localize | Keep canonical |
|---|---|---|
| `notes/suggestions.md` | `# Notes` heading → `# 笔记` / `# 筆記` / `# Notizen` | — |
| `inspiration/bank.md` | `# Inspiration (unused Continue)` | — |
| `memory/chart.md` | `# Story memory` heading | table header `id \| type \| subject \| fact \| chapter \| status`; `version` frontmatter |
| `style/examples.md` | placeholder sentence | — |
| `worldbook/*.md` | placeholder body text | YAML `keys`, `priority` |
| `scene/*.scene.md` | pinned prose (user content) | YAML `pinned_steering` |
| `prompts/**` | — | **all prompt templates stay English** (model instructions) |
| `chat/*.json` | — | schema keys |

Implementation:
- New `StoryFileTemplates` helper: `template(for: ProjectArea, contentLanguage:)` for notes / inspiration / memory / style / worldbook.
- `ProjectBootstrap.ensureLayout` and `seedFullNovel` pass `contentLanguage` into the default-file writer instead of using the static English `DefaultFiles.all`.
- `WorkspaceStore.createAuxiliaryFile` currently receives an English `initialContent` from the sidebar sheet; it should ask `StoryFileTemplates` instead.
- Chapter filenames/headings already follow `ChapterNaming`.

### 11.5 Compatibility
- Existing novels are never rewritten; their English headings stay.
- New files in an existing novel use the novel's `contentLanguage` (or the inferred one).
- Changing content language affects new files only.
- The memory parser and worldbook parser must keep working with localized headings; add tests that parse a zh-HK chart and worldbook.

### 11.6 Acceptance
- [ ] `STORY FILES`, all area names, role descriptions, empty states, and new-file sheets are localized in en / zh-Hans / zh-HK / de
- [ ] The auxiliary banner uses the localized role text; the memory banner has no action button and explains the raw view
- [ ] A zh-HK novel scaffolds `# 筆記`, `# 靈感`, `# 故事記憶` (or equivalent) headings
- [ ] Memory table headers and YAML keys remain English and still parse
- [ ] Prompt templates remain English
- [ ] Existing novels are untouched; new files follow the novel's content language
- [ ] No mixed-language Story Files screen remains

## 12. Changelog

| Version | Date | Content |
|---|---|---|
| v19 | 2026-12-01 | Single secrets file + provider concealment (shipped) |
| v20 | 2026-12-03 | New plan: interface localization (en, zh-Hans, zh-Hant, de), language settings with relaunch, per-novel content language for chapter naming, ask-on-create toggle |
| v21 | 2026-12-03 | Added chapter-list names (localized label + parsed name) and dismissible info hints persisted in `UserDefaults` (environment variables cannot be written by the app) |
| v22 | 2026-12-03 | All non-secret app-wide settings move into `secrets.json` (`preferences` section, schema v2): language, pane widths, font size, library root/recents, favourites, dismissed hints, AI settings; per-novel data stays in `project.json` |
| v23 | 2026-12-03 | Marked already-implemented settings as done |
| v24 | 2026-12-03 | Reverted the single-config-file move: non-secret settings stay in `UserDefaults`; `secrets.json` holds only API keys and the shipped provider-visibility flag |
| v25 | 2026-12-03 | Traditional Chinese is **zh-HK only** (`zh-HK.lproj`, enum case `zhHK`); system `zh-Hant`/`zh-TW`/`zh-MO` route to the same bundle |
| v26 | 2026-12-03 | Recorded the shipped Home recency fix (no seconds, 60 s refresh); added §9.4 Move novel to Trash with a destructive confirmation and recents cleanup |
| v27 | 2026-12-04 | Added §10 localization coverage completion: extract ~171 remaining literals, localize AppKit surfaces and tooltips, lint + key parity, zh-HK/zh-Hans wording fixes |
| v28 | 2026-12-04 | Added §9.5: selecting `memory/chart.md` opens the table editor by default; raw Markdown stays as the secondary entry via the sheet toggle |
| v29 | 2026-12-04 | §9.5: removed the hint banner's Open Table action and updated its copy to explain the raw Markdown view and how to reopen the table editor |
| v30 | 2026-12-04 | Added §11: localize Story Files UI, auxiliary hints, and default human-readable file headings by content language; keep table headers, YAML keys, and prompt templates canonical |
