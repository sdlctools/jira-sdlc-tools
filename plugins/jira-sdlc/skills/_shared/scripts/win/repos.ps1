# repos.ps1 — Windows (PowerShell 5.1+) twin of repos.sh: the set of repos an
# issue's work spans, behind one front door. Same arguments, same stdout, same
# stderr, same exit codes; repos.sh carries the full rationale. Design:
# https://kantorv.github.io/jira-sdlc-tools/docs/submodules/repos-sh
#
# Usage: pwsh -File repos.ps1 <verb> [--branch <b>] [--state all|open]
#                                    [--base <b>] [--check]
#                                    [--add <p>] [--title <t>] [--body-file <f>]
#        pwsh -File repos.ps1 plan|cut <KEY> --role <role> [--add <p>] [--base <b>]
#
# Stories (JSW-72): --base naming an issue branch (a story's), or the root's
# parentbranch for --branch when there is no --base and it names one, is the
# base of every repo in the set; otherwise the root's is --base (default
# DEFAULT_BASE_BRANCH) and each member's its own. repos.sh says why.
#   strategy  key=value lines: strategy, root, members, pinned
#   list      tab-separated rows, header first:
#             repo role initialized slug base branch dirty ahead
#   prs       tab-separated PR rows: repo slug pr state base url
#   gate      phase, reason, root, members — then the prs table (with
#             members: review, land, review-landing, merged as repos.sh says
#             since JSW-88; phase
#             conflict pauses review, land and review-landing; with it a
#             sensitive= line, and unknown=prs|conflicts with a stop that
#             couldn't read the state)
#   conflicts dry-run merges of --branch with its base and each --against:
#             repo against result files sensitive recipe (clean, behind,
#             conflict, gitlink, error)
#   resolutions  the conflict-resolving merges on origin/--branch its base
#             lacks: repo commit by files (by agent or hand)
#   since     does an approval at --commit still cover origin/--branch in
#             --repo? verdict= (approved, resolution-review, full, error),
#             reason=, then commit kind (resolution, base-merge, merge, commit)
#   land      the lander (JSW-88): POSIX only, like the rest of the story machine
#   provision put members whose issue branch is on origin onto it (--add: scope growth)
#   sync      merge origin/<base> into each member on the issue branch
#   push      push every repo with work its origin lacks, members first
#   open-prs  one PR per repo that needs one, plus the PR-set section
#   remove-check  is this worktree safe to delete? rows, then safe=yes|no
#   plan      a story's features and their states: story=, branch=, then
#             `<KEY> <state> <reason>` per feature, then the story's line
#   cut       a ready feature's branch and worktree; a story's branch (--add
#             members), or its worktree once every feature merged
#
# Jira (plan, cut) is read through jira.ps1 in its own process, as --role. The
# checks set JST_JIRA_PS to a fake (jira.ps1 talks HTTPS to Atlassian's fixed
# host, which nothing on a test machine can stand in for); nothing else does.
#
# Exit 0 — ok. Exit 1 — a refusal (error=). Exit 2 —
# usage error (stderr only), or JST_MEMBERS is invalid (stdout ends with an
# `error=<reason>` line). Exit 4 — prs couldn't look up a repo, conflicts or
# resolutions couldn't read a row, or since couldn't read the branch.
#
# Unlike bash's $(...), an in-process PowerShell function that calls `exit`
# ends the whole script and drops output still being captured. So the verbs
# here compute first and exit only at the top, and an invalid JST_MEMBERS is
# reported before anything is captured.
#
# Writes with Write-Output, so a caller can capture it in-process with `&`
# (statuscheck.ps1 does) — unlike jira.ps1, which writes to [Console]::Out.

. (Join-Path $PSScriptRoot '_jst_root.ps1')
. (Join-Path $PSScriptRoot 'gh.ps1')   # Invoke-JstGh: gh with the project's GITHUB_PAT_TOKEN for one call (JST-331)

function Stop-Usage {
    param([string]$Message)
    [Console]::Error.WriteLine("repos: $Message")
    exit 2
}

$Verbs = 'strategy, list, prs, gate, conflicts, resolutions, since, land, provision, sync, push, open-prs, remove-check, plan, cut, next, story, advance, lease, record, refresh, dismiss, fixes, release-hold, merge, relink'
$Verb = if ($args.Count -gt 0) { [string]$args[0] } else { '' }
if (-not $Verb) { Stop-Usage "a verb is required — one of: $Verbs" }
if ($Verb -notin @('strategy', 'list', 'prs', 'gate', 'conflicts', 'resolutions', 'since', 'land', 'provision', 'sync', 'push', 'open-prs', 'remove-check', 'plan', 'cut', 'next', 'story', 'advance', 'lease', 'record', 'refresh', 'dismiss', 'fixes', 'release-hold', 'merge', 'relink')) { Stop-Usage "unknown verb '$Verb' — one of: $Verbs" }
# The story machine (next, story, advance, lease, record, refresh, dismiss, fixes, release-hold, the user's merge and relink, and the lander, land: stories-spec.md §13, Q6) is POSIX only
# for now: Linux and macOS.
if ($Verb -in @('next', 'story', 'advance', 'lease', 'record', 'refresh', 'dismiss', 'fixes', 'release-hold', 'merge', 'relink', 'land')) { Stop-Usage "$Verb is POSIX only for now (the story machine, stories-spec.md §13): run posix/repos.sh from bash on Linux or macOS" }
$OptBranch = ''; $OptState = 'all'; $OptBase = ''; $OptCheck = $false; $OptRole = ''; $OptKey = ''
$OptAdd = ''; $OptTitle = ''; $OptBody = ''; $OptAgainst = ''; $OptRepo = ''; $OptCommit = ''
$i = 1
while ($i -lt $args.Count) {
    $a = [string]$args[$i]
    if     ($a -eq '--branch')      { $OptBranch = [string]$args[$i + 1]; $i += 2 }
    elseif ($a -like '--branch=*')  { $OptBranch = $a.Substring(9); $i += 1 }
    elseif ($a -eq '--against')     { $OptAgainst += ' ' + [string]$args[$i + 1]; $i += 2 }
    elseif ($a -like '--against=*') { $OptAgainst += ' ' + $a.Substring(10); $i += 1 }
    elseif ($a -eq '--state')       { $OptState = [string]$args[$i + 1]; $i += 2 }
    elseif ($a -like '--state=*')   { $OptState = $a.Substring(8); $i += 1 }
    elseif ($a -eq '--base')        { $OptBase = [string]$args[$i + 1]; $i += 2 }
    elseif ($a -like '--base=*')    { $OptBase = $a.Substring(7); $i += 1 }
    elseif ($a -eq '--check')       { $OptCheck = $true; $i += 1 }
    elseif ($a -eq '--role')        { $OptRole = [string]$args[$i + 1]; $i += 2 }
    elseif ($a -like '--role=*')    { $OptRole = $a.Substring(7); $i += 1 }
    elseif ($a -eq '--repo')        { $OptRepo = [string]$args[$i + 1]; $i += 2 }
    elseif ($a -like '--repo=*')    { $OptRepo = $a.Substring(7); $i += 1 }
    elseif ($a -eq '--commit')      { $OptCommit = [string]$args[$i + 1]; $i += 2 }
    elseif ($a -like '--commit=*')  { $OptCommit = $a.Substring(9); $i += 1 }
    elseif ($a -eq '--add')         { $OptAdd = [string]$args[$i + 1]; $i += 2 }
    elseif ($a -like '--add=*')     { $OptAdd = $a.Substring(6); $i += 1 }
    elseif ($a -eq '--title')       { $OptTitle = [string]$args[$i + 1]; $i += 2 }
    elseif ($a -like '--title=*')   { $OptTitle = $a.Substring(8); $i += 1 }
    elseif ($a -eq '--body-file')   { $OptBody = [string]$args[$i + 1]; $i += 2 }
    elseif ($a -like '--body-file=*') { $OptBody = $a.Substring(12); $i += 1 }
    elseif (-not $a.StartsWith('-') -and $Verb -in @('plan', 'cut') -and -not $OptKey) { $OptKey = $a; $i += 1 }
    else { Stop-Usage "unknown argument '$a'" }
}
if ($Verb -in @('plan', 'cut')) {
    if ($OptKey -cnotmatch '^[A-Za-z][A-Za-z0-9]*-[0-9]+$') { Stop-Usage "$Verb needs an issue key (got '$OptKey')" }
    if (-not $OptRole) { Stop-Usage "$Verb needs --role <assigner|executor|reviewer>: Jira has no default credential" }
} elseif ($OptRole) { Stop-Usage '--role is for plan and cut only' }
if ($OptAdd -and $Verb -notin @('provision', 'cut')) { Stop-Usage '--add is for provision and cut only' }
if ($OptState -notin @('all', 'open')) { Stop-Usage "--state must be all or open (got '$OptState')" }
$Against = @(($OptAgainst -replace ',', ' ') -split '\s+' | Where-Object { $_ })
if ($Against.Count -gt 0 -and $Verb -ne 'conflicts') { Stop-Usage '--against is for conflicts only' }
if (($OptRepo -or $OptCommit) -and $Verb -ne 'since') { Stop-Usage '--repo and --commit are for since only' }

$Root = Get-JstRoot
if (-not $Root) { Stop-Usage 'not inside a git repository' }
$CfgDir = Join-Path $Root '.jst'

# Config through _jst_config.ps1, the one reader (local overrides team).
. (Join-Path $PSScriptRoot '_jst_config.ps1')
Initialize-JstConfig $Root
function Get-Cfg { param([string]$Name) Get-JstCfg $Name }

# --- helpers the strategies share ---------------------------------------------

function Get-GhSlug {  # OWNER/REPO, or $null when not github.com (statuscheck's rule)
    param([string]$Url)
    if ($Url -notmatch 'github\.com') { return $null }
    $s = $Url -replace '^.*?github\.com', ''
    $s = $s -replace '^:', ''
    $s = $s -replace '^/', ''
    $s = $s -replace '/$', ''
    $s = $s -replace '\.git$', ''
    if ($s -notmatch '^[^/]+/[^/]+$') { return $null }
    return $s
}

function Resolve-SubUrl {  # a .gitmodules URL, ./ and ../ resolved against the root's origin
    param([string]$Base, [string]$Url)
    if ($Url -notmatch '^\.\.?/') { return $Url }
    $b = $Base -replace '/$', ''
    $rel = $Url
    while ($true) {
        if ($rel.StartsWith('./')) { $rel = $rel.Substring(2) }
        elseif ($rel.StartsWith('../')) {
            $rel = $rel.Substring(3)
            if ($b.Contains('/')) { $b = $b.Substring(0, $b.LastIndexOf('/')) }
            elseif ($b.Contains(':')) { $b = $b.Substring(0, $b.IndexOf(':')) + ':' }
        }
        else { break }
    }
    if ($b.EndsWith(':')) { return "$b$rel" }
    return "$b/$rel"
}

function Get-Submodules {  # @{Name; Path} per top-level submodule, in .gitmodules order
    $gm = Join-Path $Root '.gitmodules'
    if (-not (Test-Path -LiteralPath $gm)) { return @() }
    $lines = @(& git config -f $gm --get-regexp '^submodule\..*\.path$' 2>$null)
    if ($LASTEXITCODE -gt 1) { $script:SubmodulesFailed = $true; return @() }   # git's 1 is "none" (JSW-104)
    return @($lines | ForEach-Object {
        if ([string]$_ -match '^submodule\.(.*)\.path (.*)$') { [pscustomobject]@{ Name = $Matches[1]; Path = $Matches[2] } }
    })
}

function Get-RepoRow {  # one `list` row for a checked-out repo
    param([string]$Path, [string]$Role, [string]$Base, [string[]]$StatusFlags)
    $dir = if ($Path -eq '.') { $Root } else { "$Root/$Path" }
    $url = (& git -C $dir config --get remote.origin.url 2>$null)   # the configured URL, not insteadOf's rewrite (see repos.sh)
    $slug = if ($LASTEXITCODE -eq 0 -and $url) { Get-GhSlug ([string]$url).Trim() } else { $null }
    if (-not $slug) { $slug = '-' }
    $branch = (& git -C $dir branch --show-current 2>$null)
    $branch = if ($branch) { ([string]$branch).Trim() } else { '(detached)' }
    $st = @(& git -C $dir status --porcelain @StatusFlags 2>$null)
    $dirty = if ($st.Count -gt 0 -and ($st -join '').Trim()) { 'yes' } else { 'no' }
    $ahead = (& git -C $dir rev-list --count '@{u}..HEAD' 2>$null)
    $ahead = if ($LASTEXITCODE -eq 0 -and $ahead) { ([string]$ahead).Trim() } else { '-' }
    return (@($Path, $Role, 'yes', $slug, $Base, $branch, $dirty, $ahead) -join "`t")
}

$ListHeader = (@('repo', 'role', 'initialized', 'slug', 'base', 'branch', 'dirty', 'ahead') -join "`t")
$BaseBranch = Get-Cfg 'DEFAULT_BASE_BRANCH'
$MembersCfg = Get-Cfg 'JST_MEMBERS'

$Strategy = if ($MembersCfg) { 'submodules' } else { 'single' }
. (Join-Path $PSScriptRoot "strategies/$Strategy.ps1")

# --- the PR verbs (prs, gate, land) -------------------------------------------
# Twins of repos.sh's: they work on the repo set, so a single repo is just a set
# without members. Same messages, byte for byte.

$PrsHeader = (@('repo', 'slug', 'pr', 'state', 'base', 'url') -join "`t")
$RootBase = if ($OptBase) { $OptBase } else { $BaseBranch }
$ErrFile = [System.IO.Path]::GetTempFileName()

