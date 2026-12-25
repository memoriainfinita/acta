---
created: 2026-05-15
last_updated: 2026-12-25
---

# acta — project state

## Status

Production-ready. In daily use.

## Files

| File | Location |
|------|----------|
| Source | `acta.ps1`, UTF-8 with BOM: without it, Windows PowerShell 5.1 cannot parse the file |
| Tests | `tests/acta.tests.ps1`, on temporary data, for 7 and 5.1 |
| Active copy | `$HOME\scripts\acta.ps1` |
| Data | `$HOME\.config\acta\acta.json` |
| Log | `$HOME\.config\acta\acta-log.json` |
| Chains | `$HOME\.config\acta\acta-chains.json` |

Loaded via PowerShell profile — `$PROFILE` here resolves to
`$HOME\Documents\PowerShell\Microsoft.PowerShell_profile.ps1`:
`. "$HOME\scripts\acta.ps1"`

The profile must point at the deployed copy, never at the repo source on `D:`.

Data repo remote: `origin` → a private GitHub repo.
Sole remote since 2026-09-01; the Forgejo mirror was dropped.

## Commands

`add` `edit` `list` `search` `run` `delete` `log` `chain` `export` `import` `push` `pull`

## History

### 2026-12-25 — Audit and fixes

- A data file that cannot be read stops the command. Before, it counted as empty and the next `add` overwrote every snippet.
- Saves go through a temporary file; the previous version stays in `<file>.bak-prev`.
- IDs named in a chain or in the log are not reused. Before, deleting the highest ID gave it to the next snippet, and chains ran that one.
- `push` and `pull` check the exit code of git. Before, they always said "Pushed." and "Pulled.".
- Exit codes: `$LASTEXITCODE` is reset before each snippet, and a failing cmdlet counts as a failure.
- Chains and `run 1,2,3` stop at the first failure; `--continue` runs the rest.
- Snippets run in a script block with its own scope instead of `Invoke-Expression`: one that used `$s` changed the log entry.
- `import` checks that the file is a list of snippets and keeps a dated copy. `search` is plain text, tags included.
- `tags` is always a list and `id` a whole number, as the README says.
- Deployed to `$HOME\scripts\acta.ps1`. Previous copy: `_BACKUPS/acta-2026-12-25-deployed.ps1`

### 2026-09-24 — `state.md` versioned again

- Tracked again after removing local paths, the private data repo name and the personal commit email. Reverses the 2026-08-28 untracking.
- Repo-local `user.email` removed: commits use the global noreply identity.

### 2026-08-28 — Moved to `2_finished`

- Data sync repo moved to a private GitHub repo. Forgejo kept as a second remote named `forgejo`. Closes the sync TODO.
- Data repo `.gitignore` added for `*.bak-*` (local pre-change copies stay on disk, out of version control).
- Snippets 2 and 3 confirmed tagged (`homelab, vm, run` / `homelab, vm, stop`). Closes the tagging TODO.
- `state.md` untracked (`git rm --cached`) and gitignored: public repo, local paths and session notes.
- `acta.ps1.bak-20260828` (pre-fix copy, superseded by commit 7b8db5b) archived into `_BACKUPS/`.
- Deployed copy `$HOME\scripts\acta.ps1` verified identical to repo source.
- README screenshot added at `docs/acta-demo.png`: classic console (via `conhost`) showing `acta list --tag vm`, `acta chain list` and `acta log`. Run against throwaway demo data — the real `acta.json` contains a LAN host and never appears. Capture script kept in the session scratchpad, not in the repo.

### 2026-08-28 — fix: `edit --tags` on snippets stored without a tags property

- `edit --tags` threw `SetValueInvocationException` on snippets whose JSON had no `tags` key, and printed "Updated." anyway, so the failure was silent. Direct assignment replaced with `Add-Member -Force`.
- Hit while retagging the whole set: 3 of 12 snippets predated tags and could not be edited.

### 2026-06-26 — Published to GitHub

- Public repo: https://github.com/memoriainfinita/acta (GPLv3)
- Added `.gitignore` (excludes `_BACKUPS/`, `acta-export-*.json`) and `LICENSE` (GPLv3 verbatim)
- README updated to v3: flag-based `edit`/`delete`, `chain edit`; generalized the Forgejo remote example
- Repo topics: powershell, cli, snippet-manager, command-line, productivity, windows

### 2026-06-13 — v3: non-interactive edit/delete, chain edit

- `acta edit <id> --title X --desc X --cmd X --tags a b c` — flag-based partial edit; no flags = interactive mode (unchanged)
- `acta delete <id[,id,...]>` — direct delete, prints full deleted snippet for recovery via `acta add`; no id = interactive mode (unchanged)
- `acta chain edit <name> --name X --desc X --ids 1,4,7` — partial edit, validates name collision
- New helper `_acta_parse_flags` (generic single/multi flag parser)
- Bug fix: `_acta_fzf_select` used `$s.tags` instead of `$_.tags` — fzf picker never showed tags
- Tested against temp data dir; deployed to `$HOME\scripts\acta.ps1`
- Backup pre-change: `_BACKUPS/acta-2026-06-13.ps1`

### 2026-05-15 — v2: full feature set

- Tags: optional per snippet, filterable in list/search
- `acta edit <id>` — interactive field editor
- `acta run` without id — fzf interactive picker
- `acta log` — execution history (timestamp + exit code). `acta log clear` to reset.
- `acta chain` — named sequences: add/list/run/delete
- `acta export` / `acta import` — JSON backup and restore
- `acta push` / `acta pull` — git sync (Forgejo or any remote)
- Bug fix: `[object[]]` parameter type preserves int arrays (fixes `5,6,7` parsing)

### 2026-05-15 — v1: initial release

- `add` / `list` / `search` / `run` / `delete`
- JSON storage, error handling, `run id,id,id` multi-execution
- Born from frustration with pet's lack of non-interactive `add`
- Name: *acta* (Latin: official records)

## TODO

- [x] Sync setup: `git init` + remote in `$HOME\.config\acta\` — done, remote is a private GitHub repo
- [x] Add tags to snippets 2 and 3 (VM) via `acta edit` — done
- [x] Consider `acta chain edit` to modify existing chains — implemented 2026-06-13
