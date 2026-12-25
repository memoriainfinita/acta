$actaDir    = "$HOME\.config\acta"
$actaFile   = "$actaDir\acta.json"
$actaLogFile= "$actaDir\acta-log.json"
$actaChains = "$actaDir\acta-chains.json"

# ── helpers ────────────────────────────────────────────────────────────────

function _acta_ensure {
    if (-not (Test-Path $actaDir)) {
        New-Item -ItemType Directory -Force $actaDir | Out-Null
    }
}

# $null means the file exists but cannot be read. Callers must stop there: treating it
# as an empty list would let the next save wipe everything.
function _acta_load_file($path) {
    $list = [System.Collections.ArrayList]@()
    if (-not (Test-Path -LiteralPath $path)) { return ,$list }
    try {
        $text = [System.IO.File]::ReadAllText($path)
        if ($text.Trim() -eq '') { throw 'the file is empty' }
        $raw = ConvertFrom-Json $text -ErrorAction Stop
        foreach ($i in @($raw)) {
            if ($null -eq $i) { continue }
            if ($null -ne $i.id) { $i.id = [int]$i.id }
            $list.Add($i) | Out-Null
        }
        return ,$list
    } catch {
        Write-Host "Cannot read $path — $($_.Exception.Message)" -ForegroundColor Red
        Write-Host "Nothing was changed. Fix the file, or restore a copy with 'acta import <file>'." -ForegroundColor Yellow
        if (Test-Path -LiteralPath "$path.bak-prev") { Write-Host "Previous version: $path.bak-prev" -ForegroundColor Yellow }
        return $null
    }
}

# Writes to a temporary file and then swaps it in, so an interruption never leaves half a file.
# The version before the last save stays in <file>.bak-prev.
function _acta_save_file($path, $data) {
    try {
        _acta_ensure
        $items = @($data | Where-Object { $null -ne $_ })
        $json  = if ($items.Count -eq 0) { '[]' } else { ConvertTo-Json -InputObject $items -Depth 5 }
        $tmp   = "$path.tmp"
        [System.IO.File]::WriteAllText($tmp, $json + [Environment]::NewLine, (New-Object System.Text.UTF8Encoding $false))
        if (Test-Path -LiteralPath $path) { [System.IO.File]::Replace($tmp, $path, "$path.bak-prev") }
        else { [System.IO.File]::Move($tmp, $path) }
        return $true
    } catch {
        Write-Host "Error saving $path — $($_.Exception.Message)" -ForegroundColor Red
        return $false
    }
}

function _acta_load   { return ,(_acta_load_file $actaFile) }
function _acta_save($d){ return (_acta_save_file $actaFile $d) }

function _acta_max($values) {
    $max = 0
    foreach ($v in $values) { if ($null -ne $v -and [int]$v -gt $max) { $max = [int]$v } }
    return $max
}

function _acta_next_id($data) { return (_acta_max @($data | ForEach-Object { $_.id })) + 1 }

# A deleted ID may still be named in a chain or in the log: giving it to another snippet
# would make that chain run a different command.
function _acta_next_snippet_id($data, $chains) {
    $used = @($data | ForEach-Object { $_.id }) + @($chains | ForEach-Object { $_.ids })
    $log = _acta_load_file $actaLogFile
    if ($null -ne $log) { $used += @($log | ForEach-Object { $_.acta_id }) }
    return (_acta_max $used) + 1
}

function _acta_print($s) {
    $tags = if ($s.tags -and $s.tags.Count -gt 0) { " [" + ($s.tags -join ", ") + "]" } else { "" }
    Write-Host "[$($s.id)] " -ForegroundColor DarkGray -NoNewline
    Write-Host "$($s.title)$tags" -ForegroundColor Cyan
    Write-Host "    $($s.description)" -ForegroundColor Gray
    Write-Host "    > $($s.command)" -ForegroundColor Yellow
    Write-Host "    created: $($s.created)  updated: $($s.updated)" -ForegroundColor DarkGray
    Write-Host ""
}