function Get-FirstLine { param([string]$Path)
    $l = @(Get-Content -LiteralPath $Path -ErrorAction SilentlyContinue | Where-Object { $_.Trim() -ne '' }) | Select-Object -First 1
    if ($l) { return ([string]$l) } else { return '' } }

function Exit-With { param([int]$Code) Remove-Item -LiteralPath $ErrFile -Force -ErrorAction SilentlyContinue; exit $Code }

function Test-IssueBranch { param([string]$B) return ($B -cmatch '^(feature|hotfix)/[A-Za-z][A-Za-z0-9]*-[0-9]+(-|$)') }

# Set-Bases — the story base rule (the header): $StoryBase, the base of every repo in the set.
$StoryBase = ''
function Set-Bases {
    if ($OptBase) { if (Test-IssueBranch $OptBase) { $script:StoryBase = $OptBase }; return }
    $pb = (& git -C $Root config "branch.$($script:OptBranch).parentbranch" 2>$null)
    if ($LASTEXITCODE -gt 1) { Stop-Usage "git can't read branch.$($script:OptBranch).parentbranch, so its base can't be told (JSW-104)" }
    $pb = if ($pb) { ([string]$pb).Trim() } else { '' }
    if (Test-IssueBranch $pb) { $script:StoryBase = $pb; $script:RootBase = $pb }
}

function Use-Branch {
    if (-not $script:OptBranch) {
        $b = (& git -C $Root branch --show-current 2>$null)
        $script:OptBranch = if ($b) { ([string]$b).Trim() } else { '' }
    }
    if (-not $script:OptBranch) { Stop-Usage 'no branch: the root is on a detached HEAD — pass --branch <b>' }
    Set-Bases
}

function Assert-ValidSet {   # an invalid JST_MEMBERS: say so before anything is captured
    if (Get-Command Test-Members -ErrorAction SilentlyContinue) {
        Test-Members
        if ($script:Err) { Write-Output "error=$($script:Err)"; Exit-With 2 }
    }
}

# Stop-List <msg> — s_list can't read the set: the run ends (error=, exit 2); or, while Read-RepoSet reads it again
# mid-answer, a throw it turns into that answer's unknown (repos.sh's set_unknown, JSW-105).
$ListSoft = $false
function Stop-List { param([string]$Msg)
    if ($script:ListSoft) { throw "jst-list: $Msg" }
    Write-Output "error=$Msg"; exit 2
}

function Read-RepoSet {   # Get-RepoSet for an answer that is unknown when the set can't be read: $script:SetErr says why
    $script:SetErr = ''; $script:ListSoft = $true
    try { return @(Get-RepoSet) }
    catch { $script:SetErr = ([string]$_.Exception.Message) -replace '^jst-list: ', ''; return @() }
    finally { $script:ListSoft = $false }
}

function Get-RepoSet {   # @{Repo; Slug; Base; Role} per repo, root first (from s_list)
    $rows = @(s_list | Select-Object -Skip 1)
    return @($rows | ForEach-Object {
        $f = ([string]$_) -split "`t"
        $b = if ($script:StoryBase) { $script:StoryBase } elseif ($f[1] -eq 'root' -and $script:RootBase) { $script:RootBase } else { $f[4] }
        [pscustomobject]@{ Repo = $f[0]; Slug = $f[3]; Base = $b; Role = $f[1] }
    })
}

function Get-UrlEnc { param([string]$S) return ($S -replace '/', '%2F') }

function Get-PrRows {   # "pr`tstate`tbase`turl" per PR; $null on a gh error (message in $ErrFile)
    param([string]$Slug, [string]$Branch)
    $out = @()
    foreach ($n in 1, 2) {
        $out = @(Invoke-JstGh pr list -R $Slug --head $Branch --state all --json number,state,baseRefName,url `
                 --jq '.[] | [.number, .state, .baseRefName, .url] | @tsv' 2> $ErrFile)
        if ($LASTEXITCODE -ne 0) { return $null }
        $out = @($out | Where-Object { ([string]$_).Trim() -ne '' })
        if ($out.Count -gt 0) { break }
    }
    return ,$out
}

function Get-PrsTable {   # @{Lines; Rc} — the prs verb's output, computed in-process
    # $Set: the set a verb already read (gate: one read for the whole answer, JSW-107); else read here
    param($Set = $null)
    $lines = @($PrsHeader); $rc = 0
    $rs = if ($null -ne $Set) { @($Set) } else { @(Get-RepoSet) }
    foreach ($r in $rs) {
        if ($r.Slug -eq '-') {
            $lines += (@($r.Repo, '-', '-', 'error', '-', '-') -join "`t")
            [Console]::Error.WriteLine("repos: $($r.Repo): origin isn't a github.com remote, so its PRs can't be looked up")
            $rc = 4; continue
        }
        $rows = Get-PrRows $r.Slug $script:OptBranch
        if ($null -eq $rows) {
            $lines += (@($r.Repo, $r.Slug, '-', 'error', '-', '-') -join "`t")
            [Console]::Error.WriteLine("repos: $($r.Slug): $(Get-FirstLine $ErrFile)")
            $rc = 4; continue
        }
        if ($OptState -eq 'open') { $rows = @($rows | Where-Object { (([string]$_) -split "`t")[1] -eq 'OPEN' }) }
        if (@($rows).Count -eq 0) {
            $lines += (@($r.Repo, $r.Slug, '-', 'none', '-', '-') -join "`t")
        } else {
            foreach ($row in $rows) { $lines += "$($r.Repo)`t$($r.Slug)`t$row" }
        }
    }
    return [pscustomobject]@{ Lines = $lines; Rc = $rc }
}

function v_prs {
    Use-Branch; Assert-ValidSet
    $t = Get-PrsTable
    $t.Lines | ForEach-Object { Write-Output $_ }
    Exit-With $t.Rc
}

