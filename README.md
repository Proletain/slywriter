# slywriter

Mac-native novel cowriter: filesystem chapters, `.md` prompts (SillyTavern-style), lorebook, memory chart, guide/plan/ideas steering, Continue / Suggest, one-click insert / notes / inspiration.

## Run

```bash
cd ~/Projects/slywriter
make run
```

Always use **`dist/SlyWriter.app`** — not the raw `.build/debug/SlyWriter` binary (missing bundle ID).

## Quick start

1. `make run`
2. Open folder or copy `Templates/SampleNovel` to `~/Documents/MyNovel`
3. **slywriter → Settings** — provider + API key (Keychain, once)
4. Write in **chapters/**; use **Cowriter** column

## Project layout

```
chapters/  notes/  inspiration/  memory/chart.md  worldbook/  prompts/  scene/  style/
```

## Build

| Command | Result |
|---------|--------|
| `make run` | Debug `.app` + open |
| `make release` | Release `.app` in `dist/` |
| `make clean` | Clean build + `dist/` |

## Credits

- **Author** — 徐智成 ([@Proletain](https://github.com/Proletain))
- **Pair-programming** — Cursor Composer
- **Design docs, UI audit & review** — DeepSeek Harness agent (`deepseek-flash`)