# ask_rule.ps1 — Windows (PowerShell 5.1+) twin of ask_rule.sh: the "always ask" rule for the user's commands
# (Bash(*user.sh*)) in a project's Claude Code settings (stories-spec.md §11, D16; JSW-91). Same args, output, exit codes.
#
# Usage: pwsh -File ask_rule.ps1 write [<dir>]   add the rule to <dir>/.claude/settings.json's permissions.ask, once
#        pwsh -File ask_rule.ps1 check [<dir>]   `<OK|WARN>\t<detail>` (statuscheck's user_ask row)
# The settings file is rewritten through ConvertTo-Json on a write (its keys kept, its layout PowerShell's); a file that
# isn't a JSON object is never overwritten (exit 1).

$ErrorActionPreference = 'Stop'
$Rule = 'Bash(*user.sh*)'
. (Join-Path $PSScriptRoot '_jst_root.ps1')

$Verb = if ($args.Count -ge 1) { [string]$args[0] } else { '' }
if ($Verb -notin @('write', 'check')) { [Console]::Error.WriteLine('ask_rule: usage: ask_rule.sh write|check [<dir>]'); exit 2 }
$Dir = if ($args.Count -ge 2) { [string]$args[1] } else { '' }
if (-not $Dir) { try { $Dir = Get-JstRoot } catch { $Dir = '' } }
if (-not $Dir) { [Console]::Error.WriteLine('ask_rule: not inside a project (no .jst/ found): name the directory'); exit 2 }

# Has <file>: 0 the rule is in its permissions.ask, 1 not, 2 the file isn't a JSON object
function Test-Rule([string]$File) {
    try { $j = Get-Content -Raw -LiteralPath $File | ConvertFrom-Json } catch { return 2 }
    if ($null -eq $j -or $j -isnot [psobject] -or $j -is [array] -or $j -is [string] -or $j -is [ValueType]) { return 2 }
    $p = $j.PSObject.Properties['permissions']
    if (-not $p -or $null -eq $p.Value) { return 1 }
    $a = $p.Value.PSObject.Properties['ask']
    if (-not $a -or $a.Value -isnot [array]) { return 1 }
    if (@($a.Value) -contains $Rule) { return 0 }
    return 1
}

if ($Verb -eq 'check') {
    $bad = ''
    foreach ($f in @('.claude/settings.json', '.claude/settings.local.json')) {
        $p = Join-Path $Dir $f
        if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { continue }
        $rc = Test-Rule $p
        if ($rc -eq 0) { Write-Output "OK`t$Rule in $f's permissions.ask: every user.sh call (merge, land, the user's story decisions) asks you first"; exit 0 }
        if ($rc -eq 2) { $bad += " $f" }
    }
    if ($bad) { Write-Output "WARN`t$($bad.Substring(1)) isn't a JSON object, so the $Rule ask rule can't be read: fix it, then rerun jst-install" }
    else { Write-Output "WARN`tno $Rule rule in .claude/settings.json's permissions.ask: no skill pre-approves user.sh, but a broad Bash allow in your own settings would let a session run the user's merge and land unasked; rerun jst-install to write it" }
    exit 0
}

$f = Join-Path (Join-Path $Dir '.claude') 'settings.json'
$shown = "$Dir/.claude/settings.json"
if (-not (Test-Path -LiteralPath $f -PathType Leaf)) {
    New-Item -ItemType Directory -Force -Path (Join-Path $Dir '.claude') | Out-Null
    ([ordered]@{ permissions = [ordered]@{ ask = @($Rule) } } | ConvertTo-Json -Depth 20) | Set-Content -LiteralPath $f -Encoding utf8
    Write-Output "ask_rule=written $shown"; exit 0
}
$rc = Test-Rule $f
if ($rc -eq 0) { Write-Output "ask_rule=present $shown"; exit 0 }
if ($rc -eq 2) { [Console]::Error.WriteLine("ask_rule: $shown isn't a JSON object: left as it is (fix it, then run this again)"); exit 1 }
$j = Get-Content -Raw -LiteralPath $f | ConvertFrom-Json
$perm = $j.PSObject.Properties['permissions']
if ($perm -and $null -ne $perm.Value -and $perm.Value -isnot [psobject]) {
    [Console]::Error.WriteLine("ask_rule: $shown's permissions.ask isn't a list: left as it is (fix it, then run this again)"); exit 1
}
if (-not $perm -or $null -eq $perm.Value) { $j | Add-Member -NotePropertyName permissions -NotePropertyValue ([pscustomobject]@{}) -Force; $perm = $j.PSObject.Properties['permissions'] }
$ask = $perm.Value.PSObject.Properties['ask']
if ($ask -and $null -ne $ask.Value -and $ask.Value -isnot [array]) {
    [Console]::Error.WriteLine("ask_rule: $shown's permissions.ask isn't a list: left as it is (fix it, then run this again)"); exit 1
}
$list = @(); if ($ask -and $null -ne $ask.Value) { $list = @($ask.Value) }
$perm.Value | Add-Member -NotePropertyName ask -NotePropertyValue (@($list) + @($Rule)) -Force
($j | ConvertTo-Json -Depth 20) | Set-Content -LiteralPath $f -Encoding utf8
Write-Output "ask_rule=written $shown"