function _acta_log_entry($acta_id, $title, $exit_code) {
    $log = _acta_load_file $actaLogFile
    if ($null -eq $log) { return }
    $log.Add([PSCustomObject]@{
        id        = (_acta_next_id $log)
        acta_id   = $acta_id
        title     = $title
        exit_code = $exit_code
        timestamp = (Get-Date -Format "yyyy-MM-dd HH:mm")
    }) | Out-Null
    _acta_save_file $actaLogFile $log | Out-Null
}

function _acta_parse_ids($raw) {
    $ids = [System.Collections.ArrayList]@()
    foreach ($token in $raw) {
        $items = if ($token -is [array]) { $token } else { "$token" -split "," }
        foreach ($item in $items) {
            $part = "$item".Trim()
            if ($part -eq "") { continue }
            $n = 0
            if ([int]::TryParse($part, [ref]$n)) { $ids.Add($n) | Out-Null }
            else { Write-Host "Invalid ID '$part' — must be a number." -ForegroundColor Red; return $null }
        }
    }
    return ,$ids
}

function _acta_parse_flags($tokens, $spec) {
    # spec: hashtable of flag name -> 'single' | 'multi'
    $result = @{}
    $i = 0
    while ($i -lt $tokens.Count) {
        $tok = "$($tokens[$i])"
        if (-not $spec.ContainsKey($tok)) {
            Write-Host "Unknown flag '$tok'. Valid: $($spec.Keys -join ', ')" -ForegroundColor Red
            return $null
        }
        $i++
        if ($spec[$tok] -eq 'multi') {
            $vals = [System.Collections.ArrayList]@()
            while ($i -lt $tokens.Count -and -not ("$($tokens[$i])" -like '--*')) {
                foreach ($v in @($tokens[$i])) { $vals.Add($v) | Out-Null }
                $i++
            }
            if ($vals.Count -eq 0) { Write-Host "Flag '$tok' needs at least one value." -ForegroundColor Red; return $null }
            $result[$tok] = $vals
        } else {
            if ($i -ge $tokens.Count -or "$($tokens[$i])" -like '--*') {
                Write-Host "Flag '$tok' needs a value." -ForegroundColor Red
                return $null
            }
            $result[$tok] = "$($tokens[$i])"
            $i++
        }
    }
    return $result
}

# Leaves the exit code in $result.Value; the snippet's own output goes straight to the pipeline.
function _acta_run_one($s, [ref]$result) {
    Write-Host "Running [$($s.id)] $($s.title)" -ForegroundColor Cyan
    $result.Value = 1
    $global:LASTEXITCODE = 0
    try {
        # A script block has its own scope: whatever the snippet assigns cannot reach acta's variables
        # A cmdlet that fails sets no exit code; only $?, read inside the block, tells
        $global:_acta_ok = $true
        & ([scriptblock]::Create($s.command + "`n`$global:_acta_ok = `$?"))
        $result.Value = if ($global:LASTEXITCODE) { $global:LASTEXITCODE } elseif ($global:_acta_ok) { 0 } else { 1 }
        if ($result.Value -ne 0) { Write-Host "Failed with code $($result.Value)" -ForegroundColor Yellow }
    } catch {
        Write-Host "Error: $_" -ForegroundColor Red
        $result.Value = 1
    }
    _acta_log_entry $s.id $s.title $result.Value
}

# Runs the given IDs in order. Unless $continue is set, it stops at the first one that fails or is missing.
function _acta_run_ids($ids, $data, $continue) {
    $step = 0
    foreach ($id in $ids) {
        $step++
        $code = 1
        $s = $data | Where-Object { $_.id -eq $id } | Select-Object -First 1
        if ($s) { _acta_run_one $s ([ref]$code) }
        else { Write-Host "ID $id not found." -ForegroundColor Red }
        if ($code -ne 0 -and -not $continue -and $step -lt @($ids).Count) {
            Write-Host "Stopped at step $step of $(@($ids).Count). Use --continue to run the rest anyway." -ForegroundColor Yellow
            return
        }
    }
}

