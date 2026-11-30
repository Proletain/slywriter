# slywriter — Update Plan (Outstanding Work)

> Version: **v10 (2026-11-30)** · Scope: **only what is still outstanding**. Everything previously planned has shipped and was removed from this document.
> Shipped in v0.2.0: novel library (`~/Documents/SlywriterNovels`), folder-name titles, novel rename with cursor restore, Import into Library, Chat tab with sessions and chapter-context slider, memory table editor, scope-aware draft actions, read-only open, global toasts, ⌘O, typed model IDs.
> Changelog: §6.

---

## 0. Outstanding Work

| # | Area | Status | Section |
|---|---|---|---|
| 1 | DZMM API integration (`v1` & `v2` SSE, `max_tokens`, context-window guard) | Shipped in v0.3.0 | §1–§2 |
| 2 | Chat transcript (single-scroll conversation bubbles) | Shipped in v0.3.0 | §3 |

---

## 1. Compatibility Target: DZMM (`v1` Chat Completions & `v2` Card-Chat)

### 1.1 Endpoint and auth
- Base URL: `https://api.sillytraven.dev/api/ai` (`/v1/chat/completions` and `/v2/chat/completions`)
- Auth: `Authorization: Bearer <token>` on both completions and `/models`.
- Both `v1` (OpenAI-compatible SSE with `stream: true`, `top_p: 0.35`, `repetition_penalty: 1.05`) and `v2` (Card-Chat SSE with structured `card` + `context` array) are supported via the DZMM API Mode picker in Settings.

### 1.2 Models
`GET https://api.sillytraven.dev/api/ai/v2/models` is public and returns `{id, name, context_window, pricing, capabilities}`. Curated set for presets:

| Model ID | Context |
|---|---|
| `x-apex-dash-0826-128k` | 128K |
| `x-apex-pulse-0731-128k` | 128K |
| `x-apex-xl-1110` | 32K |
| `x-apex-sigma-0829` | 32K |
| `nalang-turbo-1115` | 32K |
| `nalang-max-0826` | 32K |

The catalogue also contains 10K/16K variants. They are unsuitable for Chat: the manuscript slider alone allows 20,000 characters (~10K tokens) before memory, worldbook, style, prompts, and chat history are added. Presets must default to 32K or larger.

### 1.3 Constraints
- Third-party proxy: the manuscript, memory chart, worldbook, and prompts are all visible to the service. Document this.
- Tokens live in the macOS Keychain under `slywriter.ai.<providerID>` (`APIKeyVault`), never in project files. Any token that has been pasted into chat, an issue, or a screenshot must be rotated.
- Request timeout is 120 s (`CompletionClient`); long 128K generations may need a higher value.

---

## 2. Integration Plan

### 2.1 Zero-code path (already possible — document it)
Settings → Provider: any entry → **Model ID**: type `x-apex-dash-0826-128k` → **Custom API base URL**: `https://api.sillytraven.dev/api/ai/v1` → paste token → Save → Test.

Caveats to document:
- Switching the Provider picker resets the model to that provider's preset list; the custom ID must be retyped.
- The provider's "Get API key" link points at the wrong vendor; the SillyTraven preset fixes this.

### 2.2 First-class preset
Add a `ProviderProfile` entry in `AI/Models.swift`:

```swift
.init(
    id: "dzmm",
    label: "DZMM",
    baseURL: URL(string: "https://api.sillytraven.dev/api/ai/v1")!,
    models: ModelCatalog.curatedDZMMModels.map(\.id),
    help: URL(string: "https://api.sillytraven.dev/")!,
    isThirdPartyProxy: true
)
```

The existing typed Model ID field keeps working alongside the preset, so unknown/new models never require a rebuild.

### 2.3 `max_tokens`
The payload omits `max_tokens`; a server default can truncate long prose. Add it:
- Default 4096 (safe for every model listed).
- Optional field in Settings (`AISettings.maxTokens`), persisted like `temperature` would be.
- Omit the key when the value is 0 so providers that reject it keep working.

### 2.4 Context-window guard
`PromptAssembler` already computes `estimatedTokens` and `PromptPreviewSheet` displays it. Use it:
- Ship a window table for the curated models (128K / 32K).
- Unknown model → assume a conservative window (e.g., 16K) and warn only.
- In the Chat pane and Prompt Preview, show `~N / WINDOW tokens`.
- When the estimate exceeds the window, warn before sending instead of letting the provider return a 400.
- Do not silently truncate memory or worldbook; let the user lower the Chat slider or trim steering.

### 2.5 Optional: live model list
Fetch `/api/ai/v2/models` once per launch (cache in `UserDefaults`), populate the Presets menu, and fall back to the curated list on failure. Nice-to-have, not blocking.

### 2.6 Docs
- README: add SillyTraven to the provider list with base URL and the privacy note.
- Release notes: the zero-code path and the recommended 32K+ models.
- Mention token rotation after exposure.