function Get-Effective {   # none | OPEN <n> | MERGED <n> | stop <reason>
    param([string[]]$Rows, [string]$Want)
    $Rows = @($Rows | Where-Object { $_ })
    if ($Rows.Count -eq 0) { return 'none' }
    $f0 = $Rows[0] -split "`t"
    $open = @($Rows | Where-Object { ($_ -split "`t")[3] -eq 'OPEN' })
    if ($open.Count -gt 1) { return "stop several OPEN PRs in $($f0[0])" }
    if ($open.Count -eq 1) {
        $o = $open[0] -split "`t"
        if ($Want -and $o[4] -ne $Want) { return "stop $($f0[1])#$($o[2]) targets '$($o[4])', but its base is '$Want'" }
        return "OPEN $($o[2])"
    }
    $m = @($Rows | Where-Object { ($_ -split "`t")[3] -eq 'MERGED' }) | Select-Object -First 1
    if ($m) { return "MERGED $(($m -split "`t")[2])" }
    $c = @($Rows | Where-Object { ($_ -split "`t")[3] -eq 'CLOSED' }) | Select-Object -First 1
    $cn = if ($c) { ($c -split "`t")[2] } else { '' }
    return "stop $($f0[1])#$cn was closed without merging — abandoned on purpose? Ask before reviewing or replacing it"
}

function Get-RepoPrRows { param($Lines, [string]$Repo)
    return @($Lines | Select-Object -Skip 1 | Where-Object { $f = ([string]$_) -split "`t"; $f[0] -eq $Repo -and $f[3] -ne 'none' }) }

function Get-TakesPart {   # no | pushed | error <message>
    param([string]$Slug, [string]$Base)
    Invoke-JstGh api "repos/$Slug/branches/$(Get-UrlEnc $script:OptBranch)" > $null 2> $ErrFile
    if ($LASTEXITCODE -ne 0) {
        if ((Get-Content -LiteralPath $ErrFile -Raw -ErrorAction SilentlyContinue) -match '404|Not Found') { return 'no' }
        return "error $(Get-FirstLine $ErrFile)"
    }
    $ahead = (Invoke-JstGh api "repos/$Slug/compare/$(Get-UrlEnc $Base)...$(Get-UrlEnc $script:OptBranch)" --jq .ahead_by 2> $ErrFile)
    if ($LASTEXITCODE -ne 0) { return "error $(Get-FirstLine $ErrFile)" }
    # a count GitHub didn't give is no count: unknown, never "nothing ahead" (JSW-107)
    $a = ([string]$ahead).Trim()
    if ($a -notmatch '^[0-9]+$') { return "error GitHub gave no ahead_by count ('$a')" }
    if ([int64]$a -gt 0) { return 'pushed' } else { return 'no' }
}

# --- conflicts (and the gate's pause): twins of repos.sh's --------------------------
# Dry-run merges with git merge-tree --write-tree (git 2.38+); only git runs, no GitHub API.

$ConflictsHeader = (@('repo', 'against', 'result', 'files', 'sensitive', 'recipe') -join "`t")
$ResolutionsHeader = (@('repo', 'commit', 'by', 'files') -join "`t")
$SinceHeader = (@('commit', 'kind') -join "`t")
$ZeroSha = '0000000000000000000000000000000000000000'

function Get-GitVersion {
    $v = (& git version 2>$null)
    if (-not $v) { return '' }
    $f = ([string]$v).Trim() -split '\s+'
    if ($f.Count -ge 3) { return $f[2] } else { return '' }
}

$GitV = ''
function Get-MergeTreeState {   # ok (git has merge-tree --write-tree, 2.38); old ($GitV its version); error: `git version`
    $v = @(& git version 2> $ErrFile)   # failed ($ErrFile), unknown, never an old git (see repos.sh's merge_tree_ok, JSW-105)
    if ($LASTEXITCODE -ne 0) { $script:GitV = ''; return 'error' }
    $f = ([string]($v | Select-Object -First 1)).Trim() -split '\s+'
    $script:GitV = if ($f.Count -ge 3) { $f[2] } else { '' }
    if ($script:GitV -notmatch '^(\d+)\.(\d+)') { return 'old' }
    $maj = [int]$Matches[1]; $min = [int]$Matches[2]
    if ($maj -gt 2 -or ($maj -eq 2 -and $min -ge 38)) { return 'ok' } else { return 'old' }
}

function Get-Short { param([string]$S) if ($S.Length -gt 12) { return $S.Substring(0, 12) } else { return $S } }

function Get-GitlinksMoved {   # @{path = sha} per member pointer <To> changed since <From>, whatever the ignore options say (JSW-104)
    param([string]$Dir, [string]$From, [string]$To)   # throws when git diff fails: its empty output is no answer
    $moved = [ordered]@{}
    $out = @(& git -C $Dir diff --raw --no-abbrev --no-renames --ignore-submodules=none $From $To 2> $ErrFile)
    if ($LASTEXITCODE -ne 0) { throw "git diff failed: $(Get-FirstLine $ErrFile)" }
    foreach ($l in $out) {
        $parts = ([string]$l) -split "`t", 2
        if ($parts.Count -lt 2) { continue }
        $m = $parts[0] -split ' '
        if ($m[0] -eq ':160000' -or $m[1] -eq '160000') { $moved[$parts[1]] = $m[3] }
    }
    return $moved
}

function Get-MissingOf {   # how many of the two commits <Dir> lacks (0, 1 or 2); $null when git fails (see repos.sh's missing_of)
    param([string]$Dir, [string]$A, [string]$B)
    $out = @("$A", "$B" | & git -C $Dir cat-file "--batch-check=%(objecttype)" 2>$null)
    if ($LASTEXITCODE -ne 0 -or $out.Count -ne 2) { return $null }
    return @($out | Where-Object { ([string]$_).Trim() -ne 'commit' }).Count
}

function Test-ContainsOther {   # one commit contains the other (a fast-forward), read in the member; $null when a git read
    param([string]$Member, [string]$A, [string]$B)   # or the fetch fails (see repos.sh's contains_other, JSW-104)
    if (-not (Test-Path -LiteralPath $Member -PathType Container)) { return $false }
    $top = (& git -C $Member rev-parse --show-toplevel 2>$null)
    if ($LASTEXITCODE -ne 0) { return $null }
    if (([string]$top).Trim() -ne $Member) { return $false }
    if ($A -eq $ZeroSha -or $B -eq $ZeroSha) { return $false }   # a pointer removed is a real conflict
    $miss = Get-MissingOf $Member $A $B
    if ($null -eq $miss) { return $null }
    if ($miss -gt 0) {
        & git -C $Member fetch -q origin 2>$null | Out-Null
        if ($LASTEXITCODE -ne 0) { return $null }
        $miss = Get-MissingOf $Member $A $B
        if ($null -eq $miss) { return $null }
        if ($miss -gt 0) { return $false }   # a commit its origin hasn't: never shown to contain
    }
    foreach ($pair in @(@($A, $B), @($B, $A))) {
        & git -C $Member merge-base --is-ancestor $pair[0] $pair[1] 2>$null
        if ($LASTEXITCODE -eq 0) { return $true }
        if ($LASTEXITCODE -ne 1) { return $null }
    }
    return $false
}

function Test-SensitivePath { param([string]$Path)   # a path a human resolves, grant or not (JSW-33)
    return ($Path -eq 'stack' -or $Path -like '.jst/*' -or $Path -like 'stack.d/*' -or $Path -like '.github/workflows/*' -or
            $Path -like 'migrations/*' -or $Path -like '*/migrations/*' -or
            $Path -ceq '.gitmodules' -or $Path -clike '*credential*' -or $Path -clike '*.pem')   # JSW-89: the one list (stories-spec.md §8)
}

function Get-FileMarks { param([string]$Dir, [string]$Mb, [string]$Path)   # 'sensitive', 'recipe <name>' or ''; throws when git fails
    if ($Path -match '(^|/)migrations/[0-9]{4}_[^/]*\.py$') {
        $at = @(& git -C $Dir ls-tree $Mb -- $Path 2> $ErrFile)
        if ($LASTEXITCODE -ne 0) { throw "git ls-tree failed: $(Get-FirstLine $ErrFile)" }   # never "absent" (JSW-104)
        if (-not ($at | Where-Object { $_ })) { return 'recipe migration-number' }   # both sides added it: renumber one
    }
    if (Test-SensitivePath $Path) { return 'sensitive' }
    return ''
}

function Get-AddedMigrations { param([string]$Dir, [string]$Mb, [string]$Side)   # numbered migrations <Side> added since the merge base; throws when git fails
    $out = @(& git -C $Dir diff-tree -r --name-only --no-renames --diff-filter=A $Mb $Side 2> $ErrFile)
    if ($LASTEXITCODE -ne 0) { throw "git diff-tree failed: $(Get-FirstLine $ErrFile)" }
    return @($out |
             Where-Object { ([string]$_) -cmatch '(^|/)migrations/[0-9]{4}_[^/]*\.py$' } | ForEach-Object { [string]$_ })
}

function Get-MigrationClashes {   # @(ours, theirs) pairs: one number, one folder, two names (JSW-36; see repos.sh's migration_clashes)
    param([string]$Dir, [string]$Mb, [string]$Ours, [string]$Theirs)   # case-sensitive, as git's paths and the bash port are
    $t = Get-AddedMigrations $Dir $Mb $Theirs
    $pairs = @()
    foreach ($o in (Get-AddedMigrations $Dir $Mb $Ours)) {
        $k = $o -creplace '_[^/]*$', ''
        foreach ($j in $t) { if (($j -creplace '_[^/]*$', '') -ceq $k -and $j -cne $o) { $pairs += , @($o, $j) } }
    }
    return , $pairs
}

function Get-Classify {   # "result`tfiles`tsensitive`trecipe" for merging <Theirs> into <Ours> (see repos.sh's classify)
    param([string]$Dir, [string]$Ours, [string]$Theirs, [string]$Kind)
    $mb = (& git -C $Dir merge-base $Ours $Theirs 2>$null)
    if ($LASTEXITCODE -ne 0 -or -not $mb) {
        return "error`t$($Ours -replace '^refs/remotes/', '') and $($Theirs -replace '^refs/remotes/', '') have no common history`t-`t-"
    }
    $mb = ([string]$mb).Trim()
    $out = @(& git -C $Dir merge-tree --write-tree --name-only --no-messages $Ours $Theirs 2> $ErrFile)
    $mrc = $LASTEXITCODE
    if ($mrc -eq 0) { $names = @() }
    elseif ($mrc -eq 1) { $names = @($out | Select-Object -Skip 1 | Where-Object { ([string]$_).Trim() -ne '' }) }
    else { return "error`tgit merge-tree failed: $(Get-FirstLine $ErrFile)`t-`t-" }
    # Every git read's exit status is checked: one that fails is an `error` row, never a clean or behind (JSW-104).
    try { return (Get-ClassifyRead $Dir $Ours $Theirs $Kind $mb $names) } catch { return "error`t$($_.Exception.Message)`t-`t-" }
}

function Get-ClassifyRead {   # Get-Classify past merge-tree: the pointers, the files' marks, the migration clashes
    param([string]$Dir, [string]$Ours, [string]$Theirs, [string]$Kind, [string]$mb, $names)
    $o = Get-GitlinksMoved $Dir $mb $Ours; $t = Get-GitlinksMoved $Dir $mb $Theirs
    $moved = @(foreach ($p in $t.Keys) { if ($o.Contains($p) -and $o[$p] -ne $t[$p]) { [pscustomobject]@{ Path = $p; A = $o[$p]; B = $t[$p] } } })
    $movedPaths = @($moved | ForEach-Object { $_.Path })
    $real = @(); $links = @()
    foreach ($p in $names) { if ($movedPaths -notcontains [string]$p) { $real += [string]$p } }
    foreach ($m in $moved) {
        $co = Test-ContainsOther "$Dir/$($m.Path)" $m.A $m.B
        if ($null -eq $co) { throw "$($m.Path): git can't tell whether one of its pointers contains the other" }
        if ($co) { $links += $m.Path } else { $real += $m.Path }
    }
    $sens = @(); $recipe = @()
    foreach ($p in $real) {
        $mk = Get-FileMarks $Dir $mb $p
        if ($mk -eq 'sensitive') { $sens += $p } elseif ($mk.StartsWith('recipe ')) { $recipe += "$($mk.Substring(7)):$p" }
    }
    foreach ($c in (Get-MigrationClashes $Dir $mb $Ours $Theirs)) {   # the same number under two names: a conflict git doesn't see
        foreach ($p in $c) { if ($real -cnotcontains $p) { $real += $p } }
        if ($recipe -cnotcontains "migration-number:$($c[0])") { $recipe += "migration-number:$($c[0])" }
    }
    foreach ($p in $links) { $recipe += "gitlink:$p" }
    $sc = if ($sens.Count -gt 0) { $sens -join ' ' } else { '-' }
    $rcp = if ($recipe.Count -gt 0) { $recipe -join ' ' } else { '-' }
    if ($real.Count -gt 0) { return "conflict`t$((@($real) + @($links)) -join ' ')`t$sc`t$rcp" }
    if ($links.Count -gt 0) { return "gitlink`t$($links -join ' ')`t-`t$rcp" }
    if ($Kind -eq 'base') {
        & git -C $Dir merge-base --is-ancestor $Theirs $Ours 2> $ErrFile
        if ($LASTEXITCODE -eq 1) { return "behind`t-`t-`t-" }
        if ($LASTEXITCODE -ne 0) { return "error`tgit merge-base failed: $(Get-FirstLine $ErrFile)`t-`t-" }
    }
    return "clean`t-`t-`t-"
}

function Get-ConflictRows {   # @{Rows; Rc; OldGit} — the conflicts table's rows (no header)
    param($Set, [string[]]$Only, [string[]]$AgainstList)   # $Set from the caller: v_gate's $root shadows $Root
    $rows = @(); $rc = 0
    $mt = Get-MergeTreeState
    $oldGit = if ($mt -eq 'old') { if ($script:GitV) { $script:GitV } else { 'unknown' } } else { '' }
    $gitErr = if ($mt -eq 'error') { "git version failed: $(Get-FirstLine $ErrFile)" } else { '' }
    foreach ($r in @($Set)) {
        if ($Only.Count -gt 0 -and $Only -notcontains $r.Repo) { continue }
        $dir = if ($r.Repo -eq '.') { $script:Root } else { "$($script:Root)/$($r.Repo)" }
        $ob = "origin/$($r.Base)"
        if ($oldGit) { $rows += "$($r.Repo)`t$ob`terror`tgit $oldGit has no merge-tree --write-tree (needs 2.38 or later)`t-`t-"; $rc = 4; continue }
        if ($gitErr) { $rows += "$($r.Repo)`t$ob`terror`t$gitErr`t-`t-"; $rc = 4; continue }
        if ($r.Repo -ne '.') {   # a member only, as the bash twin (the root's answer was read by nothing)
            $top = (& git -C $dir rev-parse --show-toplevel 2>$null)
            if (-not ($top -and ([string]$top).Trim() -eq $dir)) { $rows += "$($r.Repo)`t$ob`terror`tnot checked out here, so it can't be read`t-`t-"; $rc = 4; continue }
        }
        # One look at origin's branches, then one fetch of those that exist.
        $lsr = @(& git -C $dir ls-remote --heads origin 2> $ErrFile)
        if ($LASTEXITCODE -ne 0) { $rows += "$($r.Repo)`t$ob`terror`tcan't read origin's branches: $(Get-FirstLine $ErrFile)`t-`t-"; $rc = 4; continue }
        $heads = @($lsr | ForEach-Object { $f = ([string]$_) -split "`t"; if ($f.Count -ge 2) { $f[1] -replace '^refs/heads/', '' } })
        if ($heads -notcontains $script:OptBranch) {
            if ($r.Repo -ne '.') { continue }   # a member without the issue branch takes no part
            $rows += "$($r.Repo)`t$ob`terror`torigin has no $($script:OptBranch)`t-`t-"; $rc = 4; continue
        }
        $specs = @("+refs/heads/$($script:OptBranch):refs/remotes/origin/$($script:OptBranch)")
        if ($heads -contains $r.Base) { $specs += "+refs/heads/$($r.Base):refs/remotes/origin/$($r.Base)" }
        foreach ($a in $AgainstList) { if ($heads -contains $a) { $specs += "+refs/heads/${a}:refs/remotes/origin/$a" } }
        & git -C $dir fetch -q origin @specs 2> $ErrFile
        if ($LASTEXITCODE -ne 0) { $rows += "$($r.Repo)`t$ob`terror`tfetch failed: $(Get-FirstLine $ErrFile)`t-`t-"; $rc = 4; continue }
        if ($heads -contains $r.Base) {
            $res = Get-Classify $dir "refs/remotes/origin/$($script:OptBranch)" "refs/remotes/origin/$($r.Base)" 'base'
            $rows += "$($r.Repo)`t$ob`t$res"; if ($res.StartsWith("error`t")) { $rc = 4 }
        } else { $rows += "$($r.Repo)`t$ob`terror`torigin has no $($r.Base)`t-`t-"; $rc = 4 }
        foreach ($a in $AgainstList) {
            if ($a -eq $script:OptBranch) { continue }
            if ($heads -notcontains $a) {
                if ($r.Repo -ne '.') { continue }   # the other issue doesn't touch this member
                $rows += "$($r.Repo)`t$a`terror`torigin has no $a`t-`t-"; $rc = 4; continue
            }
            $res = Get-Classify $dir "refs/remotes/origin/$($script:OptBranch)" "refs/remotes/origin/$a" 'other'
            $rows += "$($r.Repo)`t$a`t$res"; if ($res.StartsWith("error`t")) { $rc = 4 }
        }
    }
    return [pscustomobject]@{ Rows = $rows; Rc = $rc; OldGit = $oldGit }
}

function v_conflicts {
    Use-Branch; Assert-ValidSet
    $c = Get-ConflictRows @(Get-RepoSet) @() $Against
    Write-Output $ConflictsHeader
    $c.Rows | ForEach-Object { Write-Output $_ }
    Exit-With $c.Rc
}

function v_resolutions {   # the conflict-resolving merges on origin/--branch its base lacks (see repos.sh's v_resolutions)
    Use-Branch; Assert-ValidSet   # every git read checked: one that fails is an error row (exit 4), never a shorter list (JSW-105)
    $set = @(Get-RepoSet); $rows = @(); $rc = 0
    Write-Output $ResolutionsHeader
    $mt = Get-MergeTreeState
    if ($mt -eq 'old') { Write-Output ".`t-`terror`tgit $($script:GitV) has no merge-tree --write-tree (needs 2.38 or later)"; Exit-With 4 }
    if ($mt -eq 'error') { Write-Output ".`t-`terror`tgit version failed: $(Get-FirstLine $ErrFile)"; Exit-With 4 }
    foreach ($r in $set) {
        $dir = if ($r.Repo -eq '.') { $script:Root } else { "$($script:Root)/$($r.Repo)" }
        if ($r.Repo -ne '.') {   # a member not checked out here is pinned: it takes no part in this worktree
            if (-not (Test-Path -LiteralPath "$dir/.git")) { continue }
            $top = @(& git -C $dir rev-parse --show-toplevel 2> $ErrFile)
            if ($LASTEXITCODE -ne 0) { $rows += "$($r.Repo)`t-`terror`tgit can't read its checkout: $(Get-FirstLine $ErrFile)"; $rc = 4; continue }
            if (([string]($top | Select-Object -First 1)).Trim() -ne $dir) { continue }
        }
        $lsr = @(& git -C $dir ls-remote --heads origin 2> $ErrFile)
        if ($LASTEXITCODE -ne 0) { $rows += "$($r.Repo)`t-`terror`tcannot read the branches of origin: $(Get-FirstLine $ErrFile)"; $rc = 4; continue }
        $heads = @($lsr | ForEach-Object { $f = ([string]$_) -split "`t"; if ($f.Count -ge 2) { $f[1] } })
        if ($heads -notcontains "refs/heads/$($script:OptBranch)") { continue }   # no part
        if ($heads -notcontains "refs/heads/$($r.Base)") { $rows += "$($r.Repo)`t-`terror`torigin has no $($r.Base)"; $rc = 4; continue }
        & git -C $dir fetch -q origin "+refs/heads/$($script:OptBranch):refs/remotes/origin/$($script:OptBranch)" `
            "+refs/heads/$($r.Base):refs/remotes/origin/$($r.Base)" 2> $ErrFile
        if ($LASTEXITCODE -ne 0) { $rows += "$($r.Repo)`t-`terror`tfetch failed: $(Get-FirstLine $ErrFile)"; $rc = 4; continue }
        $merges = @(& git -C $dir rev-list --merges "refs/remotes/origin/$($script:OptBranch)" "^refs/remotes/origin/$($r.Base)" 2> $ErrFile)
        if ($LASTEXITCODE -ne 0) { $rows += "$($r.Repo)`t-`terror`tgit rev-list failed: $(Get-FirstLine $ErrFile)"; $rc = 4; continue }
        foreach ($m in $merges) {
            $m = ([string]$m).Trim(); if (-not $m) { continue }
            $pl = @(& git -C $dir rev-list --parents -n 1 $m 2> $ErrFile)
            if ($LASTEXITCODE -ne 0 -or -not ([string]($pl | Select-Object -First 1)).Trim()) {
                $rows += "$($r.Repo)`t$m`terror`tgit rev-list can't read its parents: $(Get-FirstLine $ErrFile)"; $rc = 4; continue
            }
            $parents = @(([string]($pl | Select-Object -First 1)).Trim() -split ' ' | Select-Object -Skip 1)
            foreach ($p in @($parents | Select-Object -Skip 1)) {
                $res = Get-Classify $dir $parents[0] $p 'other'
                $f = $res -split "`t"
                if ($f[0] -eq 'conflict' -or $f[0] -eq 'gitlink') {
                    $body = @(& git -C $dir log -1 --format=%B $m 2> $ErrFile)   # never by=hand for a body not read
                    if ($LASTEXITCODE -ne 0) { $rows += "$($r.Repo)`t$m`terror`tgit log can't read its message: $(Get-FirstLine $ErrFile)"; $rc = 4; break }
                    $by = if (@($body | Where-Object { ([string]$_) -match '^Conflict-Resolved:' }).Count -gt 0) { 'agent' } else { 'hand' }
                    $rows += "$($r.Repo)`t$m`t$by`t$($f[1])"; break
                }
                if ($f[0] -eq 'error') { $rows += "$($r.Repo)`t$m`terror`t$($f[1])"; $rc = 4; break }
            }
        }
    }
    $rows | ForEach-Object { Write-Output $_ }
    Exit-With $rc
}

function Get-Since {   # @{Verdict; Reason; Rows; Rc} for v_since (see repos.sh's v_since): every git read checked, one
    param([string]$Dir, [string]$Base)   # that fails is verdict=error, never approved (JSW-105)
    $rows = @()
    $out = { param($v, $r, $c) @{ Verdict = $v; Reason = $r; Rows = $rows; Rc = $c } }
    $err = { param($what) @{ Verdict = 'error'; Reason = "${what}: $(Get-FirstLine $ErrFile)"; Rows = $rows; Rc = 4 } }
    $mt = Get-MergeTreeState
    if ($mt -eq 'old') { return (& $out 'error' "git $($script:GitV) has no merge-tree --write-tree (needs 2.38 or later)" 4) }
    if ($mt -eq 'error') { return (& $err 'git version failed') }
    & git -C $Dir fetch -q origin "+refs/heads/$($script:OptBranch):refs/remotes/origin/$($script:OptBranch)" `
        "+refs/heads/$($Base):refs/remotes/origin/$($Base)" 2> $ErrFile
    if ($LASTEXITCODE -ne 0) { return (& $out 'error' "fetch failed: $(Get-FirstLine $ErrFile)" 4) }
    $head = ([string](@(& git -C $Dir rev-parse --verify -q "refs/remotes/origin/$($script:OptBranch)^{commit}" 2> $ErrFile) | Select-Object -First 1)).Trim()
    if ($LASTEXITCODE -ne 0 -or -not $head) { return (& $err "git rev-parse can't read origin/$($script:OptBranch)") }
    $full = "origin/$($script:OptBranch) doesn't contain the approved $($script:OptCommit) (a rebase or a force push)"
    & git -C $Dir merge-base --is-ancestor $script:OptCommit $head 2> $ErrFile
    if ($LASTEXITCODE -eq 1) { return (& $out 'full' $full 0) }
    if ($LASTEXITCODE -ne 0) {   # git's failure, or a commit this clone hasn't (a force push that dropped it, before this clone fetched it)
        $why = Get-FirstLine $ErrFile
        & git -C $Dir rev-parse -q --verify "$($script:OptCommit)^{commit}" > $null 2> $ErrFile
        if ($LASTEXITCODE -eq 1) { return (& $out 'full' $full 0) }
        if ($LASTEXITCODE -eq 0) { return (& $out 'error' "git merge-base can't tell whether origin/$($script:OptBranch) contains $($script:OptCommit): $why" 4) }
        return (& $err "git rev-parse can't tell whether $($script:OptCommit) is here")
    }
    $others = 0; $resol = 0
    $list = @(& git -C $Dir rev-list --reverse $head "^$($script:OptCommit)" "^refs/remotes/origin/$Base" 2> $ErrFile)
    if ($LASTEXITCODE -ne 0) { return (& $err 'git rev-list failed') }
    foreach ($c in $list) {
        $c = ([string]$c).Trim(); if (-not $c) { continue }
        $pl = ([string](@(& git -C $Dir rev-list --parents -n 1 $c 2> $ErrFile) | Select-Object -First 1)).Trim()
        if ($LASTEXITCODE -ne 0 -or -not $pl) { return (& $err "${c}: git rev-list can't read its parents") }
        $parents = @($pl -split ' ' | Select-Object -Skip 1)
        if ($parents.Count -lt 2) { $rows += "$c`tcommit"; $others++; continue }
        $k = ''
        foreach ($p in @($parents | Select-Object -Skip 1)) {
            $f = (Get-Classify $Dir $parents[0] $p 'other') -split "`t"
            if ($f[0] -eq 'conflict' -or $f[0] -eq 'gitlink') { $k = 'resolution'; break }
            if ($f[0] -eq 'error') { return (& $out 'error' "$($c): $($f[1])" 4) }
        }
        if (-not $k) {
            $k = 'base-merge'
            foreach ($p in @($parents | Select-Object -Skip 1)) {
                & git -C $Dir merge-base --is-ancestor $p "refs/remotes/origin/$Base" 2> $ErrFile
                if ($LASTEXITCODE -eq 1) { $k = 'merge' }
                elseif ($LASTEXITCODE -ne 0) { return (& $err "${c}: git merge-base can't tell whether $(Get-Short $p) is on origin/$Base") }
            }
            if ($parents.Count -ne 2) { $k = 'merge' }   # an octopus
            if ($k -eq 'base-merge') {   # its tree is the clean merge's (merge-tree: 0 clean, 1 conflicts; else a failure)
                $t = @(& git -C $Dir merge-tree --write-tree $parents[0] $parents[1] 2> $ErrFile); $mrc = $LASTEXITCODE
                if ($mrc -gt 1) { return (& $err "${c}: git merge-tree failed") }
                $mine = ([string](@(& git -C $Dir rev-parse --verify -q "$c^{tree}" 2> $ErrFile) | Select-Object -First 1)).Trim()
                if ($LASTEXITCODE -ne 0 -or -not $mine) { return (& $err "${c}: git rev-parse can't read its tree") }
                if ($mrc -ne 0 -or $t.Count -eq 0 -or ([string]$t[0]).Trim() -ne $mine) { $k = 'merge' }
            }
        }
        $rows += "$c`t$k"
        if ($k -eq 'resolution') { $resol++ } elseif ($k -eq 'merge') { $others++ }
    }
    if ($others -gt 0) { return (& $out 'full' "$others commit(s) since the approval no review read (a commit, or a merge that isn't a clean one of origin/$Base)" 0) }
    if ($resol -gt 0) { return (& $out 'resolution-review' "$resol conflict-resolving merge(s) since the approval, the rest clean merges of origin/$Base" 0) }
    if ($head.StartsWith($script:OptCommit)) { return (& $out 'approved' "origin/$($script:OptBranch) is the approved commit" 0) }
    return (& $out 'approved' "only clean merges of origin/$Base since the approval" 0)
}

