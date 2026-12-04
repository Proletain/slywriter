# slywriter

Mac-native novel cowriter built with SwiftUI and AppKit: filesystem chapters (`~/Documents/SlywriterNovels`), `.md` prompts, keyword lorebook, editable story-memory table, verbatim scene steering, **Continue / Suggest / Chat**, per-function model selection with favourites, context-budget gauge, and scope-aware **Insert / Notes / Inspiration** actions.

## Interface & Workflow

### 1. Writing Studio (`Continue` · `Suggest` · `Chat`)
- **Left (Navigator)**: Browse chapters (`Chapter 1 · …` / `第1章 · …` / `Kapitel 1 · …`) and story files (`notes/`, `inspiration/`, `worldbook/`, `memory/`, `prompts/`, `scene/`, `style/`).
- **Center (Editor)**: Distraction-free plain-text Markdown editor with autosave, dual CJK/word counters, and 1-click inline chapter renaming.
- **Right (Cowriter Studio)**: Write verbatim **Steering** (or pin it per chapter), pick models across configured providers (`deepseek-chat`, etc.), monitor the **context-budget ring gauge**, and decide where AI output goes (**Insert**, **→ Notes**, or **→ Inspiration**).

![SlyWriter Writing Studio](docs/screenshots/workspace.png)

### 2. Novel Library (Home)
Every sub-folder with `chapters/` or `project.json` in your library appears on the Home screen. Create new novels with a chosen **content language** (English, 简体中文, 繁體中文, or Deutsch), open existing folders read-only, or import them into your library.

![SlyWriter Home](docs/screenshots/home.png)

### 3. Settings (`⌘,`)
Choose your UI language (**System / English / 简体中文 / 繁體中文 / Deutsch**), configure your library folder, connect OpenAI-compatible providers (DeepSeek, Gemini, Grok, Kimi, Qwen, OpenAI, or Local Ollama — keys stored locally in `~/Library/Application Support/SlyWriter/secrets.json` mode `0600`), and manage default models & output token budgets.

![SlyWriter Settings](docs/screenshots/settings.png)

## Run

```bash
cd ~/Projects/slywriter
make run
```

Always launch **`dist/SlyWriter.app`** rather than the raw `.build/debug/SlyWriter` binary so macOS bundle identity, localization resources, and window lifecycle work properly.

## Quick start

1. Download the latest **`SlyWriter-*.dmg`** from GitHub Releases (or run `make run` from source).
2. Launch **slywriter** — novels live under `~/Documents/SlywriterNovels/<Novel Title>/` (configurable in Settings).
3. Open **slywriter → Settings (`⌘,`)** — choose a provider, pick a default model, and save your API token.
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