---

## 3. Chat Transcript: Conversation Bubbles

### 3.1 Current state
- The transcript is already a single `ScrollView` (`ChatTabView.swift:113`), but each assistant turn is a `DraftTextView` — an `NSTextView` inside its own `NSScrollView` — capped by `.frame(minHeight: estimatedBubbleHeight(...), maxHeight: 280)` (`ChatTabView.swift:414`).
- Result: a long reply becomes a 280 pt box with **its own scrollbar inside the transcript**. There are two nested scroll surfaces, and the reply cannot be read by scrolling the conversation.
- `estimatedBubbleHeight` is a character-count heuristic that fights the real text layout.

### 3.2 Target
- **One scroll surface**: the transcript. Bubbles grow to fit their content; remove `maxHeight`, remove the nested scroll view, remove `estimatedBubbleHeight`.
- **User turns**: right-aligned, accent-tinted, max width ~85 % of the pane.
- **Assistant turns**: left-aligned, `controlBackgroundColor`, thin border, max width ~85 %; a small `Cowriter` label only on the first bubble of a run.
- **Text**: body size 13–14, comfortable line spacing, selectable, paragraph breaks preserved.
- **Bubble actions**: hover toolbar (plus context menu) — Copy, Insert at Cursor, → Notes, → Inspiration. Keep the chat's existing destination semantics.
- **Selection scoping**: a selection inside a bubble scopes the action to that selection; otherwise the action uses the whole message (same rule as draft actions). Implementation: reuse the text view's selection reporting, but host it **without** a scroll view and size the representable to the laid-out text height. If self-sizing proves unreliable, fall back to `Text` + whole-message actions and drop selection scoping for chat — but do not reintroduce a nested scroller.
- **Thinking**: the existing `DisclosureGroup` stays inside the assistant bubble, collapsed by default.
- **Busy**: a pending assistant bubble at the end of the transcript (`Thinking…` + progress + Cancel), replaced in place when the reply arrives.
- **Errors**: a red-tinted bubble carrying the error text and a Retry button; no separate banner row.
- **Auto-scroll**: pin to the bottom on a new message only when the user is already near the bottom; otherwise show a `Jump to latest` pill.
- **Composer**: multi-line field (`axis: .vertical`, 1–6 lines), `⌘↩` sends, Send disabled while empty or busy, Stop while a reply is in flight.
- **Session switch**: scroll to the bottom of the newly selected session.
- **Long sessions**: `LazyVStack` with stable per-turn `id`s.

### 3.3 Out of scope
Streaming replies (v1 is one-shot), markdown rendering, avatars, and always-visible timestamps.

---

## 4. Acceptance

**API**
- [x] Settings → DZMM → Test returns `OK` with a valid token
- [x] Continue, Suggest, and Chat all produce output through `…/api/ai/v1/chat/completions` (and `/v2/chat/completions`)
- [x] A 128K model accepts a full chapter plus memory chart and worldbook without a context error
- [x] `max_tokens` is sent and long generations are not cut at a server default
- [x] An over-window prompt raises a visible warning before the request
- [x] A model ID that is not in the preset list can be typed and used without rebuilding
- [x] No token appears in the repo, `Info.plist`, logs, or project files
- [x] README states that the proxy sees manuscript content

**Chat bubbles**
- [x] A 2,000-character reply renders in full inside the transcript, with no inner scrollbar
- [x] Scrolling the transcript moves past the reply in a single motion
- [x] User bubbles are right-aligned and assistant bubbles left-aligned, both wrapping at pane width
- [x] Hover actions (Copy / Insert / → Notes / → Inspiration) work on every assistant bubble
- [x] A selection inside a bubble scopes the action to that selection
- [x] The thinking block collapses; an error bubble retries successfully
- [x] `Jump to latest` appears only when scrolled away from the bottom
- [x] `⌘↩` sends; switching sessions lands at the bottom

---

## 5. Estimates

| Task | Estimate |
|---|---|
| §2.2 preset + §2.3 `max_tokens` | 1–2 h |
| §2.4 context-window guard + UI warning | 2–3 h |
| §2.5 live model list (optional) | 2 h |
| §3 chat bubble transcript | 2–3 h |
| §2.6 docs | 0.5 h |

---

## 6. Changelog

| Version | Date | Content |
|---|---|---|
| v1–v7 | 2026-11-29/30 | Audit, library/rename/Chat/memory design; superseded by shipped work |
| v8 | 2026-11-30 | Draft actions collapsed to one scope-aware row |
| v9 | 2026-11-30 | Scope reduced to the SillyTraven OpenAI-compatible API target |
| v10 | 2026-11-30 | Added §3: chat transcript becomes a bubble conversation with one scroll surface; removed the 280 pt nested-scroll bubble and the height heuristic |
