# slywriter — Update Plan (Outstanding Work)

> Version: **v15 (2026-12-01)** · Scope: **only what is still outstanding**. Everything shipped has been removed.
> Shipped: novel library, Chat tab, memory table editor, DZMM/SillyTraven API (v1+v2, catalogue, `max_tokens`, context windows), single-scroll chat bubbles, window lifecycle (⌘W / Dock reopen), focus-driven Cowriter regions.
> Changelog: §8.

---

## 0. Outstanding Work

| ID | Requirement | Area | § |
|---|---|---|---|
| R1 | Suggest becomes a real critique: strengths / weaknesses / improvement suggestions for the selection, using context | AI prompt + destinations | §2 |
| R2 | Result-action buttons are too small; enlarge them and keep them clear of the Dock in full screen | UI | §5 |
| R3 | Model selector next to Continue; all API endpoint strings in one file; no token re-entry except when setting the API key; replace the Prompt Preview button with a model/max-tokens popover | Settings + model plumbing | §1 |
| R4 | Token count becomes a compact hollow ring gauge — informational, prominent only near the window limit | UI | §4 |
| R5 | Chat excerpt slider moves above the composer and uses the standard slider style | Chat UI | §3 |
| R6 | Chat composer starts at 3 lines on focus, grows with text, caps at half the pane height | Chat UI | §3 |
| R7 | Chat composer shows the current model name; clicking it opens the model menu (max 5 rows visible, scroll for more) | Chat UI | §1, §3 |
| R8 | Favourite models; pickers list favourites first; right-click a model → use for all functions | Model plumbing | §1.4 |

**Context trimming already exists** (so R4 is informational, not a control): chat history is trimmed to 12,000 characters (`ChatStore.maxTurnHistoryChars`), the manuscript excerpt is capped by the Chat slider, and memory / worldbook / steering are never trimmed. If the assembled prompt still exceeds the model window, the app warns and offers *Send Anyway* — it never silently truncates.

---

## 1. Model & API Configuration Foundation (R3, R7, R8)

This lands first because R7 and every model selector depend on it.

### 1.1 One file for API configuration
- Move every endpoint/base URL/model-ID default out of `Models.swift`, `ModelCatalog.swift`, and `CompletionClient.swift` into a single `AI/APIConfig.swift`:
  - provider ids, labels, base URLs, help links
  - DZMM v1/v2 roots and endpoint paths
  - curated model ids and context windows
  - default model and `maxTokens`
- `ProviderProfile`, `ModelCatalog`, and `CompletionClient` read from `APIConfig`; no endpoint literal may remain elsewhere.
- Tokens are **not** part of this file; they stay in Keychain (`slywriter.ai.<providerID>`).

### 1.2 Stop asking for the token except when setting it
Current flow re-reads the Keychain item and writes it on every Save, and the SecureField is empty after a provider switch — the UI effectively asks for the key again for unrelated changes.

- Read the token **once at launch** into memory (`WorkspaceStore.apiToken`), pass it to `CompletionClient`.
- Settings shows a masked placeholder (`••••••••`) when a token exists; the field is written back only when the user edits it (dirty flag).
- Model, max output tokens, provider, favourites, and per-function assignments write **UserDefaults only** — never Keychain.
- Result: the only place a token is typed is the API-key field; changing the model or token budget never prompts again.
- Keep the Keychain migration path (`sillytraven` → `dzmm`) intact.

### 1.3 Per-function model assignment
- `AISettings` gains `taskModels: [String: String]` keyed `"continue"`, `"suggest"`, `"chat"`, `"memory"`, resolved as `model(for: task)` with the global `model` as fallback.
- Every request uses `model(for:)` instead of `ai.model`.
- Right-click a model row → **Use for all functions**: writes the model into the global field and clears/sets every task entry.

### 1.4 Model selector component and favourites (R8)

#### Component
- **Trigger** is a model *display*, not an icon: `model-id ▾` with the id truncated (~18 characters) — same pattern as mainstream AI apps. Used next to Continue/Suggest and inside the Chat composer.
- Clicking opens a custom **popover** (not SwiftUI `Menu`): a scrollable list where each row can carry a trailing star and a `.contextMenu`, which `Menu` cannot do.
- Sections, in order: **Favourites** → **Recent** (last 5, excluding favourites) → **All models**. The active model is checkmarked wherever it appears.
- **At most 5 model rows are visible at once**; the popover height is capped and the list scrolls beyond that.
- Right-click a row → **Use for all functions**, **Add/Remove Favourite**, **Copy model ID**.

#### What a favourite is
- A favourite is a `ModelRef { providerID, modelID }`, not a bare model string — the same model id can exist under different providers.
- v1 scopes the list to the **current provider**: switching providers shows that provider's favourites and leaves the others stored. Selecting a favourite never switches the provider or the token.
- Storage: a dedicated `ModelFavorites: ObservableObject` (JSON in `UserDefaults`, key `slywriter.modelFavorites.v1`), **not** inside `AISettings` — favourites are a UI preference, not a request parameter.
- Ordering: most recently starred first. No manual reordering in v1.
- Cap: **10 favourites**. At the cap the star is disabled with the tooltip `Favourites are full (10)`.