function v_since {   # does an approval at --commit still cover origin/--branch in --repo (see repos.sh's v_since)
    Use-Branch; Assert-ValidSet
    if (-not $script:OptRepo) { Stop-Usage 'since needs --repo <path> (. for the root)' }
    if ($script:OptCommit -cnotmatch '^[0-9a-f]{7,40}$') { Stop-Usage "since needs --commit <sha> (got '$($script:OptCommit)')" }
    $r = @(Get-RepoSet) | Where-Object { $_.Repo -eq $script:OptRepo } | Select-Object -First 1
    if (-not $r) { Stop-Usage "--repo '$($script:OptRepo)' is not one of this project's repos" }
    $dir = if ($r.Repo -eq '.') { $script:Root } else { "$($script:Root)/$($r.Repo)" }
    $res = Get-Since $dir $r.Base
    Write-Output "verdict=$($res.Verdict)"
    Write-Output "reason=$($res.Reason)"
    Write-Output $SinceHeader
    $res.Rows | ForEach-Object { Write-Output $_ }
    Exit-With $res.Rc
}

function Write-GateGo {   # a phase that would start a review or a merge: conflict instead when a repo conflicts with its base
    param([string]$Phase, [string]$Reason, [string]$RootState, [string]$Members, $Lines, [string[]]$Check, $Set)
    $c = Get-ConflictRows $Set $Check @()
    if ($c.OldGit) { Write-Gate $Phase "$Reason (conflicts not checked: git $($c.OldGit) has no merge-tree --write-tree, needs 2.38)" $RootState $Members $Lines }
    if ($c.Rc -ne 0) {
        $e = @($c.Rows | Where-Object { (([string]$_) -split "`t")[2] -eq 'error' }) | Select-Object -First 1
        $f = ([string]$e) -split "`t"
        Write-Gate 'stop' "conflicts unknown for $($f[0]): $($f[3]) — unknown is not none" $RootState $Members $Lines 'unknown=conflicts'
    }
    $said = @(foreach ($row in $c.Rows) {
        $f = ([string]$row) -split "`t"
        if ($f[2] -eq 'conflict') { $repo = if ($f[0] -eq '.') { 'the root' } else { $f[0] }; "conflicts with $($f[1]) in ${repo}: $($f[3])" }
    }) -join '; '
    if ($said) {
        $sens = @(foreach ($row in $c.Rows) {
            $f = ([string]$row) -split "`t"
            if ($f[2] -eq 'conflict' -and $f[4] -ne '-') { foreach ($x in ($f[4] -split ' ')) { if ($x) { "$($f[0]):$x" } } }
        }) -join ' '
        Write-Gate 'conflict' $said $RootState $Members $Lines "sensitive=$sens"
    }
    Write-Gate $Phase $Reason $RootState $Members $Lines
}

# $Extra: one more key=value line after members= (sensitive= with conflict, unknown= with a stop that couldn't read the state).
function Write-Gate { param([string]$Phase, [string]$Reason, [string]$RootState, [string]$Members, $Lines, [string]$Extra = '')
    Write-Output "phase=$Phase"; Write-Output "reason=$Reason"; Write-Output "root=$RootState"; Write-Output "members=$Members"
    if ($Extra) { Write-Output $Extra }
    $Lines | ForEach-Object { Write-Output $_ }
    Exit-With 0
}

function v_gate {
    Use-Branch; Assert-ValidSet
    $set = @(Get-RepoSet)
    $t = Get-PrsTable $set   # one read of the set for the whole gate
    if ($t.Rc -ne 0) {
        $bad = @($t.Lines | Select-Object -Skip 1 | Where-Object { (([string]$_) -split "`t")[3] -eq 'error' } | ForEach-Object { (([string]$_) -split "`t")[0] }) -join ' '
        Write-Gate 'stop' "PRs unknown for: $bad — gh failed; unknown is not none" 'unknown' 'unknown' $t.Lines 'unknown=prs'
    }
    $root = 'none'; $rootN = ''; $stop = ''; $stopExtra = ''; $openM = @(); $mergedM = @(); $nPart = 0
    foreach ($r in $set) {
        # A member's base unreadable from .gitmodules (Get-MemberBase's 'error': a read that failed, or `branch = .`) is
        # no base to judge its PRs or its commits ahead against: unknown, never a stop that names 'error' (JSW-107).
        if ($r.Base -eq 'error') {
            if (-not $stop) { $stop = "$($r.Repo): its base can't be read from .gitmodules, so its PRs and commits can't be judged against it — unknown is not none"; $stopExtra = 'unknown=prs' }
            continue
        }
        $eff = Get-Effective (Get-RepoPrRows $t.Lines $r.Repo) $r.Base
        $word = ($eff -split ' ', 2)[0]
        if ($word -eq 'stop') { if (-not $stop) { $stop = $eff.Substring(5) }; continue }
        if ($r.Role -eq 'root') {
            $root = $word.ToLower(); $rootN = if ($eff.Contains(' ')) { ($eff -split ' ', 2)[1] } else { $eff }
            continue
        }
        if ($word -eq 'OPEN') { $openM += $r.Repo; $nPart++ }
        elseif ($word -eq 'MERGED') { $mergedM += $r.Repo; $nPart++ }
        else {
            $tp = Get-TakesPart $r.Slug $r.Base
            if ($tp -eq 'pushed') { if (-not $stop) { $stop = "$($r.Repo) has commits on $($script:OptBranch) ahead of $($r.Base), but no PR — pushed, no PR" } }
            elseif ($tp.StartsWith('error')) { if (-not $stop) { $stop = "could not tell whether $($r.Repo) takes part: $($tp.Substring(6)) — unknown is not none"; $stopExtra = 'unknown=prs' } }
        }
    }
    $members = 'n/a'
    if (@($set | Where-Object { $_.Role -eq 'member' }).Count -gt 0) {
        if ($openM.Count -gt 0 -and $mergedM.Count -gt 0) { $members = 'mixed' }
        elseif ($openM.Count -gt 0) { $members = 'open' }
        elseif ($mergedM.Count -gt 0) { $members = 'merged' }
        else { $members = 'none' }
    }
    $o = $openM -join ' '; $m = $mergedM -join ' '

    if ($stop) { Write-Gate 'stop' $stop $root $members $t.Lines $stopExtra }
    if ($nPart -eq 0) {
        if ($root -eq 'none')   { Write-Gate 'none' "no PR on $($script:OptBranch) in any repo" $root $members $t.Lines }
        if ($root -eq 'open')   { Write-GateGo 'review' "PR #$rootN open" $root $members $t.Lines @('.') $set }
        if ($root -eq 'merged') { Write-Gate 'merged' "PR #$rootN merged" $root $members $t.Lines }
    }
    # The pause checks the repos whose merge is still ahead: the root, and each member whose PR is open. The root's
    # own PR, open beside them, merges last, after the lander (JSW-88, item 168).
    if ($openM.Count -gt 0) {
        if ($root -eq 'none' -or $root -eq 'open') {
            $mm = if ($m) { " (merged: $m)" } else { '' }
            $last = if ($root -eq 'open') { "; the root PR #$rootN merges last, after the lander" } else { '' }
            Write-GateGo 'review' "member PRs open: $o$mm$last" $root $members $t.Lines (@('.') + $openM) $set
        }
        Write-Gate 'stop' "the root PR #$rootN is $root while member PRs are still open ($o) — it lands only after they merge" $root $members $t.Lines
    }
    # Every member PR merged: their pointers on the root's base (landed), on its branch (staged), or not yet.
    $gp = Get-GatePointers $set $t.Lines
    if ($gp.StartsWith('unknown')) { Write-Gate 'stop' "the members' pointers unknown: $($gp.Substring(8)) — unknown is not none" $root $members $t.Lines 'unknown=prs' }
    $tail = $script:OptBranch -replace '^[^/]*/', ''
    $key = if ($tail -match '^([A-Za-z][A-Za-z0-9]*-[0-9]+)') { $Matches[1] } else { '' }
    if ($root -eq 'open' -and $gp -ne 'none') {
        $cl = ([string](Get-Classify $script:Root "refs/remotes/origin/$($script:OptBranch)" "refs/remotes/origin/$($script:RootBase)" 'base')) -split "`t"
        if ($cl[0] -eq 'gitlink') {
            Write-Gate 'land' "every member PR is merged ($m); another landing moved a pointer the root PR #$rootN moves too — the lander re-lands it: repos.sh land $key" $root $members $t.Lines
        }
        if ($cl[0] -eq 'error') {   # never review-landing on a read that failed (JSW-105)
            Write-Gate 'stop' "conflicts unknown for .: $($cl[1]) — unknown is not none" $root $members $t.Lines 'unknown=conflicts'
        }
        Write-GateGo 'review-landing' "every member PR is merged ($m) and its pointer is on the root PR #$rootN's branch — merge it last" $root $members $t.Lines @('.') $set
    }
    if ($gp -eq 'landed') { Write-Gate 'merged' "every member PR is merged ($m) and its pointer landed on $($script:RootBase)" $root $members $t.Lines }
    Write-Gate 'land' "every member PR is merged ($m); the workspace's pointers to land: repos.sh land $key" $root $members $t.Lines
}

