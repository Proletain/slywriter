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
