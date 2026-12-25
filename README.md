# acta

Command snippet manager for PowerShell. Store titled, described commands with tags and timestamps, run them on demand, chain them into sequences, and sync via git.

*Acta* — Latin for official records, transactions, deeds.

![acta listing snippets by tag, showing a chain and the execution log](docs/acta-demo.png)

## Installation

PowerShell 7, or Windows PowerShell 5.1.

1. Copy `acta.ps1` to a permanent location (e.g. `$HOME\scripts\acta.ps1`)
2. Add to your PowerShell profile (`$PROFILE`):

```powershell
. "$HOME\scripts\acta.ps1"
```

Data files are stored in `$HOME\.config\acta\`:

| File | Contents |
|------|----------|
| `acta.json` | Snippets |
| `acta-log.json` | Execution history |
| `acta-chains.json` | Named chains |

Every save keeps the version before it as `<file>.bak-prev`. If a file cannot be read, acta says so and changes nothing until it is fixed.

## Commands

### Snippets

```powershell
# Add a snippet (tags optional)
acta add "title" "description" "command" [tag1 tag2 ...]

# List all snippets, optionally filtered by tag
acta list
acta list --tag vm

# Search in titles, descriptions, commands and tags. Plain text, not a regular expression
acta search <text>

# Edit a snippet. With flags = partial non-interactive edit; no flags = interactive
acta edit <id>
acta edit <id> --title "new title" --desc "new desc" --cmd "new command" --tags a b c

# Delete one or more snippets directly (prints the deleted snippet for recovery)
acta delete <id>
acta delete 3,5,7

# Delete interactively (shows list, prompts for ID)
acta delete
```

The ID of a deleted snippet is not used again while a chain or the log names it, so a chain never runs a different command.

### Running

```powershell
# Run one or more snippets by ID
acta run <id>
acta run 2,3,4               # runs in sequence, stops at the first failure
acta run 2,3,4 --continue    # runs them all

# Run with fzf interactive picker (no ID needed)
acta run
```

A snippet fails when its last command exits with a code other than 0 or its last cmdlet reports an error. Each one runs in its own scope: the variables it sets are gone when it ends.

### Chains

Named sequences of snippets that run in order. A chain stops at the first snippet that fails or no longer exists, unless `--continue` is given.

```powershell
acta chain add "name" "description" id,id,id
acta chain edit "name" --name "new name" --desc "new desc" --ids 1,4,7
acta chain list
acta chain run "name"
acta chain run "name" --continue
acta chain delete "name"
```

Example:
```powershell
acta chain add "boot-homelab" "Start VM and services" 2,3,5
acta chain run "boot-homelab"
```

### Log

Execution history with timestamp and exit code.

```powershell
acta log           # show all entries
acta log clear     # clear log
```

Output format:
```
2026-05-15 04:00  OK   [2] Start VM arr
2026-05-15 04:01  FAIL(1)  [5] SSH to VM
```

### Export / Import

```powershell
acta export                        # exports to acta-export-YYYYMMDD-HHmm.json
acta export path\to\backup.json    # exports to specified path
acta import path\to\backup.json    # replaces the current snippets: asks first, and keeps a dated copy
```

### Sync (git)

The `$HOME\.config\acta\` directory must be a git repo with a remote configured.

Setup (one time):
```powershell
cd $HOME\.config\acta
git init
git remote add origin <your-remote-url>    # e.g. GitHub, Gitea, any git host
```

Then:
```powershell
acta push    # commit + push acta.json, acta-log.json, acta-chains.json
acta pull    # pull latest from remote
```

What you save is pushed as it is, titles in the log included. Do not keep passwords or tokens in a snippet.

## Data format

### acta.json

```json
[
  {
    "id": 1,
    "title": "Start VM arr",
    "description": "Start the arr VM in headless mode",
    "command": "& 'C:\\Program Files\\Oracle\\VirtualBox\\VBoxManage.exe' startvm arr --type headless",
    "tags": ["vm", "virtualbox"],
    "created": "2026-05-15 03:00",
    "updated": "2026-05-15 03:00"
  }
]
```

### acta-log.json

```json
[
  {
    "id": 1,
    "acta_id": 2,
    "title": "Start VM arr",
    "exit_code": 0,
    "timestamp": "2026-05-15 03:00"
  }
]
```

### acta-chains.json

```json
[
  {
    "name": "boot-homelab",
    "description": "Start VM and services",
    "ids": [2, 3, 5],
    "created": "2026-05-15 03:00"
  }
]
```

## Tests

They run on temporary data, never on yours:

```powershell
pwsh -NoProfile -File tests/acta.tests.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tests/acta.tests.ps1
```

## License

GPL-3.0. See `LICENSE`.

## Credits

Developed by [@memoriainfinita](https://github.com/memoriainfinita) with the assistance of Claude Opus 4.8 (Anthropic).
