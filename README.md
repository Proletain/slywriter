# slywriter

Mac-native novel cowriter: filesystem chapters (`~/Documents/SlywriterNovels`), `.md` prompts (SillyTavern-style), keyword lorebook, editable story-memory table, verbatim scene steering, **Continue / Suggest / Chat**, and scope-aware insert / notes / inspiration.

## Run

```bash
cd ~/Projects/slywriter
make run
```

Always use **`dist/SlyWriter.app`** — not the raw `.build/debug/SlyWriter` binary (missing bundle ID).

## Quick start

1. Download **`SlyWriter-0.2.0.dmg`** from Releases (or run `make run` from source)
2. Launch **slywriter** — novels live under `~/Documents/SlywriterNovels/<Novel Title>/` (configurable in Settings)
3. **slywriter → Settings (`⌘,`)** — choose an OpenAI-compatible provider + paste API key once (stored in macOS Keychain)
4. Write in **chapters/**; use **Continue**, **Suggest**, or **Chat** in the Cowriter pane

## Project layout

```
chapters/  notes/  inspiration/  memory/chart.md  worldbook/  prompts/  scene/  style/  chat/
```

## AI Providers & DZMM

`slywriter` supports OpenAI-compatible `/chat/completions` endpoints as well as **DZMM**'s streaming `v1` and `v2` Card-Chat endpoints, with built-in presets for **DZMM**, **DeepSeek**, **Gemini**, **Grok**, **Kimi**, **Qwen**, **OpenAI**, and **Local (Ollama)**:

- **DZMM preset** (`https://api.sillytraven.dev/api/ai/v1` and `/v2`) — supports both **v1 Chat Completions** (`stream: true`, `top_p`, `repetition_penalty`, SSE delta parser) and **v2 Card-Chat** (`card` + structured `context` array), ships curated presets (`x-apex-surge-0505-16k`, `x-apex-dash-0826-128k`, `x-apex-pulse-0731-128k`, `x-apex-xl-1110`, `x-apex-sigma-0829`, `nalang-turbo-1115`, `nalang-max-0826`), and fetches your account's live model list from `/v2/models` (or `/v1/models`) using `Authorization: Bearer <token>`.
- **Custom / un-listed endpoints & models** — type any model ID directly into **Model ID**, and optionally set **Custom API base URL** in Settings (note: switching the **Provider** picker resets **Model ID** to that provider's default preset).
- **Output & context guards** — sends `max_tokens` (`1200` by default, `800` preset for DZMM; set `0` in Settings to omit) and warns before sending if the estimated prompt exceeds the model's context window without silently truncating your memory chart or worldbook.
- **Privacy & key security** — API tokens are stored exclusively in macOS Keychain (`slywriter.ai.<providerID>`), never in project files or git. Note that any remote provider or third-party proxy receives your prompt stack, active manuscript/lore excerpt, worldbook hits, and memory chart; rotate any API token if it has ever been pasted into a chat, issue, or screenshot.

## Build

| Command | Result |
|---------|--------|
| `make run` | Debug `.app` + open |
| `make release` | Release `.app` in `dist/` |
| `make dmg` | Compressed release `.dmg` in `dist/` |
| `make clean` | Clean build + `dist/` |

## Credits

- **Author** — 大熊猫丫丫([@Proletain](https://github.com/Proletain))
- **Pair-programming** — Cursor Composer
- **Design docs, UI audit & review** — DeepSeek Harness agent (`deepseek-flash`)