# landed | staged | none | unknown <why>: where the merged member PRs' merge commits are recorded (see repos.sh's gate_pointers).
# Every git read checked: one that fails is unknown, never "not there" (JSW-105).
function Get-GatePointers { param($Set, $Lines)
    # The root's base and branch as origin has them now: a ref origin hasn't records no pointer (never a stale one).
    $lsr = @(& git -C $script:Root ls-remote --heads origin 2> $ErrFile)
    if ($LASTEXITCODE -ne 0) { return "unknown can't read the root's branches on origin: $(Get-FirstLine $ErrFile)" }
    $heads = @($lsr | ForEach-Object { $f = ([string]$_) -split "`t"; if ($f.Count -ge 2) { $f[1] } })
    $has = @()
    foreach ($b in @($script:RootBase, $script:OptBranch)) {
        if ($heads -cnotcontains "refs/heads/$b") { continue }
        $has += $b
        & git -C $script:Root fetch -q origin "+refs/heads/${b}:refs/remotes/origin/$b" 2> $ErrFile | Out-Null
        if ($LASTEXITCODE -ne 0) { return "unknown the root's fetch of $b failed: $(Get-FirstLine $ErrFile)" }
    }
    $landed = $true; $staged = $true
    foreach ($r in @($Set | Where-Object { $_.Role -eq 'member' })) {
        $eff = Get-Effective (Get-RepoPrRows $Lines $r.Repo) $r.Base
        if (-not $eff.StartsWith('MERGED')) { continue }
        $n = $eff.Substring(7)
        if ($r.Slug -eq '-') { return "unknown $($r.Repo): its origin's GitHub repo can't be read, so its PR's merge commit can't be" }
        $mc = (Invoke-JstGh pr view $n -R $r.Slug --json mergeCommit --jq .mergeCommit.oid 2> $ErrFile)
        if ($LASTEXITCODE -ne 0) { return "unknown $($r.Slug)#${n}: $(Get-FirstLine $ErrFile)" }
        $mc = ([string]$mc).Trim()
        if (-not $mc -or $mc -eq 'null') { return "unknown $($r.Slug)#${n}: GitHub gave no merge commit" }
        $md = "$($script:Root)/$($r.Repo)"
        if (-not (Test-Path -LiteralPath "$md/.git")) { return "unknown $($r.Repo) isn't checked out here" }
        $top = @(& git -C $md rev-parse --show-toplevel 2> $ErrFile)
        if ($LASTEXITCODE -ne 0) { return "unknown $($r.Repo): git can't read its checkout: $(Get-FirstLine $ErrFile)" }
        if (([string]($top | Select-Object -First 1)).Trim() -ne $md) { return "unknown $($r.Repo) isn't checked out here" }
        foreach ($which in @('base', 'branch')) {
            $b = if ($which -eq 'base') { $script:RootBase } else { $script:OptBranch }
            $p = ''
            if ($has -ccontains $b) {
                $lt = @(& git -C $script:Root ls-tree "refs/remotes/origin/$b" -- $r.Repo 2> $ErrFile)
                if ($LASTEXITCODE -ne 0) { return "unknown git ls-tree can't read $($r.Repo)'s pointer on origin/${b}: $(Get-FirstLine $ErrFile)" }
                foreach ($l in $lt) { $f = ([string]$l) -split '\s+'; if ($f[0] -eq '160000') { $p = $f[2] } }
            }
            $ok = $false   # no pointer: nothing there. Else the lander's proof (land_shape_contains): fetched once when missing
            if ($p) {
                $co = Test-PointerContains $r.Repo $mc $p
                if ($null -eq $co) { return "unknown $($script:LsErr)" }
                $ok = $co
            }
            if (-not $ok) { if ($which -eq 'base') { $landed = $false } else { $staged = $false } }
        }
    }
    if ($landed) { return 'landed' } elseif ($staged) { return 'staged' } else { return 'none' }
}

$LsErr = ''
function Get-MissingCount { param([string]$Dir, [string]$A, [string]$B)   # twin of land.sh's land_missing; $null when git fails ($ErrFile)
    $out = @("$A", "$B" | & git -C $Dir cat-file "--batch-check=%(objecttype)" 2> $ErrFile)
    if ($LASTEXITCODE -ne 0) { return $null }
    if ($out.Count -ne 2) { Set-Content -LiteralPath $ErrFile -Value "git cat-file answered for $($out.Count) of 2 commits"; return $null }
    return @($out | Where-Object { ([string]$_).Trim() -ne 'commit' }).Count
}

function Test-PointerContains {   # does <B> contain <A> in member <Repo>? twin of land.sh's land_shape_contains: $true (git
    param([string]$Repo, [string]$A, [string]$B)   # proves it), $false (git's no, or a commit still missing after a fetch
    $m = "$($script:Root)/$Repo"; $a12 = Get-Short $A; $b12 = Get-Short $B   # that worked), $null unknown ($script:LsErr)
    $miss = Get-MissingCount $m $A $B
    if ($null -eq $miss) { $script:LsErr = "${Repo}: git can't tell whether $a12 and $b12 are here: $(Get-FirstLine $ErrFile)"; return $null }
    if ($miss -ne 0) {
        & git -C $m fetch -q origin 2>$null | Out-Null
        if ($LASTEXITCODE -ne 0) { $script:LsErr = "${Repo}: a commit isn't here and its fetch failed, so whether $b12 contains $a12 can't be read"; return $null }
        $miss = Get-MissingCount $m $A $B
        if ($null -eq $miss) { $script:LsErr = "${Repo}: git can't tell whether $a12 and $b12 are here: $(Get-FirstLine $ErrFile)"; return $null }
        if ($miss -ne 0) { return $false }
    }
    & git -C $m merge-base --is-ancestor $A $B 2> $ErrFile
    if ($LASTEXITCODE -eq 0) { return $true }
    if ($LASTEXITCODE -eq 1) { return $false }
    $script:LsErr = "${Repo}: git merge-base can't tell whether $b12 contains ${a12}: $(Get-FirstLine $ErrFile)"; return $null
}

function Test-IsCheckedOut { param([string]$Path)   # $script:Root: a caller's $root (v_gate's) shadows it
    $top = (& git -C "$($script:Root)/$Path" rev-parse --show-toplevel 2>$null)
    return ($top -and ([string]$top).Trim() -eq "$($script:Root)/$Path") }

# --- the executor's verbs (provision, sync, push, open-prs) --------------------

function Stop-Run { param([string]$Message) Write-Output "error=$Message"; Exit-With 1 }

function Test-OnBranch { param([string]$Dir)
    $b = (& git -C $Dir branch --show-current 2>$null)
    return ($b -and ([string]$b).Trim() -eq $script:OptBranch) }

function Get-Members { param($Set) return @($Set | Where-Object { $_.Role -eq 'member' }) }

function Test-RemoteBranch { param([string]$Dir)
    & git -C $Dir ls-remote --exit-code --heads origin $script:OptBranch > $null 2>&1
    return ($LASTEXITCODE -eq 0) }

function Get-OwnBase { param([string]$Repo)   # the member's own base (list's base column), whatever the story rule says
    foreach ($l in @(s_list | Select-Object -Skip 1)) { $f = ([string]$l) -split "`t"; if ($f[0] -eq $Repo) { return $f[4] } }
    return '' }

function Add-StoryToMember { param([string]$Repo, [string]$Story)   # push the story's branch to the member's origin, from its own base
    $own = Get-OwnBase $Repo; $d = "$Root/$Repo"
    & git -C $d fetch -q origin $own 2> $ErrFile
    if ($LASTEXITCODE -ne 0) { Stop-Run "${Repo}: can't fetch origin/${own}: $(Get-FirstLine $ErrFile)" }
    & git -C $d push -q origin "refs/remotes/origin/${own}:refs/heads/$Story" 2> $ErrFile
    if ($LASTEXITCODE -ne 0) { Stop-Run "${Repo}: can't push the story's branch ${Story}: $(Get-FirstLine $ErrFile)" }
}

function v_provision {

    Use-Branch; Assert-ValidSet
    $set = @(Get-RepoSet); $mem = Get-Members $set
    if ($mem.Count -eq 0) { Write-Output 'provisioned='; Write-Output 'pinned='; Exit-With 0 }
    if (-not (Test-OnBranch $Root)) {
        $c = (& git -C $Root branch --show-current 2>$null); $c = if ($c) { ([string]$c).Trim() } else { '' }
        Stop-Run "run provision from the issue worktree, on $($script:OptBranch) (the root is on '$c')"
    }
    $adds = @(($OptAdd -replace ',', ' ') -split '\s+' | Where-Object { $_ })
    foreach ($a in $adds) { if (-not (@($mem | Where-Object { $_.Repo -eq $a }).Count)) { Stop-Run "--add ${a}: not a member (JST_MEMBERS lists the members)" } }
    & git -C $Root submodule update -q --init --recursive 2> $ErrFile
    if ($LASTEXITCODE -ne 0) { Stop-Run "submodule update failed: $(Get-FirstLine $ErrFile)" }
    $prov = @(); $pin = @()
    foreach ($r in $mem) {
        $d = "$Root/$($r.Repo)"
        if (($adds -contains $r.Repo) -and -not (Test-RemoteBranch $d)) {
            if ($script:StoryBase) {   # the story grows into this member: its branch, from the member's own base
                & git -C $d ls-remote --exit-code --heads origin $r.Base > $null 2>&1
                if ($LASTEXITCODE -ne 0) { Add-StoryToMember $r.Repo $r.Base }
            }
            & git -C $d fetch -q origin $r.Base 2> $ErrFile
            if ($LASTEXITCODE -ne 0) { Stop-Run "$($r.Repo): can't fetch origin/$($r.Base): $(Get-FirstLine $ErrFile)" }
            & git -C $d switch -q -c $script:OptBranch "origin/$($r.Base)" 2> $ErrFile
            if ($LASTEXITCODE -ne 0) { Stop-Run "$($r.Repo): can't create $($script:OptBranch): $(Get-FirstLine $ErrFile)" }
            & git -C $d push -q -u origin $script:OptBranch 2> $ErrFile
            if ($LASTEXITCODE -ne 0) { Stop-Run "$($r.Repo): created $($script:OptBranch), but the push failed: $(Get-FirstLine $ErrFile)" }
        }
        if (Test-RemoteBranch $d) {
            if (-not (Test-OnBranch $d)) {
                & git -C $d fetch -q origin $script:OptBranch 2>$null | Out-Null
                & git -C $d rev-parse -q --verify "refs/heads/$($script:OptBranch)" > $null 2>&1
                if ($LASTEXITCODE -eq 0) { & git -C $d switch -q $script:OptBranch 2> $ErrFile }
                else { & git -C $d switch -q -c $script:OptBranch --track "origin/$($script:OptBranch)" 2> $ErrFile }
                if ($LASTEXITCODE -ne 0) { Stop-Run "$($r.Repo): can't switch to $($script:OptBranch): $(Get-FirstLine $ErrFile)" }
            }
            & git -C $d config "branch.$($script:OptBranch).parentbranch" $r.Base
            & git -C $d submodule update -q --init --recursive 2>$null | Out-Null
            $prov += $r.Repo
        } else { $pin += $r.Repo }
    }
    & git -C $Root config push.recurseSubmodules check
    Write-Output "provisioned=$($prov -join ' ')"; Write-Output "pinned=$($pin -join ' ')"
    Exit-With 0
}

