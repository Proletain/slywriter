# slywriter — Update Plan (Outstanding Work)

> Version: **v19 (2026-12-01)** · Scope: **only what is still outstanding**. Shipped work has been removed.
> Shipped: R1–R8 (Suggest critique prompt and destinations, larger result-action buttons with bottom clearance, `APIConfig` + model selector/popover, token ring gauge, Chat excerpt slider above the composer, auto-growing composer, composer model display, favourites + *Use for all functions*), plus everything from v0.4.0.
> Remaining: **R9 — single secrets file and provider concealment.**
> Changelog: §6.

---

## 0. Outstanding Work

| ID | Requirement | § |
|---|---|---|
| **R9** | All API keys live in **one local file** (read once, one migration, no per-provider Keychain prompts); the DZMM provider is **hidden by default**, never the default provider, and never advertised | §1–§3 |

Current state:
- `APIKeyVault` stores one Keychain item per provider (`slywriter.ai.<provider>`), with no cross-provider cache.
- `APIConfig.defaultProviderID == "dzmm"` and DZMM is first in `APIConfig.providers`.
- There is no visibility gate and no environment-variable handling.

---

## 1. One Local Secrets File

Keychain is replaced by a single file so the app reads one path, once, with no per-provider authorization prompts.

### 1.1 Location and permissions
- Path: `~/Library/Application Support/SlyWriter/secrets.json` — never inside a novel folder or the repo, not iCloud-synced.
- Directory `0700`, file `0600`, written atomically; permissions re-applied on every save.

### 1.2 Schema
```json
{
  "version": 1,
  "keys": { "dzmm": "…", "deepseek": "…" },
  "privateProvidersVisible": true,
  "updatedAt": "2026-12-01T09:00:00Z"
}
```

### 1.3 Behaviour
- `SecretsStore` reads the file **once at launch** into memory; tokens are passed to `CompletionClient`; nothing re-reads the file per request.
- Settings shows a masked placeholder when a token exists; the field is written only when edited (dirty flag).
- Model, max output tokens, provider, favourites, per-function assignments, and visibility write here (or UserDefaults for non-secrets) — never per-provider Keychain items.
- Replace `APIKeyVault` behind a small protocol so `CompletionClient` and `WorkspaceStore` stay unchanged except for the call site.

### 1.4 One-time migration
- On first launch, if `secrets.json` does **not** exist: read the known Keychain accounts once (`slywriter.ai.<provider>` for every provider in `APIConfig`, plus the legacy `slywriter.ai.sillytraven`), merge them into `keys`, write the file, then stop using Keychain.
- If the file exists, Keychain is **never touched again**, even if a key is missing.
- Keep the legacy `sillytraven` → `dzmm` id normalization during import.

### 1.5 Failure handling
- Corrupt or unreadable file → back it up to `secrets.json.bak`, surface an error, start with an empty key map. Never silently overwrite.
- Write failure (disk full, permissions) → keep the in-memory value and surface the error; do not drop the typed key.

### 1.6 Security
- Keys are **plaintext at rest**; `0600` + FileVault are the only protections. Any process running as the same user can read them.
- Do not commit, sync, or paste the file. Never place it in a novel folder.
- Optional later: encrypt the blob with a Keychain-held key — but that reintroduces one authorization prompt, which is exactly what this change avoids.

---

## 2. Provider Visibility and Default Provider

### 2.1 Visibility source
- Field `privateProvidersVisible` in `secrets.json` (same file as the keys).
- Precedence: **environment variable → file → hidden**.
  - `SLYWRITER_ENABLE_PRIVATE_PROVIDER=1` / `true` → visible, overrides the file.
  - `=0` / `false` → hidden even if the file says visible.
  - unset → `privateProvidersVisible` (default `false`).
- Resolve once at launch (`FeatureFlags.privateProvidersEnabled`, backed by `SecretsStore`), not per request.
- The variable name is deliberately neutral: do **not** name it after the provider or the endpoint — the name is part of the public source.

### 2.2 Reaching the app on macOS
A Dock-launched `.app` does not inherit the shell environment, so `export …` in `.zshrc` is invisible to it.

