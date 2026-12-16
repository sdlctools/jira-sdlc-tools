# stack-conf-cases.ps1 — jira-sdlc's PowerShell reader of stack.d/stack.conf (win/_jst_config.ps1's Read-JstStackConf,
# JSW-151) over a folder of cases, as check-contracts.sh runs it (scripts/lib/stack-conf-cases.sh writes each case's
# body to <dir>/<case>.conf). One line per case, `<case> <what it read>`: the canonical line every reader prints
# (members= base= production= bump= release=, lists comma-separated, none for empty) or `reads=invalid`; then
# `nofile <the refusal>` for a folder with no stack.conf.
#   pwsh -NoProfile -File scripts/lib/stack-conf-cases.ps1 <dir> <jira-sdlc's scripts/win>
param([string]$Dir, [string]$Lib)
. (Join-Path $Lib '_jst_config.ps1')
function Get-Canon($s) { if ($s) { return ($s -replace ' ', ',') } else { return 'none' } }
foreach ($f in Get-ChildItem -LiteralPath $Dir -Filter '*.conf' | Sort-Object Name) {
    $c = Read-JstStackConf $f.FullName 'stack.d/stack.conf'
    if ($c.Err) { "$($f.BaseName) reads=invalid" }
    else { "$($f.BaseName) members=$(Get-Canon $c.Members) base=$($c.Base) production=$($c.Prod) bump=$($c.Bump) release=$(Get-Canon $c.Release)" }
}
$c = Read-JstStackConf (Join-Path $Dir 'no-such-stack.conf') 'stack.d/stack.conf'
"nofile $($c.Err)"