function v_sync {
    Use-Branch; Assert-ValidSet
    $synced = @()
    foreach ($r in (Get-Members @(Get-RepoSet))) {
        $d = "$Root/$($r.Repo)"
        if (-not (Test-OnBranch $d)) { continue }
        & git -C $d fetch -q origin $r.Base 2> $ErrFile
        if ($LASTEXITCODE -ne 0) { Stop-Run "$($r.Repo): can't fetch origin/$($r.Base): $(Get-FirstLine $ErrFile)" }
        & git -C $d merge -q --no-edit "origin/$($r.Base)" > $null 2> $ErrFile
        if ($LASTEXITCODE -ne 0) {
            $files = @(& git -C $d diff --name-only --diff-filter=U 2>$null | Where-Object { $_ }) -join ' '
            if (-not $files) { $files = Get-FirstLine $ErrFile }
            Write-Output "conflict=$($r.Repo)"; Write-Output "files=$files"; Write-Output "synced=$($synced -join ' ')"
            Exit-With 1
        }
        $synced += $r.Repo
    }
    Write-Output "synced=$($synced -join ' ')"
    Exit-With 0
}

function Test-NeedsPush { param([string]$Dir)
    $n = (& git -C $Dir rev-list --count '@{u}..HEAD' 2>$null)
    if ($LASTEXITCODE -ne 0) { return $true }
    $k = 0; [void][int]::TryParse(([string]$n).Trim(), [ref]$k); return ($k -gt 0) }

function v_push {
    Use-Branch; Assert-ValidSet
    $mem = Get-Members @(Get-RepoSet); $pushed = @()
    foreach ($r in $mem) {
        $d = "$Root/$($r.Repo)"
        if (-not ((Test-OnBranch $d) -and (Test-NeedsPush $d))) { continue }
        & git -C $d push -q -u origin $script:OptBranch 2> $ErrFile
        if ($LASTEXITCODE -ne 0) { Stop-Run "$($r.Repo): push failed: $(Get-FirstLine $ErrFile)" }
        $pushed += $r.Repo
    }
    if (-not (Test-OnBranch $Root)) { Stop-Run "the root isn't on $($script:OptBranch)" }
    if ($mem.Count -eq 0 -or (Test-NeedsPush $Root)) {
        & git -C $Root -c push.recurseSubmodules=check push -q -u origin $script:OptBranch 2> $ErrFile
        if ($LASTEXITCODE -ne 0) { Stop-Run "root: push failed: $(Get-FirstLine $ErrFile)" }
        $pushed += '.'
    }
    Write-Output "pushed=$($pushed -join ' ')"
    Exit-With 0
}

$PrSetOpen = '<!-- jst:pr-set -->'; $PrSetClose = '<!-- /jst:pr-set -->'

function Get-WithSet { param([string]$Body, [string]$Section)   # the body without an old PR-set section, then the new one
    $keep = @(); $skip = $false
    foreach ($l in ($Body -split "`r?`n")) {
        if ($l -eq $PrSetOpen) { $skip = $true }
        if (-not $skip) { $keep += $l }
        if ($l -eq $PrSetClose) { $skip = $false }
    }
    while ($keep.Count -gt 0 -and -not $keep[-1].Trim()) { $keep = @($keep | Select-Object -First ($keep.Count - 1)) }
    return (($keep -join "`n") + "`n`n$PrSetOpen`n$Section`n$PrSetClose`n")
}

function v_open_prs {
    Use-Branch
    if (-not $OptTitle) { Stop-Usage 'open-prs needs --title' }
    if (-not ($OptBody -and (Test-Path -LiteralPath $OptBody -PathType Leaf))) { Stop-Usage 'open-prs needs --body-file <an existing file>' }
    Assert-ValidSet
    $set = @(Get-RepoSet); $mem = Get-Members $set
    $tail = $script:OptBranch -replace '^[^/]*/', ''
    $key = if ($tail -match '^([A-Za-z][A-Za-z0-9]*-[0-9]+)') { $Matches[1] } else { '' }
    $t = Get-PrsTable
    if ($t.Rc -ne 0) { Stop-Run "PRs unknown (prs exit $($t.Rc)) — nothing opened" }
    $targets = @(); $part = $false
    if ($mem.Count -eq 0) { $targets = @($set | Where-Object { $_.Role -eq 'root' }) }
    else {
        foreach ($r in $mem) {
            $d = "$Root/$($r.Repo)"
            # A member takes part as gate counts it: commits ahead, or any PR on the branch (see the bash twin).
            if (-not (Test-IsCheckedOut $r.Repo)) { continue }
            & git -C $d fetch -q origin $r.Base 2>$null | Out-Null
            $a = (& git -C $d rev-list --count "origin/$($r.Base)..refs/heads/$($script:OptBranch)" 2>$null)
            $k = 0; [void][int]::TryParse(([string]$a).Trim(), [ref]$k)
            if ($k -gt 0) { $part = $true; $targets += $r }
            elseif ((Get-RepoPrRows $t.Lines $r.Repo).Count -gt 0) { $part = $true }
        }
        # The root's own commits get their own PR too, merged last (see the bash twin); no member taking part: the
        # root's PR alone.
        $rootRow = @($set | Where-Object { $_.Role -eq 'root' })
        if (-not $part) { $targets = $rootRow }
        else {
            & git -C $Root fetch -q origin $script:RootBase 2>$null | Out-Null
            $a = (& git -C $Root rev-list --count "origin/$($script:RootBase)..refs/heads/$($script:OptBranch)" 2>$null)
            $k = 0; [void][int]::TryParse(([string]$a).Trim(), [ref]$k)
            $rootOpen = @(Get-RepoPrRows $t.Lines '.' | Where-Object { (([string]$_) -split "`t")[3] -eq 'OPEN' }).Count -gt 0
            if ($k -gt 0 -or $rootOpen) { $targets += $rootRow }
        }
    }
    $out = @((@('repo', 'slug', 'pr', 'action', 'url') -join "`t"))
    foreach ($r in $targets) {
        $eff = Get-Effective (Get-RepoPrRows $t.Lines $r.Repo) $r.Base
        if ($eff.StartsWith('stop')) { Stop-Run $eff.Substring(5) }
        if ($eff.StartsWith('OPEN')) {
            $n = $eff.Substring(5)
            $url = @($t.Lines | Select-Object -Skip 1 | Where-Object { $f = ([string]$_) -split "`t"; $f[0] -eq $r.Repo -and $f[2] -eq $n } | ForEach-Object { (([string]$_) -split "`t")[5] }) | Select-Object -First 1
            $out += "$($r.Repo)`t$($r.Slug)`t$n`texists`t$url"
        } else {
            $url = @(Invoke-JstGh pr create -R $r.Slug --base $r.Base --head $script:OptBranch --title $OptTitle --body-file $OptBody 2> $ErrFile) | Select-Object -Last 1
            if (-not $url) { Stop-Run "$($r.Slug): gh pr create failed: $(Get-FirstLine $ErrFile)" }
            $url = ([string]$url).Trim()
            $out += "$($r.Repo)`t$($r.Slug)`t$($url.Split('/')[-1])`tcreated`t$url"
        }
    }
    $out | ForEach-Object { Write-Output $_ }
    if ($mem.Count -eq 0 -or -not $part) { Exit-With 0 }   # a set of one has no PR-set section
    $t2 = Get-PrsTable
    if ($t2.Rc -ne 0) { Exit-With 0 }
    $rows = @($t2.Lines | Select-Object -Skip 1 | Where-Object { (([string]$_) -split "`t")[2] -ne '-' })
    $section = "**PR set** for $key (kept current by jira-sdlc):`n" + ((@($rows | ForEach-Object { $f = ([string]$_) -split "`t"; "- $($f[1])#$($f[2]) — $($f[3])" })) -join "`n")
    foreach ($row in @($rows | Where-Object { (([string]$_) -split "`t")[3] -eq 'OPEN' })) {
        $f = ([string]$row) -split "`t"
        $cur = (Invoke-JstGh pr view $f[2] -R $f[1] --json body --jq .body 2>$null | Out-String)
        if ($LASTEXITCODE -ne 0) { continue }
        $cur = $cur -replace "`r?`n$", ''
        $new = Get-WithSet $cur $section
        if ($new -ne ($cur + "`n")) {
            $nf = "$ErrFile.new"; [System.IO.File]::WriteAllText($nf, $new)
            Invoke-JstGh pr edit $f[2] -R $f[1] --body-file $nf > $null 2>&1
            Remove-Item -LiteralPath $nf -Force -ErrorAction SilentlyContinue
        }
    }
    Exit-With 0
}

# --- remove-check (twin of repos.sh's) -------------------------------------------

function Get-OwnBranches {   # twin of own_branches: every branch, unless another worktree shares the git dir.
    param([string]$Dir)   # @{Ok; Branches; Err}: a git read that fails is no list, never "no branches" (JSW-105)
    $no = { param($what) [pscustomobject]@{ Ok = $false; Branches = @(); Err = "$what failed: $(Get-FirstLine $ErrFile)" } }
    $wl = @(& git -C $Dir worktree list --porcelain 2> $ErrFile)
    if ($LASTEXITCODE -ne 0) { return (& $no 'git worktree list') }
    if (@($wl | Where-Object { ([string]$_) -like 'worktree *' }).Count -gt 1) {
        $out = @(& git -C $Dir branch --show-current 2> $ErrFile); $what = 'git branch'
    } else {
        $out = @(& git -C $Dir for-each-ref --format='%(refname:short)' refs/heads 2> $ErrFile); $what = 'git for-each-ref'
    }
    if ($LASTEXITCODE -ne 0) { return (& $no $what) }
    return [pscustomobject]@{ Ok = $true; Branches = @($out | ForEach-Object { ([string]$_).Trim() } | Where-Object { $_ }); Err = '' }
}

function Get-UnpushedVerdict {   # @{Rc; Why}: 0 covered (Why: the ok row's detail), 1 work at risk, 2 can't tell: a git read
    param([string]$Dir, [string]$Slug)   # that fails is can't tell, never "nothing unpushed" (see repos.sh's unpushed_ok, JSW-105)
    $V = { param($rc, $why) [pscustomobject]@{ Rc = $rc; Why = $why } }
    & git -C $Dir rev-parse -q --verify HEAD > $null 2> $ErrFile
    if ($LASTEXITCODE -eq 1) { return (& $V 0 'clean, everything pushed') }   # no commit yet
    if ($LASTEXITCODE -ne 0) { return (& $V 2 "git rev-parse can't read HEAD: $(Get-FirstLine $ErrFile)") }
    $cur = @(& git -C $Dir branch --show-current 2> $ErrFile)
    if ($LASTEXITCODE -ne 0) { return (& $V 2 "git branch failed: $(Get-FirstLine $ErrFile)") }
    if (@($cur | Where-Object { ([string]$_).Trim() }).Count -eq 0) {
        $d = @(& git -C $Dir log HEAD --not --remotes --branches --format=%h -1 2> $ErrFile)
        if ($LASTEXITCODE -ne 0) { return (& $V 2 "git log failed: $(Get-FirstLine $ErrFile)") }
        if (@($d | Where-Object { $_ }).Count -gt 0) { return (& $V 1 'a detached HEAD holds commits on no branch and no remote') }
    }
    $ob = Get-OwnBranches $Dir
    if (-not $ob.Ok) { return (& $V 2 $ob.Err) }
    $any = $false
    foreach ($b in $ob.Branches) {
        $u = @(& git -C $Dir log $b --not --remotes --format=%h 2> $ErrFile)
        if ($LASTEXITCODE -ne 0) { return (& $V 2 "git log failed: $(Get-FirstLine $ErrFile)") }
        $u = @($u | Where-Object { $_ })
        if ($u.Count -eq 0) { continue }
        if ($Slug -eq '-') { return (& $V 2 "$b has commits on no remote, and origin isn't GitHub, so merged PRs can't be checked") }
        $tip = ([string](@(& git -C $Dir rev-parse -q --verify "$b^{commit}" 2> $ErrFile) | Select-Object -First 1)).Trim()
        if ($LASTEXITCODE -ne 0 -or -not $tip) { return (& $V 2 "git rev-parse can't read ${b}: $(Get-FirstLine $ErrFile)") }
        $heads = @(Invoke-JstGh pr list -R $Slug --head $b --state merged --json headRefOid --jq '.[].headRefOid' 2> $ErrFile)
        if ($LASTEXITCODE -ne 0) { return (& $V 2 "${b}: merged PRs unknown: $(Get-FirstLine $ErrFile)") }
        $covered = $false
        foreach ($h in @($heads | ForEach-Object { ([string]$_).Trim() } | Where-Object { $_ })) {
            if ($h -eq $tip) { $covered = $true; break }
            & git -C $Dir merge-base --is-ancestor $tip $h 2> $ErrFile
            if ($LASTEXITCODE -eq 0) { $covered = $true; break }
            if ($LASTEXITCODE -ne 1) {   # a head this clone hasn't covers nothing provable; else git failed
                & git -C $Dir rev-parse -q --verify "$h^{commit}" > $null 2>$null
                if ($LASTEXITCODE -ne 1) { return (& $V 2 "${b}: git merge-base can't tell whether $(Get-Short $h) contains it") }
            }
        }
        if (-not $covered) { return (& $V 1 "$b has commits on no remote ($($u.Count)), and no merged PR covers them") }
        $any = $true
    }
    if ($any) { return (& $V 0 'commits on no remote are the head of a merged PR') }
    return (& $V 0 'clean, everything pushed')
}