| Context | How |
|---|---|
| Xcode debug | Scheme ▸ Run ▸ Arguments ▸ Environment Variables |
| Quick dev run | `launchctl setenv SLYWRITER_ENABLE_PRIVATE_PROVIDER 1`, then relaunch (lasts for the login session) |
| Terminal launch | `SLYWRITER_ENABLE_PRIVATE_PROVIDER=1 dist/SlyWriter.app/Contents/MacOS/SlyWriter` |
| Persistent | a LaunchAgent that runs `launchctl setenv …` at login |
| `make run` convenience | a `make run-private` target that calls `launchctl setenv` before `open` |

Do **not** put the variable into `Support/Info.plist` (`LSEnvironment`): that file ships publicly.

### 2.3 Default provider
- New installs must **not** default to DZMM.
  - Preferred: no provider selected; the Settings pane opens on first launch (“Choose a provider”).
  - Alternative: the first **visible** provider.
- `APIConfig.defaultProviderID` must become a public provider or an explicit “unconfigured” state; `AISettings` decoding must keep existing saved values intact.
- Existing installs whose saved `providerID` is DZMM keep working and stay visible **for that user** (grandfathered) until they switch away. Hidden providers are listed only when they are the current selection or visibility is enabled.
- Keychain/file migration keeps the legacy id normalization, but the legacy id never appears in UI.

### 2.4 Public surface
Nothing in the public repo should name the provider or its endpoint.

- [ ] README: no provider / endpoint mention
- [ ] GitHub repository description and topics: none
- [ ] Release notes: edit the v0.3.0 body to remove the provider section (history stays; the visible page becomes clean)
- [ ] `docs/` in the public repo: move provider details out of `UPDATE_PLAN.md` or keep the plan private
- [ ] Screenshots / DMG readme: no provider label
- [ ] `grep -ri "<provider-name>"` across the public repo returns nothing, or only the neutral visibility mechanism
- [ ] `strings` on the public DMG binary: no endpoint (requires the compile-time/private-overlay option; a runtime flag alone leaves the strings)
- [ ] Commit `2999789` still names the provider — only removable by rewriting history (force-push); decide whether that is worth it

Note: the runtime visibility gate (this plan) hides the UI but **does not** remove endpoint strings from the binary. A truly clean public build needs the compile-time flag or a private overlay; this plan intentionally scopes those to release artifacts.

---

## 3. Implementation Order and Estimates

| Phase | Work | Estimate |
|---|---|---|
| **1** | `SecretsStore`, file schema/permissions, one-time Keychain migration, corrupt-file handling | 2–3 h |
| **2** | Visibility resolution (file + env), default-provider change, grandfathering | 1–2 h |
| **3** | Public-surface scrub + release-note edit | 0.5–1 h |

Total ≈ 3.5–6 h.

---

## 4. Acceptance

**Secrets file**
- [ ] All API keys live in `~/Library/Application Support/SlyWriter/secrets.json`, mode `0600`, outside the repo
- [ ] The file is read once at launch; no per-request disk or Keychain access
- [ ] First launch imports the legacy Keychain items once; every later launch reads only the file
- [ ] A corrupt file is backed up and surfaced, never overwritten
- [ ] A failed write keeps the typed key in memory and shows an error

**Visibility**
- [ ] Fresh install: the provider is absent from the picker and is never the default
- [ ] `privateProvidersVisible: true` in the file shows it; the env var overrides the file in both directions
- [ ] A Dock launch without `launchctl setenv` stays hidden even if the shell exported the variable (documented)
- [ ] Existing users keep their saved provider until they switch away

**Public surface**
- [ ] README, repo description, and release notes contain no provider name or endpoint
- [ ] The plan document is private or redacted before the repo is published
- [ ] A public release build contains no endpoint string (compile-time flag or private overlay)

---

## 5. Changelog

| Version | Date | Content |
|---|---|---|
| v1–v18 | 2026-11-29/12-01 | Audit, model/API foundation, Suggest critique, chat composer, token gauge, favourites, concealment design |
| v19 | 2026-12-01 | Removed shipped R1–R8; plan reduced to R9: single local `secrets.json` (one read, one migration), provider visibility via file + env override, default-provider migration, public-surface scrub |