#### The favouriting interaction
Three rules: **always visible, one click, no reordering while the popover is open.**

1. Click the model display → the popover opens with Favourites on top.
2. Every row shows a star at the trailing edge: outline at 30 % opacity by default, full opacity on hover. Tooltip: `Add to Favourites`.
3. Click the star → it becomes filled (`star.fill`, yellow), the popover **stays open**, the current model is **not** changed, and the change is persisted immediately (no Save button).
4. Click again → unfavourite. The row **stays in place** until the popover closes, so it never disappears under the pointer.
5. Closing the popover commits the new ordering; the next open lists favourites most-recent-first.

Implementation details:
- The star is a **separate button** from the row: row tap selects the model and dismisses; star tap toggles only. Hit target ≥ 24×24 with `.contentShape(Rectangle())`.
- `buttonStyle(.plain)` for both; a 0.9 → 1.0 scale animation on toggle, no toast.
- Accessibility labels: `Favourite <model>` / `Unfavourite <model>`, exposing the selected state.
- Empty state: when there are no favourites, the section shows one grey line — `Star a model to pin it here` — only until the first favourite exists.
- The same star control appears in Settings' model list; both surfaces observe the same `ModelFavorites` store, so toggling in one updates the other.
- **Unavailable favourites**: if a starred id disappears from the remote catalogue, it stays in Favourites, greyed, labelled `Unavailable`, and can be unstarred — never silently deleted.

#### Not doing
| Idea | Why not |
|---|---|
| Star only in the context menu | Too hidden; most users would never find it |
| Star visible only on hover | Poor discoverability; the capped 5-row list is not crowded |
| Long-press / drag into a favourites area | Not a macOS habit and fragile inside a popover |
| Reorder immediately after starring | The row moves under the pointer and invites mis-clicks |
| Starring switches the model | The user is marking it, not choosing it |

---

## 2. Suggest: Writing Critique (R1)

### 2.1 Current state
`prompts/presets/suggest.md` is:
> Propose an improved or alternative version of `<<<SELECTION>>>`, respecting `<<<CONTEXT_ABOVE>>>` and `<<<CONTEXT_BELOW>>>`.

So Suggest only rewrites. The output is treated as replacement prose, which is why it feels functionless when the user wants feedback.

### 2.2 Target behaviour
A critique of the selected passage, using surrounding context:

1. **Strengths** — what works, briefly.
2. **Weaknesses** — concrete issues: voice, pacing, clarity, logic, repetition.
3. **Suggestions** — 3–5 actionable edits, quoting the phrase when possible.
4. Optional: one short illustrative rewrite, clearly marked, only when it helps.

New default `prompts/presets/suggest.md` (short, imperative), with a length cap (e.g., 300–500 字) and an instruction to answer in the manuscript's language.

### 2.3 Prompt assembly
- Keep `<<<CONTEXT_ABOVE>>>` / `<<<SELECTION>>>` / `<<<CONTEXT_BELOW>>>` markers.
- Add the critique task text after them; do not ask for a replacement by default.
- Existing projects: overwrite `suggest.md` **only if** its content matches the old default; otherwise leave it and surface a one-time note (“default suggest prompt changed”).

### 2.4 Destination semantics
Suggest output is advice, not prose:
- Primary action: **→ Notes** (store the critique).
- Secondary: **Insert at Cursor** (quote it into the manuscript if desired).
- Remove **Replace Selection** from the Suggest row (it would overwrite prose with a critique). Keep "Replace" only if a later feature returns a marked rewrite block.

---

## 3. Chat Composer (R5, R6, R7)

### 3.1 Slider above the composer (R5)
- Move the `Manuscript excerpt` control **above** the input, directly under the transcript.
- Use the standard `Slider` size (drop `.controlSize(.mini)`), full width, label + `≤ N ch` value on one row above it; keep the context-window badge on the same row.

### 3.2 Auto-growing input (R6)
- On focus the composer opens to **3 lines**; it grows with the entered text up to **50 % of the Chat pane height**, then scrolls internally.
- Animate the height change (`easeInOut`, 0.15 s) and keep the composer anchored at the bottom.
- Collapse back to 3 lines when it loses focus **only if** the text is empty; otherwise keep the height.

### 3.3 Model display in the composer (R7)
- The composer's bottom-right shows the **current model name + chevron** (same component as §1.4), not an icon.
- Clicking opens the 5-row-capped scrollable model popover with favourites first.
- A subtle accent dot appears when the Chat model differs from the global default.
- The display must not overlap Send/Stop; Send stays at the trailing edge and the model display sits to its left.

---

## 4. Token Gauge (R4)

Because context trimming is automatic and the prompt only warns at the edge, the gauge is deliberately quiet:

- Replace the always-visible `~N / W tokens` text near the cursor with a **compact hollow ring** (14–16 pt, 2 pt stroke, faint track + trimmed arc) next to the model display.
- The percentage is shown **only on hover** or when usage exceeds 85 %; at normal levels the ring alone is enough.
- Colour thresholds: < 60 % secondary, 60–85 % orange, > 85 % red.
- Tooltip keeps the exact numbers (`~12,345 / 32K tokens · max_tokens 1,200`).
- Fraction = `(estimatedPromptTokens + maxTokens) / contextWindow`, clamped to 0…1; unknown models use the assumed 16 K window and show `*`.
- Chat shows the same small ring beside the excerpt label, not a second large gauge.
- The over-window banner and *Send Anyway* confirmation stay unchanged.

---

## 5. Action Buttons (R2)

- Enlarge the result-action row (`Insert` / `Replace` / `→ Notes` / `→ Inspiration`):
  - `.controlSize(.regular)`, minimum height 30 pt, horizontal padding 12, spacing 8.
  - Allow wrapping to two rows at narrow pane widths rather than shrinking.
- Add a **16 pt bottom safe-area padding** below the row so full-screen mode does not sit against the Dock edge or the window's resize corner.
- Keep the scope chip above the row; it should not grow.

---

## 6. Implementation Order and Estimates

| Phase | Work | Depends on | Estimate |
|---|---|---|---|
| **0** | R2 button sizing + bottom safe padding (quick win) | — | 0.5–1 h |
| **1** | R3 + R8: `APIConfig.swift`, token caching / no re-auth, per-function models, `ModelFavorites`, selector + popover, replace Preview with the adjust popover | — | 7–9 h |
| **2** | R1: Suggest critique prompt + destinations + migration note | — | 2–3 h |
| **3** | R5 + R6 + R7: slider above composer, auto-grow input, composer model display | Phase 1 | 3–4 h |
| **4** | R4: compact token ring in Cowriter and Chat | Phase 1 (window spec) | 1–2 h |

Total ≈ 14–19 h. Phase 0 can ship alone; Phase 2 is independent and can run in parallel with Phase 1.

---

## 7. Acceptance

**Model settings**
- [ ] All provider endpoints, base URLs, and default model IDs live in `AI/APIConfig.swift`; no endpoint literal remains elsewhere
- [ ] Opening Settings and changing model or max tokens never asks for the API token
- [ ] The token is typed only in the API-key field; a masked placeholder shows when one exists
- [ ] Per-function models resolve correctly for Continue, Suggest, Chat, and memory regeneration
- [ ] Right-click → “Use for all functions” applies the model everywhere
- [ ] Every model trigger shows the model name (not an icon)
- [ ] Menus show at most 5 rows and scroll for more
- [ ] The Cowriter adjust popover exposes model + max output tokens; no Prompt Preview button remains

**Favourites**
- [ ] Every row shows a star at 30 % opacity, full on hover
- [ ] Clicking the star neither changes the model nor closes the popover
- [ ] Unfavouriting leaves the row in place until the popover closes
- [ ] Reordering (most recent first) happens only on the next open
- [ ] The empty state shows `Star a model to pin it here` only when there are no favourites
- [ ] The context menu offers Add/Remove Favourite alongside Use for all functions
- [ ] Settings and the pickers stay in sync through one store
- [ ] The 11th favourite is refused with `Favourites are full (10)`
- [ ] An unavailable favourite stays visible, greyed, and can be unstarred

**Suggest**
- [ ] The default suggest prompt asks for strengths, weaknesses, and suggestions, using selection + above/below context
- [ ] Output is stored via → Notes by default; Replace is no longer offered for Suggest
- [ ] An untouched old default prompt is migrated; a customised one is left alone

**Chat**
- [ ] The excerpt slider sits above the composer and uses the standard slider size
- [ ] Focusing the composer opens it to 3 lines; text grows it to at most half the pane height, then it scrolls
- [ ] The composer shows the model name at the bottom-right; clicking opens a 5-row capped, scrollable menu

**Token gauge**
- [ ] The cursor area shows a compact ring; the percentage appears only on hover or above 85 %
- [ ] The ring turns orange at 60 % and red at 85 %
- [ ] The tooltip still exposes exact tokens and the model window
- [ ] Chat shows the same small ring

**Buttons**
- [ ] Result-action buttons are at least 30 pt tall with regular control size
- [ ] In full screen the row keeps 16 pt from the bottom edge
- [ ] Narrow panes wrap the row instead of shrinking the buttons

---

## 8. Changelog

| Version | Date | Content |
|---|---|---|
| v1–v11 | 2026-11-29/30 | Audit and design; all items shipped and removed |
| v12 | 2026-12-01 | Focus-driven Cowriter regions |
| v13 | 2026-12-01 | Added R1–R8: model/API foundation, Suggest critique, chat composer, token gauge, button sizing |
| v14 | 2026-12-01 | Model selectors as name+chevron displays with a 5-row capped menu; token gauge demoted to a compact ring |
| v15 | 2026-12-01 | Added the favouriting interaction: always-visible trailing star, one-click toggle without closing or switching, no reordering until reopen, 10-item cap, unavailable handling, shared store with Settings |