function v_remove_check {
    Assert-ValidSet
    Write-Output (@('repo', 'result', 'detail') -join "`t")
    $safe = 'yes'
    foreach ($r in @(Get-RepoSet)) {
        $dir = if ($r.Repo -eq '.') { $Root } else { "$Root/$($r.Repo)" }
        if ($r.Repo -ne '.') {   # a member not checked out here holds no work here; a read that fails is unknown
            if (-not (Test-Path -LiteralPath "$dir/.git")) { Write-Output "$($r.Repo)`tok`tnot checked out here"; continue }
            $top = @(& git -C $dir rev-parse --show-toplevel 2> $ErrFile)
            if ($LASTEXITCODE -ne 0) { Write-Output "$($r.Repo)`tunknown`tgit can't read its checkout: $(Get-FirstLine $ErrFile)"; $safe = 'no'; continue }
            if (([string]($top | Select-Object -First 1)).Trim() -ne $dir) { Write-Output "$($r.Repo)`tok`tnot checked out here"; continue }
        }
        # The root's gitlink drift isn't work: moving gitlinks is landing's job.
        $st = if ($r.Repo -eq '.') { @(& git -C $dir status --porcelain --ignore-submodules=all 2> $ErrFile) } else { @(& git -C $dir status --porcelain 2> $ErrFile) }
        if ($LASTEXITCODE -ne 0) { Write-Output "$($r.Repo)`tunknown`tgit status failed: $(Get-FirstLine $ErrFile)"; $safe = 'no'; continue }
        $st = @($st | Where-Object { $_ })
        if ($st.Count -gt 0) { Write-Output "$($r.Repo)`tdirty`t$($st.Count) uncommitted or untracked path(s)"; $safe = 'no'; continue }
        $v = Get-UnpushedVerdict $dir $r.Slug
        if ($v.Rc -eq 0) { Write-Output "$($r.Repo)`tok`t$($v.Why)" }
        elseif ($v.Rc -eq 1) { Write-Output "$($r.Repo)`tunpushed`t$($v.Why)"; $safe = 'no' }
        else { Write-Output "$($r.Repo)`tunknown`t$($v.Why)"; $safe = 'no' }
    }
    Write-Output "safe=$safe"
    if ($safe -eq 'yes') { Exit-With 0 } else { Exit-With 1 }
}

# --- stories: plan and cut (JSW-72): twins of repos.sh's ------------------------------

$JiraPs = if ($env:JST_JIRA_PS) { $env:JST_JIRA_PS } else { Join-Path $PSScriptRoot 'jira.ps1' }
$PsExe = if (Get-Command pwsh -ErrorAction SilentlyContinue) { 'pwsh' } else { 'powershell' }

function Invoke-JiraRead {   # @{Ok; Out; Err} — jira.ps1 in its own process (it calls exit), as --role
    $out = @(& $PsExe -NoProfile -File $JiraPs --role $OptRole @args 2> $ErrFile)
    return [pscustomobject]@{ Ok = ($LASTEXITCODE -eq 0); Out = ($out -join "`n"); Err = (Get-FirstLine $ErrFile) }
}

function Get-Slug { param([string]$T)   # jira-api-reference §12: lowercase, spaces → hyphens, punctuation stripped
    return ((($T.ToLowerInvariant() -creplace '[^a-z0-9 -]+', '') -replace '[ -]+', '-').Trim('-')) }

function Get-OriginBranch { param($Heads, [string]$Key)   # the issue's branch among ls-remote's heads; '' none, 'several'
    $m = @($Heads | ForEach-Object {
        $b = ((([string]$_) -split "`t")[1]) -replace '^refs/heads/', ''
        if ($b -cmatch "^(feature|hotfix)/$Key-" -or $b -ceq "feature/$Key" -or $b -ceq "hotfix/$Key") { $b } })
    if ($m.Count -eq 0) { return '' } elseif ($m.Count -eq 1) { return $m[0] } else { return 'several' } }

function Get-RepoEffective { param($R, [string]$Branch, [string]$Base)   # Get-Effective for one repo; 'unknown <reason>'
    $rows = Get-PrRows $R.Slug $Branch
    if ($null -eq $rows) { return "unknown $($R.Slug): $(Get-FirstLine $ErrFile)" }
    return (Get-Effective @($rows | ForEach-Object { "$($R.Repo)`t$($R.Slug)`t$_" }) $Base) }

function Get-FeaturePrs { param([string]$Branch, [string]$Sb, [string]$Verdict)   # "<state>`t<reason>"
    $rootW = 'none'; $rn = ''; $rs = ''; $open = @(); $merged = @()
    $set = @(Read-RepoSet)
    if ($script:SetErr) { return "unknown`tthe repos can't be read: $($script:SetErr)" }
    foreach ($r in $set) {
        if ($r.Slug -eq '-') { return "unknown`t$($r.Repo): origin is not a github.com remote" }
        $eff = Get-RepoEffective $r $Branch $Sb
        if ($eff.StartsWith('unknown ')) { return "unknown`t$($eff.Substring(8))" }
        if ($eff.StartsWith('stop ')) { return "in-progress`t$($eff.Substring(5))" }
        $w = @($eff -split ' ', 2)
        if ($r.Role -eq 'root') { $rootW = $w[0]; $rn = $w[-1]; $rs = $r.Slug; continue }
        if ($w[0] -eq 'OPEN') { $open += "$($r.Slug)#$($w[1])" } elseif ($w[0] -eq 'MERGED') { $merged += "$($r.Slug)#$($w[1])" }
    }
    $m = $merged -join ', '
    if ($rootW -eq 'MERGED') { $pre = if ($m) { "$m, " } else { '' }; return "merged`t$pre$rs#$rn merged into $Sb" }
    if ($open.Count -eq 0 -and $merged.Count -gt 0) {
        if ($rootW -eq 'OPEN') { return "approved`tmember PRs merged ($m); the landing PR $rs#$rn into $Sb is open" }
        return "approved`tmember PRs merged ($m); land them into $Sb (repos.sh land)"
    }
    if ($open.Count -gt 0) { $what = "$($open -join ', ') open" }
    elseif ($rootW -eq 'OPEN') { $what = "$rs#$rn open" }
    else { return "in-progress`t$Branch, no PR yet" }
    if ($Verdict -eq 'approved') { return "approved`t$what; the last verdict APPROVED" }
    if ($Verdict -eq 'changes') { return "in-review`t$what; the last verdict CHANGES REQUESTED" }
    return "in-review`t$what"
}

function Get-StoryPrs { param([string]$Sb)   # "<none|open|merged|unknown>`t<reason>" for the story's own PRs
    $rbase = @(& git -C $Root config "branch.$Sb.parentbranch" 2> $ErrFile)   # git's 1: unset, the default base; else unknown (JSW-105)
    if ($LASTEXITCODE -gt 1) { return "unknown`tgit can't read branch.$Sb.parentbranch: $(Get-FirstLine $ErrFile)" }
    $rbase = ([string]($rbase | Select-Object -First 1)).Trim(); if (-not $rbase) { $rbase = $BaseBranch }
    $seen = @()
    $set = @(Read-RepoSet)
    if ($script:SetErr) { return "unknown`tthe repos can't be read: $($script:SetErr)" }
    foreach ($r in $set) {
        $base = if ($r.Role -eq 'root') { $rbase } else { $r.Base }
        # a member's base (.gitmodules) that can't be read, or `branch = .`: its PRs can't be judged against it
        if ($base -eq 'error') { return "unknown`t$($r.Repo): its base can't be read from .gitmodules" }
        if ($r.Slug -eq '-') { return "unknown`t$($r.Repo): origin is not a github.com remote" }
        $eff = Get-RepoEffective $r $Sb $base
        if ($eff.StartsWith('unknown ')) { return "unknown`t$($eff.Substring(8))" }
        if ($eff -eq 'none') { continue }
        if ($eff.StartsWith('stop ')) { $seen += $eff.Substring(5); continue }
        $w = @($eff -split ' ', 2)
        if ($w[0] -eq 'MERGED') {
            if ($r.Role -eq 'root') { return "merged`t$($r.Slug)#$($w[1]) merged into $base" }
            $seen += "$($r.Slug)#$($w[1]) merged"
        } else { $seen += "$($r.Slug)#$($w[1]) open" }
    }
    if ($seen.Count -gt 0) { return "open`t$($seen -join '; ')" }
    return "none`t-"
}

function Get-Topo { param([string[]]$Keys, $Edges)   # @{Key; Cycle} in dependency order (Kahn), ties by number, a cycle last
    $num = { param($k) [long]($k -replace '^.*-', '') }
    $indeg = @{}; $left = [ordered]@{}; $e = @{}
    foreach ($k in $Keys) { $indeg[$k] = 0; $left[$k] = $true }
    foreach ($p in $Edges) {
        $a = $p[0]; $b = $p[1]
        if ($indeg.ContainsKey($a) -and $indeg.ContainsKey($b) -and -not $e.ContainsKey("$a|$b")) { $e["$a|$b"] = $true; $indeg[$b]++ }
    }
    $out = @()
    while ($true) {
        $best = @(@($left.Keys) | Where-Object { $indeg[$_] -eq 0 } | Sort-Object { & $num $_ }) | Select-Object -First 1
        if (-not $best) { break }
        $out += [pscustomobject]@{ Key = $best; Cycle = 'no' }; $left.Remove($best)
        foreach ($k in @($left.Keys)) { if ($e.ContainsKey("$best|$k")) { $indeg[$k]-- } }
    }
    foreach ($k in @(@($left.Keys) | Sort-Object { & $num $_ })) { $out += [pscustomobject]@{ Key = $k; Cycle = 'yes' } }
    return ,$out
}

# An issue's story is its parent only when the issue is a sub-task (repos.sh's STORY_OF_JQ, jira-api-reference.md
# §10): a Story, Task or Bug under an Epic has the epic as its parent, its epic, never its story (JSW-75).
function Get-StoryOf { param($Js)
    if ($Js.fields.issuetype -and $Js.fields.issuetype.subtask -eq $true -and $Js.fields.parent) { return [string]$Js.fields.parent.key }
    return ''
}

function Get-Plan { param([string]$Story)   # @{Lines; Rc; Err; Sb} — repos.sh's plan_compute
    $res = [pscustomobject]@{ Lines = @(); Rc = 0; Err = ''; Sb = '' }
    $j = Invoke-JiraRead issue view $Story --fields 'summary,issuetype,parent,subtasks'
    if (-not $j.Ok) { $res.Err = "Jira can't read ${Story}: $($j.Err)"; $res.Rc = 4; return $res }
    $js = $j.Out | ConvertFrom-Json
    $parent = Get-StoryOf $js
    if ($parent) { $res.Err = "$Story is a feature of $parent — plan the story: repos.sh plan $parent"; $res.Rc = 1; return $res }
    $keys = @($js.fields.subtasks | Where-Object { $_ } | ForEach-Object { [string]$_.key })
    $fbl = @{}; $fvd = @{}; $fst = @{}; $frs = @{}; $edges = @()
    foreach ($f in $keys) {
        $fj = Invoke-JiraRead issue view $f --fields 'status,issuelinks,comment'
        if (-not $fj.Ok) { $fst[$f] = 'unknown'; $frs[$f] = "Jira can't read it: $($fj.Err)"; continue }
        $o = $fj.Out | ConvertFrom-Json
        $bl = @($o.fields.issuelinks | Where-Object { $_ -and $_.type.name -eq 'Blocks' -and $_.inwardIssue } | ForEach-Object { [string]$_.inwardIssue.key })
        $fbl[$f] = $bl
        foreach ($b in $bl) { $edges += ,@($b, $f) }
        $v = '-'
        foreach ($c in @($o.fields.comment.comments | Where-Object { $_ })) {
            $first = @($c.body.content)[0]
            $t = if ($first) { (@($first.content | Where-Object { $_ } | ForEach-Object { [string]$_.text }) -join '') } else { '' }
            $t = $t -replace '^[#*_ ]+', ''
            if ($t.StartsWith('APPROVED — ')) { $v = 'approved' } elseif ($t.StartsWith('CHANGES REQUESTED — ')) { $v = 'changes' }
        }
        $fvd[$f] = $v
    }
    $heads = @(& git -C $Root ls-remote --heads origin 2> $ErrFile)
    if ($LASTEXITCODE -ne 0) { $res.Err = "can't read the branches on origin: $(Get-FirstLine $ErrFile)"; $res.Rc = 4; return $res }
    $sb = Get-OriginBranch $heads $Story
    if ($sb -eq 'several') { $res.Err = "$Story has several branches on origin — keep one"; $res.Rc = 1; return $res }
    $res.Sb = $sb
    $order = Get-Topo $keys $edges
    foreach ($n in $order) {   # states from PRs first: a blocker's state decides its dependents'
        $f = $n.Key
        if ($fst.ContainsKey($f)) { continue }
        $b = Get-OriginBranch $heads $f
        if ($b -eq 'several') { $fst[$f] = 'unknown'; $frs[$f] = 'several branches on origin'; continue }
        if (-not $b) { continue }
        if (-not $sb) { $fst[$f] = 'in-progress'; $frs[$f] = "$b, but the story has no branch on origin"; continue }
        $line = Get-FeaturePrs $b $sb $fvd[$f]
        $fst[$f] = ($line -split "`t", 2)[0]; $frs[$f] = ($line -split "`t", 2)[1]
    }
    $lines = @("story=$Story", "branch=$(if ($sb) { $sb } else { '-' })")
    $n = 0; $m = 0
    foreach ($x in $order) {
        $f = $x.Key; $n++
        if (-not $fst.ContainsKey($f)) {
            $unmerged = @(@($fbl[$f]) | Where-Object { $_ -and ($keys -ccontains $_) -and $fst[$_] -ne 'merged' })
            if ($unmerged.Count -gt 0) {
                $fst[$f] = 'blocked'; $frs[$f] = "by $($unmerged -join ' ')"
                if ($x.Cycle -eq 'yes') { $frs[$f] += ' — a cycle: remove one of its links' }
            } else { $fst[$f] = 'ready'; $frs[$f] = "no branch yet: repos.sh cut $f" }
        }
        if ($fst[$f] -eq 'merged') { $m++ }
        if ($fst[$f] -eq 'unknown') { $res.Rc = 4 }
        $lines += "$f $($fst[$f]) $($frs[$f])"
    }
    if (-not $sb) { $state = 'collecting'; $reason = "no branch on origin yet: repos.sh cut $Story" }
    else {
        $sp = @((Get-StoryPrs $sb) -split "`t", 2)
        if ($sp[0] -eq 'unknown') { $state = 'unknown'; $reason = $sp[1]; $res.Rc = 4 }
        elseif ($sp[0] -eq 'merged') { $state = 'merged'; $reason = $sp[1] }
        elseif ($n -eq 0) { $state = 'collecting'; $reason = 'no features yet' }
        elseif ($m -lt $n) { $state = 'collecting'; $reason = "$m of $n features merged" }
        elseif ($sp[0] -eq 'open') { $state = 'landing'; $reason = $sp[1] }
        else { $state = 'qa'; $reason = "every feature merged; no PR into its base yet: QA the story in its worktree (repos.sh cut $Story)" }
    }
    $res.Lines = $lines + "$Story $state $reason"
    return $res
}