# Takes --continue out of the arguments, wherever it is
function _acta_split_continue($tokens) {
    $rest = @($tokens | Where-Object { "$_" -ne '--continue' })
    return @{ rest = $rest; continue = ($rest.Count -lt @($tokens).Count) }
}

function _acta_contains($text, $needle) {
    return ("$text").IndexOf($needle, [StringComparison]::OrdinalIgnoreCase) -ge 0
}

# Why a list of snippets is not valid, or $null if it is
function _acta_invalid($items) {
    $seen = @{}
    foreach ($s in $items) {
        $n = 0
        if ($null -eq $s -or -not [int]::TryParse("$($s.id)", [ref]$n) -or $n -lt 1) { return 'an entry has no valid id' }
        if ($seen.ContainsKey($n)) { return "ID $n is repeated" }
        $seen[$n] = $true
        if (-not $s.title -or -not $s.command) { return "ID $n has no title or no command" }
    }
    return $null
}

# git reports failures through its exit code; it never throws
function _acta_git {
    & git -C $actaDir @args | Out-Host
    return ($LASTEXITCODE -eq 0)
}

function _acta_git_ready {
    if (-not (Get-Command git -ErrorAction SilentlyContinue)) { Write-Host "git is not installed." -ForegroundColor Red; return $false }
    if (-not (Test-Path -LiteralPath "$actaDir\.git")) { Write-Host "$actaDir is not a git repository. See Sync in the README." -ForegroundColor Red; return $false }
    return $true
}

function _acta_fzf_select($data) {
    if (-not (Get-Command fzf -ErrorAction SilentlyContinue)) {
        Write-Host "The picker needs fzf. Without it: acta run <id>" -ForegroundColor Yellow
        return $null
    }
    $lines = $data | ForEach-Object {
        $tags = if ($_.tags -and $_.tags.Count -gt 0) { " [" + ($_.tags -join ",") + "]" } else { "" }
        "[$($_.id)] $($_.title)$tags — $($_.description)"
    }
    $selected = $lines | fzf --prompt="acta> "
    if (-not $selected) { return $null }
    $idStr = ($selected -replace '^\[(\d+)\].*', '$1')
    $n = 0
    if ([int]::TryParse($idStr, [ref]$n)) { return $n }
    return $null
}

# ── main ───────────────────────────────────────────────────────────────────

