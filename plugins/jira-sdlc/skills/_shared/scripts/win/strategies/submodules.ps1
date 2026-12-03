# strategies/submodules.ps1 — twin of strategies/submodules.sh: a parent repo
# holding its member repos as git submodules. Dot-sourced by repos.ps1, which
# provides $Root, $BaseBranch, $MembersCfg, $ListHeader and the helpers. One
# function per verb: s_<verb>. The bash twin carries the rationale.

function Test-Members {  # sets $script:Members, $script:Pinned, $script:Err; both lists empty on an error
    $script:Members = @(); $script:Pinned = @(); $script:Err = ''
    if (-not (Test-Path -LiteralPath (Join-Path $Root '.gitmodules'))) {
        $script:Err = 'JST_MEMBERS is set, but the project has no .gitmodules — list the submodule paths that take part in issues, or leave it empty for a single-repo project'
        return
    }
    $script:SubmodulesFailed = $false
    $all = @(@(Get-Submodules) | ForEach-Object { $_.Path })
    if ($script:SubmodulesFailed) { $script:Err = "git can't read .gitmodules"; return }
    $seen = @()
    foreach ($p in @($MembersCfg -split '\s+' | Where-Object { $_ })) {
        if ($seen -contains $p) { $script:Err = "JST_MEMBERS lists '$p' twice"; break }
        if ($all -notcontains $p) { $script:Err = "JST_MEMBERS lists '$p', which isn't a top-level submodule in .gitmodules"; break }
        $seen += $p
    }
    if ($script:Err) { return }
    $script:Members = $seen
    $script:Pinned = @($all | Where-Object { $seen -notcontains $_ })
}

function s_strategy {
    Test-Members
    Write-Output 'strategy=submodules'
    Write-Output "root=$Root"
    Write-Output "members=$($script:Members -join ' ')"
    Write-Output "pinned=$($script:Pinned -join ' ')"
    if ($script:Err) { Write-Output "error=$($script:Err)"; exit 2 }
}

function Get-MemberBase {  # .gitmodules branch, else DEFAULT_BASE_BRANCH; `branch = .` reads as `error`, as does a failed read (JSW-104)
    param([string]$Name)
    $b = (& git config -f (Join-Path $Root '.gitmodules') --get "submodule.$Name.branch" 2>$null)
    if ($LASTEXITCODE -gt 1) { return 'error' }   # git's 1 is "unset"
    $b = if ($b) { ([string]$b).Trim() } else { '' }
    if ($b -eq '.') { return 'error' }
    if (-not $b) { if ($BaseBranch) { return $BaseBranch } else { return '-' } }
    return $b
}

function s_list {
    Test-Members
    if ($script:Err) { Write-Output "error=$($script:Err)"; exit 2 }
    Write-Output $ListHeader
    $b = if ($BaseBranch) { $BaseBranch } else { '-' }
    # The root's own state, without its submodules (see the bash twin).
    Write-Output (Get-RepoRow '.' 'root' $b @('--ignore-submodules=all'))
    $rootUrl = (& git -C $Root remote get-url origin 2>$null)
    $rootUrl = if ($rootUrl) { ([string]$rootUrl).Trim() } else { '' }
    $script:SubmodulesFailed = $false
    $subs = @(Get-Submodules)
    if ($script:SubmodulesFailed) { Write-Output "error=git can't read .gitmodules"; exit 2 }
    foreach ($p in $script:Members) {
        $name = (@($subs | Where-Object { $_.Path -eq $p }) | Select-Object -First 1).Name
        $top = ''   # checked out: its own top level (see the bash twin)
        if (Test-Path -LiteralPath "$Root/$p" -PathType Container) {
            $top = (& git -C "$Root/$p" rev-parse --show-toplevel 2>$null)
            if ($LASTEXITCODE -ne 0) { Write-Output "error=git can't read $p's checkout"; exit 2 }
            $top = if ($top) { ([string]$top).Trim() } else { '' }
        }
        if ($top -eq "$Root/$p") {
            Write-Output (Get-RepoRow $p 'member' (Get-MemberBase $name) @())
        } else {
            $url = (& git config -f (Join-Path $Root '.gitmodules') --get "submodule.$name.url" 2>$null)
            $url = if ($url) { ([string]$url).Trim() } else { '' }
            $slug = Get-GhSlug (Resolve-SubUrl $rootUrl $url)
            if (-not $slug) { $slug = '-' }
            Write-Output (@($p, 'member', 'no', $slug, (Get-MemberBase $name), '-', '-', '-') -join "`t")
        }
    }
}

function s_prs { v_prs }

function s_gate { v_gate }

function s_conflicts { v_conflicts }
function s_resolutions { v_resolutions }
function s_since { v_since }


function s_provision { v_provision }
function s_sync      { v_sync }
function s_push      { v_push }
function s_open_prs  { v_open_prs }
function s_remove_check { v_remove_check }
function s_plan { v_plan }
function s_cut  { v_cut }