function v_plan {
    Assert-ValidSet
    $p = Get-Plan $OptKey
    if ($p.Err) { Write-Output "error=$($p.Err)"; Exit-With $p.Rc }
    $p.Lines | ForEach-Object { Write-Output $_ }
    Exit-With $p.Rc
}

function Get-CutWorktree { param([string]$Branch, [string]$Key)   # @{Wt; Err}: the worktree holding <Branch>, added when none does
    $wt = ''; $cur = ''
    foreach ($l in @(& git -C $Root worktree list --porcelain)) {
        $l = [string]$l
        if ($l.StartsWith('worktree ')) { $cur = $l.Substring(9) }
        elseif ($l -ceq "branch refs/heads/$Branch") { $wt = $cur; break }
    }
    if ($wt) { return [pscustomobject]@{ Wt = $wt; Err = '' } }
    $dir = Get-Cfg 'WORKTREES_DIR'
    if (-not $dir -or -not $dir.StartsWith('/') -and $dir -notmatch '^[A-Za-z]:[\\/]') {
        return [pscustomobject]@{ Wt = ''; Err = 'WORKTREES_DIR is unset or not an absolute path (.jst/jira-sdlc-tools.env) — nowhere to add the worktree' } }
    if (-not (Test-Path -LiteralPath $dir -PathType Container)) { return [pscustomobject]@{ Wt = ''; Err = "WORKTREES_DIR ($dir) doesn't exist — create it, then cut again" } }
    & git -C $Root worktree add -q "$dir/worktree-$Key" $Branch 2> $ErrFile
    if ($LASTEXITCODE -ne 0) { return [pscustomobject]@{ Wt = ''; Err = "git worktree add failed: $(Get-FirstLine $ErrFile)" } }
    return [pscustomobject]@{ Wt = "$dir/worktree-$Key"; Err = '' }
}

function Invoke-CutProvision { param([string]$Wt, [string]$Members)   # @{Members; Err}: ensure_local_env, then provision there
    Push-Location -LiteralPath $Wt
    try {
        $o = @(& $PsExe -NoProfile -File (Join-Path $PSScriptRoot 'ensure_local_env.ps1') 2>&1)
        if ($LASTEXITCODE -ne 0) { return [pscustomobject]@{ Members = ''; Err = "ensure_local_env in ${Wt}: $(@($o | Where-Object { "$_".Trim() })[0])" } }
        $pa = @('-NoProfile', '-File', $PSCommandPath, 'provision'); if ($Members) { $pa += @('--add', $Members) }
        $o = @(& $PsExe @pa 2>&1)
        if ($LASTEXITCODE -ne 0) { return [pscustomobject]@{ Members = ''; Err = "provision in ${Wt}: $((@($o | Where-Object { "$_" -like 'error=*' })[0] -replace '^error=', ''))" } }
        return [pscustomobject]@{ Members = ((@($o | Where-Object { "$_" -like 'provisioned=*' })[0]) -replace '^provisioned=', ''); Err = '' }
    } finally { Pop-Location }
}

function Test-MemberHas { param([string]$Path, [string]$Branch)   # the member's origin has <Branch>, read without a checkout
    $name = (@(Get-Submodules | Where-Object { $_.Path -eq $Path }) | Select-Object -First 1).Name
    $url = (& git config -f (Join-Path $Root '.gitmodules') --get "submodule.$name.url" 2>$null); $url = if ($url) { ([string]$url).Trim() } else { '' }
    $ru = (& git -C $Root config --get remote.origin.url 2>$null); $ru = if ($ru) { ([string]$ru).Trim() } else { '' }
    & git ls-remote --exit-code --heads (Resolve-SubUrl $ru $url) $Branch > $null 2>&1
    return ($LASTEXITCODE -eq 0)
}

function Use-LocalBranch { param([string]$B, [string]$From)   # '' or the error: <B> local, from origin/<From> (new) or tracking origin/<B>
    & git -C $Root rev-parse -q --verify "refs/heads/$B" > $null 2>&1
    if ($LASTEXITCODE -eq 0) { return '' }
    if ($From) { & git -C $Root branch -q --no-track $B "refs/remotes/origin/$From" 2> $ErrFile }
    else {
        & git -C $Root fetch -q origin "+refs/heads/${B}:refs/remotes/origin/$B" 2>$null | Out-Null
        & git -C $Root branch -q --track $B "refs/remotes/origin/$B" 2> $ErrFile
    }
    if ($LASTEXITCODE -ne 0) { return "can't create ${B}: $(Get-FirstLine $ErrFile)" }
    return ''
}

function v_cut {
    Assert-ValidSet
    $j = Invoke-JiraRead issue view $OptKey --fields 'summary,issuetype,parent'
    if (-not $j.Ok) { Write-Output "error=Jira can't read ${OptKey}: $($j.Err)"; Exit-With 4 }
    $js = $j.Out | ConvertFrom-Json
    $summary = [string]$js.fields.summary
    $parent = Get-StoryOf $js
    $mem = Get-Members @(Get-RepoSet)
    if ($parent) {   # a feature
        if ($OptAdd) { Stop-Usage "--add is for a story's branch: a feature takes its story's members (provision --add grows them)" }
        $p = Get-Plan $parent
        if ($p.Err) { Stop-Run $p.Err }
        $sb = $p.Sb
        if (-not $sb) { Stop-Run "the story $parent has no branch on origin yet — repos.sh cut $parent cuts it" }
        $line = @($p.Lines | Select-Object -Skip 2 | Where-Object { ([string]$_).Split(' ')[0] -ceq $OptKey }) | Select-Object -First 1
        $rest = if ($line) { ([string]$line).Substring($OptKey.Length + 1) } else { '' }
        $state = ($rest -split ' ', 2)[0]; $reason = if ($rest.Contains(' ')) { ($rest -split ' ', 2)[1] } else { $rest }
        switch ($state) {
            'blocked' { Stop-Run "$OptKey is blocked $reason — cut it once they merge" }
            'merged'  { Stop-Run "$OptKey is merged into $sb — nothing to cut" }
            'unknown' { Stop-Run "plan can't read ${OptKey}: $reason" }
            ''        { Stop-Run "$OptKey isn't a feature of $parent in Jira" }
        }
        $heads = @(& git -C $Root ls-remote --heads origin 2> $ErrFile)
        if ($LASTEXITCODE -ne 0) { Stop-Run "can't read the branches on origin: $(Get-FirstLine $ErrFile)" }
        $b = Get-OriginBranch $heads $OptKey
        if (-not $b) {
            $b = "$($sb.Split('/')[0])/$OptKey-$(Get-Slug $summary)"
            & git -C $Root fetch -q origin "+refs/heads/${sb}:refs/remotes/origin/$sb" 2> $ErrFile
            if ($LASTEXITCODE -ne 0) { Stop-Run "can't fetch origin/${sb}: $(Get-FirstLine $ErrFile)" }
            $e = Use-LocalBranch $b $sb; if ($e) { Stop-Run $e }
            & git -C $Root push -q -u origin $b 2> $ErrFile
            if ($LASTEXITCODE -ne 0) { Stop-Run "created $b, but the push failed: $(Get-FirstLine $ErrFile)" }
        } else { $e = Use-LocalBranch $b ''; if ($e) { Stop-Run $e } }
        & git -C $Root config "branch.$b.parentbranch" $sb
        $members = @($mem | Where-Object { Test-MemberHas $_.Repo $sb } | ForEach-Object { $_.Repo }) -join ' '
        $w = Get-CutWorktree $b $OptKey; if ($w.Err) { Stop-Run $w.Err }
        if ($mem.Count -gt 0) { $pv = Invoke-CutProvision $w.Wt $members; if ($pv.Err) { Stop-Run $pv.Err }; $members = $pv.Members }
        @("cut=$OptKey", "branch=$b", "base=$sb", "worktree=$($w.Wt)", "members=$members") | ForEach-Object { Write-Output $_ }
        Exit-With 0
    }
    # a story
    $heads = @(& git -C $Root ls-remote --heads origin 2> $ErrFile)
    if ($LASTEXITCODE -ne 0) { Stop-Run "can't read the branches on origin: $(Get-FirstLine $ErrFile)" }
    $sb = Get-OriginBranch $heads $OptKey
    if ($sb -eq 'several') { Stop-Run "$OptKey has several branches on origin — keep one" }
    if (-not $sb) {
        $fbase = if ($OptBase) { $OptBase } else { $BaseBranch }
        if (-not $fbase) { Stop-Run 'no base: DEFAULT_BASE_BRANCH is unset — pass --base <b>' }
        $adds = @(($OptAdd -replace ',', ' ') -split '\s+' | Where-Object { $_ })
        foreach ($a in $adds) {
            if (-not (@($mem | Where-Object { $_.Repo -eq $a }).Count)) { Stop-Run "--add ${a}: not a member (JST_MEMBERS lists the members)" }
            if (-not (Test-IsCheckedOut $a)) { Stop-Run "--add ${a}: not checked out here — cut the story from the main checkout" }
        }
        $sb = "feature/$OptKey-$(Get-Slug $summary)"
        & git -C $Root fetch -q origin "+refs/heads/${fbase}:refs/remotes/origin/$fbase" 2> $ErrFile
        if ($LASTEXITCODE -ne 0) { Stop-Run "can't fetch origin/${fbase}: $(Get-FirstLine $ErrFile)" }
        $e = Use-LocalBranch $sb $fbase; if ($e) { Stop-Run $e }
        & git -C $Root push -q -u origin $sb 2> $ErrFile
        if ($LASTEXITCODE -ne 0) { Stop-Run "created $sb, but the push failed: $(Get-FirstLine $ErrFile)" }
        & git -C $Root config "branch.$sb.parentbranch" $fbase
        foreach ($a in $adds) { Add-StoryToMember $a $sb }
        @("cut=$OptKey", "branch=$sb", "base=$fbase", 'worktree=', "members=$($adds -join ' ')") | ForEach-Object { Write-Output $_ }
        Exit-With 0
    }
    if ($OptAdd) { Stop-Run "$OptKey already has its branch ($sb) — a feature's executor grows the story into a member (provision --add)" }
    $p = Get-Plan $OptKey
    if ($p.Err) { Stop-Run $p.Err }
    $line = @($p.Lines | Where-Object { ([string]$_).Split(' ')[0] -ceq $OptKey })[-1]
    $rest = ([string]$line).Substring($OptKey.Length + 1)
    $state = ($rest -split ' ', 2)[0]; $reason = ($rest -split ' ', 2)[1]
    if ($state -eq 'merged') { Stop-Run "$OptKey is merged — nothing to cut" }
    if ($state -eq 'unknown') { Stop-Run "plan can't read ${OptKey}: $reason" }
    if ($state -notin @('qa', 'landing')) { Stop-Run "$OptKey is $state ($reason) — its worktree comes once every feature has merged" }
    $e = Use-LocalBranch $sb ''; if ($e) { Stop-Run $e }
    $fbase = (& git -C $Root config "branch.$sb.parentbranch" 2>$null); $fbase = if ($fbase) { ([string]$fbase).Trim() } else { '' }
    if (-not $fbase) { $fbase = $BaseBranch; & git -C $Root config "branch.$sb.parentbranch" $fbase }
    $w = Get-CutWorktree $sb $OptKey; if ($w.Err) { Stop-Run $w.Err }
    $members = ''
    if ($mem.Count -gt 0) { $pv = Invoke-CutProvision $w.Wt ''; if ($pv.Err) { Stop-Run $pv.Err }; $members = $pv.Members }
    @("cut=$OptKey", "branch=$sb", "base=$fbase", "worktree=$($w.Wt)", "members=$members") | ForEach-Object { Write-Output $_ }
    Exit-With 0
}

& "s_$($Verb -replace '-', '_')"
Exit-With 0
