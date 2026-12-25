# Runs on PowerShell 7 and on Windows PowerShell 5.1, always on temporary data:
#   pwsh -NoProfile -File tests/acta.tests.ps1
#   powershell -NoProfile -ExecutionPolicy Bypass -File tests/acta.tests.ps1

. (Join-Path (Split-Path $PSScriptRoot) 'acta.ps1')

$work = Join-Path ([System.IO.Path]::GetTempPath()) ("acta-tests-" + [guid]::NewGuid().ToString('N'))
$script:passed = 0
$script:failed = 0
$script:answer = 'y'
function Read-Host { return $script:answer }

function Check($name, $condition) {
    if ($condition) { $script:passed++; Write-Host "ok    $name" -ForegroundColor Green }
    else { $script:failed++; Write-Host "FAIL  $name" -ForegroundColor Red }
}

# A new, empty data directory
function Reset {
    $global:actaDir    = Join-Path $work ([guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory $global:actaDir | Out-Null
    $global:actaFile    = "$global:actaDir\acta.json"
    $global:actaLogFile = "$global:actaDir\acta-log.json"
    $global:actaChains  = "$global:actaDir\acta-chains.json"
}
# Everything a command prints, messages included
function Out($block) { return ((& $block *>&1 | Out-String -Width 400)) }
function Read($path) { return [System.IO.File]::ReadAllText($path) }
function Snippets { return @((ConvertFrom-Json (Read $actaFile)) | ForEach-Object { $_ }) }
function Log { return @((ConvertFrom-Json (Read $actaLogFile)) | ForEach-Object { $_ }) }

$saved = @($actaDir, $actaFile, $actaLogFile, $actaChains)
try {
    Reset
    acta add 'uno' 'año' 'Write-Output UNO' vm 6>$null
    $json = Read $actaFile
    Check 'one snippet is saved as a list'          ($json.TrimStart().StartsWith('['))
    Check 'one tag is saved as a list'              ($json -match '"tags":\s*\[\s*"vm"\s*\]')
    Check 'accents survive'                         (@(Snippets)[0].description -eq 'año')
    acta add 'dos' 'd' 'Write-Output DOS' 6>$null
    Check 'no tags is an empty list'                ((Read $actaFile) -match '"tags":\s*\[\s*\]')
    Check 'IDs are whole numbers'                   ((Read $actaFile) -match '"id":\s*2,')
    acta add 'tres' 'd' 'Write-Output TRES' a,b c 6>$null
    Check 'tags separated by commas or spaces'      ((@(Snippets)[2].tags -join ' ') -eq 'a b c')

    # A file that cannot be read is never overwritten
    Reset
    $broken = '[{"id":1,"title":"mine"},{"id":2,"title":"ot'
    [System.IO.File]::WriteAllText($actaFile, $broken)
    $said = Out { acta add 'new' 'd' 'x'; acta delete 1; acta edit 1 --title z; acta list; acta run 1 }
    Check 'a broken file is left as it was'         ((Read $actaFile) -eq $broken)
    Check 'and it says so'                          ($said -match 'Cannot read')
    [System.IO.File]::WriteAllText($actaFile, '')
    acta add 'new' 'd' 'x' 6>$null
    Check 'an empty file is not taken for no data'  ((Read $actaFile) -eq '')

    Reset
    acta add 'uno' 'd' 'x' 6>$null; acta add 'dos' 'd' 'x' 6>$null
    Check 'the previous version is kept'            (@(ConvertFrom-Json (Read "$actaFile.bak-prev")).Count -eq 1)
    Check 'no temporary file is left'               (-not (Test-Path "$actaFile.tmp"))

    # A deleted ID never comes back while something names it
    Reset
    acta add 'uno' 'd' 'Write-Output UNO' 6>$null; acta add 'dos' 'd' 'Write-Output DOS' 6>$null
    acta chain add 'c' 'd' 1,2 6>$null
    $said = Out { acta delete 2 }
    Check 'deleting warns about the chain'          ($said -match "step of 'c'")
    acta add 'other' 'd' 'Write-Output OTHER' 6>$null
    Check 'the ID in a chain is not reused'         (@(Snippets)[1].id -eq 3)
    $said = Out { acta chain run 'c' }
    Check 'the chain does not run another command'  ($said -match 'UNO' -and $said -notmatch 'OTHER' -and $said -match 'ID 2 not found')
    acta run 3 *>$null; acta delete 3 6>$null; acta add 'again' 'd' 'x' 6>$null
    Check 'the ID in the log is not reused'         (@(Snippets)[-1].id -eq 4)

    # Exit codes
    Reset
    acta add 'ok' 'd' 'Write-Output FINE' 6>$null
    acta add 'exit3' 'd' 'cmd /c exit 3' 6>$null
    acta add 'cmdlet' 'd' 'Get-Item C:\does-not-exist-acta' 6>$null
    acta add 'throws' 'd' 'throw "no"' 6>$null
    acta add 'vars' 'd' '$s = [pscustomobject]@{id=99;title="x"}; $result = 5; $code = 7; $ids = @()' 6>$null
    cmd /c exit 7
    foreach ($i in 1, 2, 3, 4, 5) { acta run $i *>$null }
    Check 'exit codes are the ones of each snippet' (((Log).exit_code -join ',') -eq '0,3,1,1,0')
    Check 'a snippet cannot change the log'         ((Log)[4].acta_id -eq 5 -and (Log)[4].title -eq 'vars')
    Check 'the output of a snippet can be piped'    ((acta run 1 6>$null) -eq 'FINE')

    # Sequences stop at the first failure
    acta chain add 'c' 'd' 2,1 6>$null
    $said = Out { acta chain run 'c' }
    Check 'a chain stops at the first failure'      ($said -notmatch 'FINE' -and $said -match 'Stopped at step 1 of 2')
    Check '--continue runs the rest'                ((Out { acta chain run 'c' --continue }) -match 'FINE')
    Check 'run stops too'                           ((Out { acta run 2,1 }) -notmatch 'FINE')
    Check 'run --continue does not'                 ((Out { acta run 2,1 --continue }) -match 'FINE')

    # Search is plain text
    Reset
    acta add 'path' 'd' 'cd C:\tools (x86)' Network 6>$null
    foreach ($q in 'C:\', '(x', 'TOOLS', 'netw') { Check "search finds $q" ((Out { acta search $q }) -match 'path') }
    Check 'search finds nothing for .*'             ((Out { acta search '.*' }) -match 'No results')

    # Import
    $before = Read $actaFile
    foreach ($bad in '{"hola":1}', '[]', 'no', '[{"id":1,"title":"a","command":"x"},{"id":1,"title":"b","command":"y"}]') {
        [System.IO.File]::WriteAllText("$actaDir\bad.json", $bad)
        acta import "$actaDir\bad.json" *>$null
        Check "import rejects $bad" ((Read $actaFile) -eq $before)
    }
    acta export "$actaDir\good.json" 6>$null
    acta add 'extra' 'd' 'x' 6>$null
    acta import "$actaDir\good.json" 6>$null
    Check 'import restores an export'               (@(Snippets).Count -eq 1)
    Check 'import keeps a copy'                     (@(Get-ChildItem "$actaDir\acta.json.bak-2*").Count -eq 1)
    $script:answer = 'n'; acta add 'extra' 'd' 'x' 6>$null; acta import "$actaDir\good.json" 6>$null; $script:answer = 'y'
    Check 'import asks first'                       (@(Snippets).Count -eq 2)

    # Delete and edit
    $script:answer = '1'; acta delete 6>$null; $script:answer = 'y'
    Check 'interactive delete'                      (@(Snippets).Count -eq 1)
    $id = @(Snippets)[0].id
    acta edit $id --title 'T' --tags uno 6>$null
    Check 'edit with flags'                         (@(Snippets)[0].title -eq 'T' -and (Read $actaFile) -match '"tags":\s*\[\s*"uno"\s*\]')

    # Sync, against a repository in the same temporary folder
    Check 'push without a repository is a failure'  ((Out { acta push }) -replace '\s+', ' ' -match 'not a git repository')
    $bare = Join-Path $work 'remote.git'
    git init -q --bare $bare
    git -C $actaDir init -q
    git -C $actaDir config user.email 'test@example.invalid'; git -C $actaDir config user.name 'test'
    $said = Out { acta push }
    Check 'push without a remote is a failure'      ($said -match 'Push failed' -and $said -notmatch 'Pushed\.')
    git -C $actaDir remote add origin $bare
    git -C $actaDir config push.autoSetupRemote true
    Check 'push after a failed push'                ((Out { acta push }) -match 'Pushed\.')
    Check 'push with nothing new'                   ((Out { acta push }) -match 'Pushed\.')
    Check 'only the data files are committed'       ((@(git -C $actaDir ls-files) -join ',') -match '^acta(-log|-chains)?\.json(,acta(-log|-chains)?\.json)*$')
    Check 'pull'                                    ((Out { acta pull }) -match 'Pulled\.')
    git -C $actaDir remote set-url origin (Join-Path $work 'missing.git')
    Check 'pull failing says so'                    ((Out { acta pull }) -match 'Pull failed')
} finally {
    $actaDir, $actaFile, $actaLogFile, $actaChains = $saved
    if (Test-Path $work) { Remove-Item -LiteralPath $work -Recurse -Force }
}

Write-Host ""
Write-Host "PowerShell $($PSVersionTable.PSVersion): $script:passed passed, $script:failed failed"
if ($script:failed) { exit 1 }
