# slywriter

Mac-native novel cowriter built with SwiftUI and AppKit: filesystem chapters (`~/Documents/SlywriterNovels`), `.md` prompts, keyword lorebook, editable story-memory table, verbatim scene steering, **Continue / Suggest / Chat**, per-function model selection with favourites, context-budget gauge, and scope-aware **Insert / Notes / Inspiration** actions.

## Run

```bash
cd ~/Projects/slywriter
make run
```

Always launch **`dist/SlyWriter.app`** rather than the raw `.build/debug/SlyWriter` binary so macOS bundle identity and window lifecycle work properly.

## Quick start

1. Download the latest **`SlyWriter-*.dmg`** from GitHub Releases (or run `make run` from source).
2. Launch **slywriter** — novels live under `~/Documents/SlywriterNovels/<Novel Title>/` (configurable in Settings).
3. Open **slywriter → Settings (`⌘,`)** — choose a provider (DeepSeek, Gemini, Grok, Kimi, Qwen, OpenAI, or Local Ollama), pick a default model, and save your API token.
   - API tokens are stored locally in `~/Library/Application Support/SlyWriter/secrets.json` (mode `0600`).
4. Write in **`chapters/`**; use **Continue**, **Suggest**, or **Chat** in the Cowriter pane, and customize per-function models or pin favourites from any model selector.

## Project layout

```text
chapters/  notes/  inspiration/  memory/chart.md  worldbook/  prompts/  scene/  style/  chat/
```

## Build

| Command | Result |
|---------|--------|
| `make run` | Build debug `.app` and open it |
| `make release` | Build signed release `.app` in `dist/` |
| `make dmg` | Create compressed release `.dmg` in `dist/` |
| `make clean` | Clean build artifacts and `dist/` |

## Credits

- **Author** — 大熊猫丫丫([@Proletain](https://github.com/Proletain))
- **Pair-programming** — Cursor Composer
- **Design docs, UI audit & review** — DeepSeek Harness agent (`deepseek-flash`)