function acta {
    param(
        [Parameter(Position=0)][string]$action,
        [Parameter(Position=1, ValueFromRemainingArguments)][object[]]$args2
    )
    $p1 = if ($args2.Count -gt 0) { $args2[0] } else { "" }
    $p2 = if ($args2.Count -gt 1) { $args2[1] } else { "" }
    $p3 = if ($args2.Count -gt 2) { $args2[2] } else { "" }

    switch ($action) {

        # ── add ──────────────────────────────────────────────────────────
        "add" {
            if (-not $p1 -or -not $p2 -or -not $p3) {
                Write-Host 'Usage: acta add "title" "description" "command" [tag1 tag2 ...]' -ForegroundColor Yellow
                return
            }
            $tags = @()
            if ($args2.Count -gt 3) { $tags = @($args2[3..($args2.Count-1)] | ForEach-Object { $_ } | ForEach-Object { "$_" }) }
            $data = _acta_load
            $chains = _acta_load_file $actaChains
            if ($null -eq $data -or $null -eq $chains) { return }
            $now  = Get-Date -Format "yyyy-MM-dd HH:mm"
            $data.Add([PSCustomObject]@{
                id          = (_acta_next_snippet_id $data $chains)
                title       = $p1
                description = $p2
                command     = $p3
                tags        = $tags
                created     = $now
                updated     = $now
            }) | Out-Null
            if (-not (_acta_save $data)) { return }
            Write-Host "Added [$($data[-1].id)] $p1" -ForegroundColor Green
        }

        # ── edit ─────────────────────────────────────────────────────────
        "edit" {
            if (-not $p1) { Write-Host "Usage: acta edit <id>" -ForegroundColor Yellow; return }
            $n = 0
            if (-not [int]::TryParse($p1, [ref]$n)) { Write-Host "Invalid ID." -ForegroundColor Red; return }
            $data = _acta_load
            if ($null -eq $data) { return }
            $s = $data | Where-Object { $_.id -eq $n }
            if (-not $s) { Write-Host "ID $n not found." -ForegroundColor Red; return }
            if ($args2.Count -gt 1) {
                $flags = _acta_parse_flags $args2[1..($args2.Count-1)] @{
                    '--title' = 'single'; '--desc' = 'single'; '--cmd' = 'single'; '--tags' = 'multi'
                }
                if ($null -eq $flags) { return }
                if ($flags.ContainsKey('--title')) { $s.title       = $flags['--title'] }
                if ($flags.ContainsKey('--desc'))  { $s.description = $flags['--desc'] }
                if ($flags.ContainsKey('--cmd'))   { $s.command     = $flags['--cmd'] }
                if ($flags.ContainsKey('--tags'))  { $s | Add-Member -NotePropertyName tags -NotePropertyValue @($flags['--tags'] | ForEach-Object { "$_" }) -Force }
            } else {
                Write-Host "Editing [$($s.id)] $($s.title) — press Enter to keep current value" -ForegroundColor Cyan
                Write-Host ""
                $t = Read-Host "Title [$($s.title)]"
                $d = Read-Host "Description [$($s.description)]"
                $c = Read-Host "Command [$($s.command)]"
                $tg= Read-Host "Tags [$($s.tags -join ', ')] (space-separated)"
                if ($t)  { $s.title       = $t }
                if ($d)  { $s.description = $d }
                if ($c)  { $s.command     = $c }
                if ($tg) { $s.tags        = @($tg -split '\s+' | Where-Object { $_ }) }
            }
            $s.updated = Get-Date -Format "yyyy-MM-dd HH:mm"
            if (-not (_acta_save $data)) { return }
            Write-Host "Updated." -ForegroundColor Green
        }

        # ── list ─────────────────────────────────────────────────────────
        "list" {
            $data = _acta_load
            if ($null -eq $data) { return }
            if ($data.Count -eq 0) { Write-Host "No acta yet."; return }
            if ($p1 -eq "--tag" -and $p2) {
                $data = $data | Where-Object { $_.tags -contains $p2 }
                if (-not $data) { Write-Host "No acta with tag '$p2'."; return }
            }
            @($data) | ForEach-Object { _acta_print $_ }
        }

        # ── search ───────────────────────────────────────────────────────
        "search" {
            if (-not $p1) { Write-Host "Usage: acta search <text>" -ForegroundColor Yellow; return }
            $data = _acta_load
            if ($null -eq $data) { return }
            $results = $data | Where-Object {
                $s = $_
                @($s.title, $s.description, $s.command) + @($s.tags) | Where-Object { _acta_contains $_ $p1 }
            }
            if (-not $results) { Write-Host "No results for '$p1'."; return }
            @($results) | ForEach-Object { _acta_print $_ }
        }

        # ── run ──────────────────────────────────────────────────────────
        "run" {
            $data = _acta_load
            if ($null -eq $data) { return }
            if ($data.Count -eq 0) { Write-Host "No acta yet."; return }
            $split = _acta_split_continue $args2
            if ($split.rest.Count -eq 0) {
                $id = _acta_fzf_select $data
                if ($null -ne $id) { _acta_run_ids @($id) $data $false }
                return
            }
            $ids = _acta_parse_ids $split.rest
            if ($null -eq $ids) { return }
            if ($ids.Count -eq 0) { Write-Host "No valid IDs provided." -ForegroundColor Yellow; return }
            _acta_run_ids $ids $data $split.continue
        }

        # ── delete ───────────────────────────────────────────────────────
        "delete" {
            $data = _acta_load
            $chains = _acta_load_file $actaChains
            if ($null -eq $data -or $null -eq $chains) { return }
            if ($data.Count -eq 0) { Write-Host "No acta."; return }
            $wanted = $args2
            if ($args2.Count -eq 0) {
                $data | ForEach-Object {
                    Write-Host "[$($_.id)] $($_.title)" -ForegroundColor Cyan
                    Write-Host "    $($_.description)" -ForegroundColor Gray
                }
                Write-Host ""
                $wanted = @(Read-Host "ID to delete")
            }
            $ids = _acta_parse_ids $wanted
            if ($null -eq $ids) { return }
            if ($ids.Count -eq 0) { Write-Host "No valid IDs provided." -ForegroundColor Yellow; return }
            $deleted = [System.Collections.ArrayList]@()
            foreach ($id in ($ids | Select-Object -Unique)) {
                $s = $data | Where-Object { $_.id -eq $id }
                if (-not $s) { Write-Host "ID $id not found." -ForegroundColor Red; continue }
                $deleted.Add($s) | Out-Null
            }
            if ($deleted.Count -eq 0) { return }
            $gone = @($deleted | ForEach-Object { $_.id })
            if (-not (_acta_save @($data | Where-Object { $gone -notcontains $_.id }))) { return }
            foreach ($s in $deleted) {
                Write-Host "Deleted:" -ForegroundColor Green
                _acta_print $s
                $using = @($chains | Where-Object { $_.ids -contains $s.id } | ForEach-Object { "'$($_.name)'" })
                if ($using.Count) { Write-Host "Still a step of $($using -join ', '): that chain will stop there until you edit it." -ForegroundColor Yellow }
            }
        }

        # ── log ──────────────────────────────────────────────────────────
        "log" {
            if ($p1 -eq "clear") {
                if (-not (_acta_save_file $actaLogFile @())) { return }
                Write-Host "Log cleared." -ForegroundColor Green
                return
            }
            $log = _acta_load_file $actaLogFile
            if ($null -eq $log) { return }
            if ($log.Count -eq 0) { Write-Host "No log entries yet."; return }
            $log | ForEach-Object {
                $ok = if ($_.exit_code -eq 0) { "OK" } else { "FAIL($($_.exit_code))" }
                $color = if ($_.exit_code -eq 0) { "Green" } else { "Red" }
                Write-Host "$($_.timestamp) " -ForegroundColor DarkGray -NoNewline
                Write-Host "$ok " -ForegroundColor $color -NoNewline
                Write-Host "[$($_.acta_id)] $($_.title)" -ForegroundColor Cyan
            }
        }

        # ── chain ─────────────────────────────────────────────────────────
        "chain" {
            $chains = _acta_load_file $actaChains
            if ($null -eq $chains) { return }
            switch ($p1) {
                "add" {
                    $name = $p2; $desc = $p3
                    $rawids = if ($args2.Count -gt 3) { $args2[3..($args2.Count-1)] } else { @() }
                    if (-not $name -or -not $desc -or $rawids.Count -eq 0) {
                        Write-Host 'Usage: acta chain add "name" "description" id,id,id' -ForegroundColor Yellow; return
                    }
                    $ids = _acta_parse_ids $rawids
                    if ($null -eq $ids -or $ids.Count -eq 0) { return }
                    if ($chains | Where-Object { $_.name -eq $name }) {
                        Write-Host "Chain '$name' already exists. Use 'acta chain edit' to modify." -ForegroundColor Yellow; return
                    }
                    $chains.Add([PSCustomObject]@{
                        name        = $name
                        description = $desc
                        ids         = @($ids)
                        created     = (Get-Date -Format "yyyy-MM-dd HH:mm")
                    }) | Out-Null
                    if (-not (_acta_save_file $actaChains $chains)) { return }
                    Write-Host "Chain '$name' created ($($ids.Count) steps)." -ForegroundColor Green
                }
                "edit" {
                    if (-not $p2 -or $args2.Count -lt 3) {
                        Write-Host 'Usage: acta chain edit <name> [--name X] [--desc X] [--ids 1,4,7]' -ForegroundColor Yellow; return
                    }
                    $chain = $chains | Where-Object { $_.name -eq $p2 }
                    if (-not $chain) { Write-Host "Chain '$p2' not found." -ForegroundColor Red; return }
                    $flags = _acta_parse_flags $args2[2..($args2.Count-1)] @{
                        '--name' = 'single'; '--desc' = 'single'; '--ids' = 'multi'
                    }
                    if ($null -eq $flags) { return }
                    if ($flags.ContainsKey('--name')) {
                        $newName = $flags['--name']
                        if ($newName -ne $chain.name -and ($chains | Where-Object { $_.name -eq $newName })) {
                            Write-Host "Chain '$newName' already exists." -ForegroundColor Red; return
                        }
                        $chain.name = $newName
                    }
                    if ($flags.ContainsKey('--desc')) { $chain.description = $flags['--desc'] }
                    if ($flags.ContainsKey('--ids')) {
                        $ids = _acta_parse_ids $flags['--ids']
                        if ($null -eq $ids -or $ids.Count -eq 0) { return }
                        $chain.ids = @($ids)
                    }
                    if (-not (_acta_save_file $actaChains $chains)) { return }
                    Write-Host "Chain '$($chain.name)' updated." -ForegroundColor Green
                }
                "list" {
                    if ($chains.Count -eq 0) { Write-Host "No chains yet."; return }
                    $chains | ForEach-Object {
                        Write-Host "$($_.name)" -ForegroundColor Cyan -NoNewline
                        Write-Host " — $($_.description)" -ForegroundColor Gray
                        Write-Host "    steps: $($_.ids -join ' → ')" -ForegroundColor Yellow
                        Write-Host ""
                    }
                }
                "run" {
                    if (-not $p2) { Write-Host "Usage: acta chain run <name> [--continue]" -ForegroundColor Yellow; return }
                    $chain = $chains | Where-Object { $_.name -eq $p2 }
                    if (-not $chain) { Write-Host "Chain '$p2' not found." -ForegroundColor Red; return }
                    $data = _acta_load
                    if ($null -eq $data) { return }
                    Write-Host "Running chain: $($chain.name)" -ForegroundColor Cyan
                    _acta_run_ids @($chain.ids) $data (_acta_split_continue $args2).continue
                }
                "delete" {
                    if (-not $p2) { Write-Host "Usage: acta chain delete <name>" -ForegroundColor Yellow; return }
                    $new = [System.Collections.ArrayList]@()
                    $chains | Where-Object { $_.name -ne $p2 } | ForEach-Object { $new.Add($_) | Out-Null }
                    if ($new.Count -eq $chains.Count) { Write-Host "Chain '$p2' not found." -ForegroundColor Red; return }
                    if (-not (_acta_save_file $actaChains $new)) { return }
                    Write-Host "Chain '$p2' deleted." -ForegroundColor Green
                }
                default { Write-Host "Usage: acta chain <add|edit|list|run|delete>" -ForegroundColor Yellow }
            }
        }

        # ── export / import ──────────────────────────────────────────────
        "export" {
            if (-not (Test-Path -LiteralPath $actaFile)) { Write-Host "No acta yet."; return }
            $dest = if ($p1) { $p1 } else { ".\acta-export-$(Get-Date -Format 'yyyyMMdd-HHmm').json" }
            try {
                Copy-Item $actaFile $dest -ErrorAction Stop
                Write-Host "Exported to $dest" -ForegroundColor Green
            } catch { Write-Host "Export failed — $_" -ForegroundColor Red }
        }

        "import" {
            if (-not $p1) { Write-Host "Usage: acta import <file>" -ForegroundColor Yellow; return }
            if (-not (Test-Path -LiteralPath $p1)) { Write-Host "File not found: $p1" -ForegroundColor Red; return }
            $items = _acta_load_file (Resolve-Path -LiteralPath $p1).ProviderPath
            if ($null -eq $items) { return }
            $why = if ($items.Count -eq 0) { 'it has no snippets' } else { _acta_invalid $items }
            if ($why) { Write-Host "Not an acta export: $why. Nothing was changed." -ForegroundColor Red; return }
            $confirm = Read-Host "This will replace your current acta with $($items.Count) snippets. Continue? (y/n)"
            if ($confirm -ne "y") { Write-Host "Cancelled."; return }
            if (Test-Path -LiteralPath $actaFile) {
                $copy = "$actaFile.bak-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
                try { Copy-Item -LiteralPath $actaFile $copy -ErrorAction Stop }
                catch { Write-Host "Could not back up the current acta, so nothing was imported — $_" -ForegroundColor Red; return }
                Write-Host "Previous acta kept in $copy" -ForegroundColor DarkGray
            }
            if (-not (_acta_save $items)) { return }
            Write-Host "Imported $($items.Count) snippets from $p1" -ForegroundColor Green
        }

        # ── push / pull (git remote) ─────────────────────────────────────
        "push" {
            if (-not (_acta_git_ready)) { return }
            $files = @('acta.json', 'acta-log.json', 'acta-chains.json' | Where-Object { Test-Path -LiteralPath "$actaDir\$_" })
            if ($files.Count -eq 0) { Write-Host "Nothing to push yet."; return }
            if (-not (_acta_git add -- @files)) { Write-Host "Push failed: git add did not work." -ForegroundColor Red; return }
            & git -C $actaDir diff --cached --quiet -- @files
            if ($LASTEXITCODE -ne 0) {
                if (-not (_acta_git commit -m "acta: sync $(Get-Date -Format 'yyyy-MM-dd HH:mm')" -- @files)) {
                    Write-Host "Push failed: git commit did not work." -ForegroundColor Red; return
                }
            }
            if (_acta_git push) { Write-Host "Pushed." -ForegroundColor Green }
            else { Write-Host "Push failed. The commit stays in $actaDir." -ForegroundColor Red }
        }

        "pull" {
            if (-not (_acta_git_ready)) { return }
            if (_acta_git pull) { Write-Host "Pulled." -ForegroundColor Green }
            else { Write-Host "Pull failed." -ForegroundColor Red }
        }

        # ── help ─────────────────────────────────────────────────────────
        default {
            Write-Host "acta — command snippet manager"
            Write-Host ""
            Write-Host "  acta add `"title`" `"description`" `"command`" [tag1 tag2 ...]"
            Write-Host "  acta edit <id> [--title X] [--desc X] [--cmd X] [--tags a b c]   (no flags = interactive)"
            Write-Host "  acta list [--tag <tag>]"
            Write-Host "  acta search <text>"
            Write-Host "  acta run [id[,id,...]] [--continue]     (no id = fzf picker)"
            Write-Host "  acta delete [id[,id,...]]  (no id = interactive)"
            Write-Host "  acta log [clear]"
            Write-Host "  acta chain add|edit|list|run|delete"
            Write-Host "  acta chain run <name> [--continue]     (without it, stops at the first failure)"
            Write-Host "  acta chain edit <name> [--name X] [--desc X] [--ids 1,4,7]"
            Write-Host "  acta export [file]"
            Write-Host "  acta import <file>"
            Write-Host "  acta push / acta pull"
        }
    }
}
