#!/usr/bin/env bash
# check-machine.sh — the story machine (JSW-86, stories-spec.md §17 step 2): repos.sh next, story, advance and
# lease, and the reads under them (jira.sh issue search, comment list), checked four ways:
#
#   1. bash 3.2: no bash-4 construct in the machine's scripts (a lint, always), and with --bash32 this whole
#      check run again inside Docker's bash:3.2 image, where `bash` is 3.2 (macOS's), git, jq and python3 added.
#   2. decide: every fixture in scripts/fixtures/machine/decide.json — a facts document (a base, patched by a
#      jq expression) and the states and actions decide must give: one per (state, event) row of both state
#      tables (§6, §9), every stopped code, every partial read, the precedence, and the invariants decide can show.
#   3. the contracts: every case of contracts/repos-next.txt and repos-story.txt, printed by the real
#      repos.sh against real git and the stateful fakes of GitHub and Jira (scripts/lib/machine_fakes.py), in a
#      workspace with members, the case's world built step by step as a story really runs.
#   4. scenarios, in a single repo and in a workspace: the audit's bugs (§2) fixed, advance's cuts, the lock
#      and the lease, each partial read reading unknown, a story read costing a constant number of reads per
#      repo whatever its features, record review on both layouts (JSW-87: the stale read right after the write,
#      a look-alike, a push since the review; every case of contracts/record-review.txt read back), and jira.sh's
#      paged reads and keyed creates.
#
# No credentials, no network: dummy Jira credentials, a fake gh and a fake curl on PATH, bare repos in a
# scratch dir reached through url.*.insteadOf.
#
# Usage:  bash scripts/check-machine.sh [--bash32]
# Exit 0 — every check passed. Exit 1 — at least one failed, named on stdout.

set -u
cd "$(dirname "$0")/.." || exit 1
ROOT=$PWD
P="$ROOT/plugins/jira-sdlc/skills/_shared/scripts/posix"
FAKES="$ROOT/scripts/lib/machine_fakes.py"
FIXTURES="$ROOT/scripts/fixtures/machine"
BASH32=""; [ "${1:-}" = --bash32 ] && BASH32=1

PASS=0; FAIL=0
ok() { PASS=$((PASS+1)); printf '  ok    %s\n' "$1"; }
no() { FAIL=$((FAIL+1)); printf '  FAIL  %s\n' "$1"; }
is() { if [ "$2" = "$3" ]; then ok "$1"; else no "$1"; diff <(printf '%s\n' "$3") <(printf '%s\n' "$2") | sed 's/^/        /'; fi; }
. "$ROOT/scripts/lib/contracts.sh"

LAB=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$LAB"' EXIT

# --- 1. bash 3.2 ---------------------------------------------------------------------------------------------
echo "1. bash 3.2: the machine's scripts use nothing bash 4 added"
MACHINE_SCRIPTS="$P/machine/collect.sh $P/machine/act.sh $P/machine/lock.sh $P/jira.sh $ROOT/scripts/check-machine.sh"
for f in $MACHINE_SCRIPTS; do
  bad=$(grep -nE 'declare -A|local -A|mapfile|readarray|\$\{[A-Za-z_]+(,,|\^\^|,|\^)\}|\|&|&>>|coproc|local -n|declare -n|\$\{[A-Za-z_]+@[QEPAa]\}|;;&' "$f" | grep -v '^[0-9]*:[[:space:]]*#' | grep -v 'grep -nE')
  [ -z "$bad" ] && ok "${f#"$ROOT"/}: no bash-4 construct" || no "${f#"$ROOT"/}: $bad"
done
if [ -n "$BASH32" ]; then
  if command -v docker >/dev/null 2>&1; then
    echo "   (running this check again under bash 3.2, in Docker)"
    if docker run --rm -v "$ROOT:/repo:ro" bash:3.2 sh -c \
         'apk add -q git jq python3 >/dev/null 2>&1 && cp -r /repo /work && cd /work && bash --version | head -1 && bash scripts/check-machine.sh' \
         > "${TMPDIR:-/tmp}/check-machine-bash32.out" 2>&1; then
      ok "the whole check passes under $(grep -m1 'GNU bash' "${TMPDIR:-/tmp}/check-machine-bash32.out" | sed 's/.*version \([^ (]*\).*/bash \1/')"
    else
      no "under bash 3.2:"; grep -E '^  FAIL|GNU bash|^check-machine' "${TMPDIR:-/tmp}/check-machine-bash32.out" | sed 's/^/      /'
    fi
  else no "--bash32 needs docker"; fi
fi

export HOME="$LAB/home"; mkdir -p "$HOME"
export XDG_CONFIG_HOME="$LAB/xdg" XDG_CACHE_HOME="$LAB/cache"
mkdir -p "$XDG_CACHE_HOME/jira-sdlc"; printf 'cloud-1' > "$XDG_CACHE_HOME/jira-sdlc/example.atlassian.net.cloudid"
export GIT_CONFIG_NOSYSTEM=1

# --- 2. decide, on its fixtures --------------------------------------------------------------------------------
echo "2. decide: the fixtures (scripts/fixtures/machine/decide.json)"
n=$(jq '.cases | length' "$FIXTURES/decide.json")
i=0
while [ "$i" -lt "$n" ]; do
  c=$(jq -c ".cases[$i]" "$FIXTURES/decide.json"); i=$((i + 1))
  name=$(printf '%s' "$c" | jq -r .name)
  base=$(printf '%s' "$c" | jq -r .base)
  patch=$(printf '%s' "$c" | jq -r '.patch // "."')
  facts=$(jq -c --arg b "$base" '.bases[$b]' "$FIXTURES/decide.json" | jq -c "$(jq -r .prelude "$FIXTURES/decide.json") $patch" 2>&1) || { no "$name: its patch fails: $facts"; continue; }
  got=$(printf '%s' "$facts" | jq -c -f "$P/machine/decide.jq" --arg view decision 2>&1) || { no "$name: decide fails: $got"; continue; }
  printf '%s\n' "$got" >> "$LAB/answers.jsonl"
  want=$(printf '%s' "$c" | jq -c .expect)
  # Each expected field, read where the case says: the issue's answer, or (at:) a feature's in the story read.
  diffs=$(jq -rn --argjson g "$got" --argjson w "$want" --arg at "$(printf '%s' "$c" | jq -r '.at // ""')" '
    (if $at == "" then $g elif $at == "story" then $g.story_read else ($g.story_read.features[] | select(.key == $at)) end) as $x
    | $w | to_entries[] | select(($x[.key] | tostring) != (.value | tostring)) | "\(.key): want \(.value), got \($x[.key])"')
  [ -z "$diffs" ] && ok "$name" || no "$name — $(printf '%s' "$diffs" | paste -sd';' -)"
done
# Invariant 10: nothing moves an issue to Done — no answer to any fixture has a Done action.
dones=$(jq -r '.. | objects | .action? // empty' "$LAB/answers.jsonl" | grep -ci 'done')
[ "$dones" = 0 ] && ok "invariant 10: no answer to the $n fixtures has a Done action" || no "invariant 10: $dones Done actions"

# --- the fakes and the worlds ------------------------------------------------------------------------------------
BIN="$LAB/bin"; mkdir -p "$BIN"
printf '#!/bin/sh\nexec python3 %s gh "$@"\n' "$FAKES" > "$BIN/gh"
printf '#!/bin/sh\nexec python3 %s curl "$@"\n' "$FAKES" > "$BIN/curl"
# git, logging each fetch (the reads a story costs), then the real one.
REALGIT=$(command -v git)
printf '#!/bin/sh\ncase " $* " in *" fetch "*) [ -n "${FAKE_STATE:-}" ] && echo "git fetch $*" >> "$FAKE_STATE/calls.log" ;; esac\nexec %s "$@"\n' "$REALGIT" > "$BIN/git"
chmod +x "$BIN/gh" "$BIN/curl" "$BIN/git"
export PATH="$BIN:$PATH"
CREDS='JIRA_ASSIGNER_EMAIL=a@example.invalid\nJIRA_ASSIGNER_TOKEN=fake\nJIRA_EXECUTOR_EMAIL=e@example.invalid\nJIRA_EXECUTOR_TOKEN=fake\nJIRA_REVIEWER_EMAIL=r@example.invalid\nJIRA_REVIEWER_TOKEN=fake\nGITHUB_PAT_TOKEN=fake-token\n'

ctl() { python3 "$FAKES" ctl "$@"; }
sha40() { printf '%-40s' "$1" | tr ' ' 0; }   # a fake 40-hex head from its first digits

# use <world> — every later command acts in that world: its git config, its fakes' state, its checkout.
use() { W="$LAB/$1"; MAIN="$W/main"; WT="$W/wt"; R="$W/remotes"
        export GIT_CONFIG_GLOBAL="$W/gitconfig" FAKE_STATE="$W/fake"; }

# mkworld <world> [members…] — a project on GitHub owner acme: bare repos, the main checkout, .jst/.
mkworld() {
  local name="$1" m; shift
  use "$name"; mkdir -p "$R" "$WT" "$FAKE_STATE"
  { printf '[user]\n\temail = t@t\n\tname = t\n[init]\n\tdefaultBranch = development\n[protocol "file"]\n\tallow = always\n'
    for m in parent "$@"; do printf '[url "%s/%s.git"]\n\tinsteadOf = git@github.com:acme/%s.git\n' "$R" "$m" "$m"; done; } > "$GIT_CONFIG_GLOBAL"
  for m in parent "$@"; do
    git init -q "$W/seed-$m"; echo x > "$W/seed-$m/README.md"; mkdir -p "$W/seed-$m/core"; echo base > "$W/seed-$m/core/models.py"
    git -C "$W/seed-$m" add -A; git -C "$W/seed-$m" commit -qm init
    git clone -q --bare "$W/seed-$m" "$R/$m.git"; rm -rf "$W/seed-$m"
    ctl repo "acme/$m" "$R/$m.git"
  done
  git clone -q git@github.com:acme/parent.git "$MAIN"
  mkdir -p "$MAIN/.jst"
  printf 'PROJECT_KEY=XX\nDEFAULT_BASE_BRANCH=development\nPRODUCTION_BRANCH=main\nWORKTREES_DIR=%s\nJIRA_ACCOUNT_URL=example.atlassian.net\n' "$WT" > "$MAIN/.jst/jira-sdlc-tools.env"
  [ $# -eq 0 ] || printf 'JST_MEMBERS=%s\n' "$*" >> "$MAIN/.jst/jira-sdlc-tools.env"
  printf 'jira-sdlc-tools.local.env\n' > "$MAIN/.jst/.gitignore"
  printf '%b' "$CREDS" > "$MAIN/.jst/jira-sdlc-tools.local.env"
  for m in "$@"; do git -C "$MAIN" submodule add -q -b development "git@github.com:acme/$m.git" "$m"; done
  git -C "$MAIN" add -A; git -C "$MAIN" commit -qm "the project"; git -C "$MAIN" push -q origin development
}
setenv() { # setenv <KEY> <value> — a plain key in the main checkout's local env (it overrides the team file)
  sed -i.bak "/^$1=/d" "$MAIN/.jst/jira-sdlc-tools.local.env"; printf '%s=%s\n' "$1" "$2" >> "$MAIN/.jst/jira-sdlc-tools.local.env"; }

# push_change <repo> <branch> <file> <text> [<from>] — a commit on origin's <branch> (cut from <from> when new).
push_change() {
  local d="$LAB/scratch"; rm -rf "$d"
  git clone -q "$R/$1.git" "$d"
  if git -C "$d" rev-parse -q --verify "origin/$2" >/dev/null; then git -C "$d" checkout -q -B "$2" "origin/$2"
  else git -C "$d" checkout -q -b "$2" "origin/${5:-development}"; fi
  mkdir -p "$d/$(dirname "$3")"; printf '%s\n' "$4" > "$d/$3"; git -C "$d" add -A; git -C "$d" commit -qm "$2: $3"
  git -C "$d" push -q origin "$2"; git -C "$d" rev-parse HEAD; rm -rf "$d"
}
# resolve_merge <repo> <branch> <from> <file> <text> — merge origin/<from> into <branch>, the conflict resolved.
resolve_merge() {
  local d="$LAB/scratch"; rm -rf "$d"
  git clone -q "$R/$1.git" "$d"; git -C "$d" checkout -q -B "$2" "origin/$2"
  git -C "$d" merge -q --no-edit "origin/$3" >/dev/null 2>&1
  printf '%s\n' "$5" > "$d/$4"; git -C "$d" add -A; git -C "$d" commit -qm "merge $3 into $2" >/dev/null 2>&1
  git -C "$d" push -q origin "$2"; rm -rf "$d"
}
# pointer <branch> <member> <sha> — the root's <branch> records <member> at <sha> (a landing commit).
pointer() {
  local d="$LAB/scratch"; rm -rf "$d"
  git clone -q "$R/parent.git" "$d"
  if git -C "$d" rev-parse -q --verify "origin/$1" >/dev/null; then
    git -C "$d" checkout -q -B "$1" "origin/$1"
    # Bring the base in first, as repos.sh land does: its pointers may have moved since (a gitlink conflict,
    # settled by the pointer set below).
    [ -z "${4:-}" ] || git -C "$d" merge -q --no-edit "origin/$4" >/dev/null 2>&1
  else git -C "$d" checkout -q -b "$1" "origin/${4:-development}"; fi
  git -C "$d" update-index --cacheinfo "160000,$3,$2"; git -C "$d" commit -qm "land $2" >/dev/null; git -C "$d" push -q origin "$1"; rm -rf "$d"
}
tip() { git --git-dir "$R/$1.git" rev-parse "refs/heads/$2"; }
reads() { : > "$FAKE_STATE/calls.log"; }   # reads; …; count <pattern> — the calls since
count() { grep -c -- "$1" "$FAKE_STATE/calls.log" 2>/dev/null || true; }

rp()  { (cd "$1" && shift && bash "$P/repos.sh" "$@"; echo "exit=$?") 2>&1; }       # stdout+stderr, exit=
rpo() { (cd "$1" && shift && bash "$P/repos.sh" "$@") 2>/dev/null; }                # stdout only
rpc() { (cd "$1" && shift && bash "$P/repos.sh" "$@"); }                             # as contract_run runs it
field() { printf '%s\n' "$1" | sed -n "s/^$2=//p" | head -1; }

# --- 3. the contracts, in a workspace with one member (app) ------------------------------------------------------
echo "3. the contracts: repos-next and repos-story, from the real script"
mkworld w1 app
ctl issue XX-5 Task "The fix"
ctl issue XX-40 Story "The story"
ctl issue XX-41 Subtask "The first" XX-40
ctl issue XX-42 Subtask "The second" XX-40; ctl links XX-42 XX-41
ctl issue XX-43 Subtask "The other" XX-40
ctl issue XX-44 Subtask "The last" XX-40; ctl links XX-44 XX-42 XX-43
setenv JST_CI_REQUIRED app:ci.yml; setenv JST_CI_REQUIRED_FEATURES app:ci.yml
SB=feature/XX-40-the-story

out=$(rpo "$MAIN" next XX-40 --role reviewer)
is "next: a story with no branch is planned, cut by the script" "$(field "$out" state) $(field "$out" action) $(field "$out" who)" "planned cut script"
out=$(rp "$MAIN" cut XX-40 --role assigner --add app); is "cut: the story's branch in the root and app (the old cut, the assigner's)" "$(field "$out" cut) $(field "$out" members)" "XX-40 app"
out=$(rp "$MAIN" advance XX-40 --role assigner)
is "advance: cuts every ready feature (branch, worktree, members), none blocked" "$(printf '%s\n' "$out" | grep '^did=' | cut -d' ' -f1-3)" \
  "$(printf 'did=cut XX-41 feature/XX-41-the-first\ndid=cut XX-43 feature/XX-43-the-other')"
is "  …XX-43's worktree has app on its branch, cut from the story's" \
  "$(git -C "$WT/worktree-XX-43/app" branch --show-current) $(git -C "$WT/worktree-XX-43/app" rev-parse HEAD)" "feature/XX-43-the-other $(tip app "$SB")"
is "  …and says what remains, and for whom" "$(printf '%s\n' "$out" | grep '^remains=XX-41')" "remains=XX-41 in-progress execute model"
is "  …the lock is released" "$(git --git-dir "$R/parent.git" for-each-ref refs/jsw | wc -l | tr -d ' ')" 0
out=$(rp "$MAIN" advance XX-40 --role assigner)
is "advance: again — idempotent, nothing to cut" "$(printf '%s\n' "$out" | grep -c '^did=')" 0

# XX-41: its work in app, its PR into the story's branch merged, the workspace's pointer landed.
push_change app feature/XX-41-the-first README.md first >/dev/null
ctl pr acme/app 12 feature/XX-41-the-first "$SB"
M12=$(ctl merge acme/app 12)
pointer feature/XX-41-the-first app "$M12"
ctl pr acme/parent 21 feature/XX-41-the-first "$SB"; ctl merge acme/parent 21 >/dev/null
contract_run repos-next feature-ready rpc "$MAIN" next XX-42 --role executor

# XX-43 in review; a finding on the story; development moves.
push_change app feature/XX-43-the-other core/models.py story >/dev/null
H13=$(sha40 456789abcdef); ctl pr acme/app 13 feature/XX-43-the-other "$SB" "$H13"; ctl run acme/app "$H13" ci.yml completed success
ctl comment XX-40 10231 "Finding: the settings page shows no hint for an empty list"
push_change app development dev.txt moved >/dev/null
contract_run repos-story collecting rpc "$MAIN" story XX-40 --role reviewer
contract_run repos-next story-collecting rpc "$MAIN" next XX-40 --role reviewer
reads; rpo "$MAIN" story XX-40 --role reviewer >/dev/null
R4="$(count 'gh acme/parent graphql') $(count 'gh acme/app graphql') $(count 'jira GET /search/jql') $(count 'jira GET /issue/XX-40/comment') $(count 'git fetch')"
is "a story read: one GraphQL query per repo, one Jira search, its comments, one fetch per repo (4 features)" "$R4" "1 1 1 1 2"
ctl prset acme/app 13 last_oid "$(sha40 999)"
contract_run repos-story unknown rpc "$MAIN" story XX-40 --role reviewer
ctl prset acme/app 13 last_oid ""

# XX-44 cut by hand ahead of its blockers: the executor's guard fires (the audit's first bug).
push_change parent feature/XX-44-the-last README.md early "$SB" >/dev/null
contract_run repos-next feature-blocked rpc "$MAIN" next XX-44 --role executor

# XX-43 meets XX-41 in the story's branch: a real conflict, from in-review.
push_change app feature/XX-43-the-other README.md other >/dev/null
contract_run repos-next conflict rpc "$MAIN" next XX-43 --role executor
resolve_merge app feature/XX-43-the-other "$SB" README.md "first and other"
out=$(rpo "$MAIN" next XX-43 --role executor)
is "the conflict resolved by hand: back to in-review" "$(field "$out" state) $(field "$out" from)" "in-review -"

# XX-5, a single issue across the root and app.
push_change parent feature/XX-5-the-fix .keep fix >/dev/null
push_change app feature/XX-5-the-fix fix.txt fix >/dev/null
H11=$(sha40 0123456789ab); ctl pr acme/app 11 feature/XX-5-the-fix development "$H11"; ctl run acme/app "$H11" ci.yml completed success
contract_run repos-next single-in-review rpc "$MAIN" next XX-5 --role reviewer
push_change app development dev.txt "moved again" >/dev/null
ctl status "$H11" jsw/review success "v1 approved · reviewer · run app:412"
contract_run repos-next single-approved rpc "$MAIN" next XX-5 --role reviewer
ctl set acme/app errors "Something went wrong while executing your query."
contract_run repos-next unknown rpc "$MAIN" next XX-5 --role reviewer
ctl set acme/app errors ""
M11=$(ctl merge acme/app 11)
contract_run repos-next landing rpc "$MAIN" next XX-5 --role reviewer
pointer feature/XX-5-the-fix app "$M11"
H4=$(sha40 89abcdef0123); ctl pr acme/parent 4 feature/XX-5-the-fix development "$H4"
ctl status "$H4" jsw/review success "v1 approved · reviewer · run app:413"; ctl merge acme/parent 4 >/dev/null
contract_run repos-next merged rpc "$MAIN" next XX-5 --role reviewer
contract_run repos-next not-an-issue rpc "$MAIN" next XX-404 --role reviewer
contract_run repos-story not-a-story rpc "$MAIN" story XX-5 --role reviewer

# The story waits: XX-42 Done with nothing merged, XX-44 re-linked to an issue outside the story.
ctl jstatus XX-42 Done
ctl merge acme/app 13 >/dev/null
pointer feature/XX-43-the-other app "$(tip app "$SB")" "$SB"
ctl pr acme/parent 23 feature/XX-43-the-other "$SB"; ctl merge acme/parent 23 >/dev/null
ctl issue XX-50 Task "Outside"; ctl links XX-44 XX-50
ctl comment XX-40 10232 "Finding dismissed: 10231 the hint ships with XX-43"
contract_run repos-story waiting rpc "$MAIN" story XX-40 --role reviewer

# XX-42 and XX-44 taken out of the story; QA required; development conflicts with the story: a refresh feature.
ctl issue XX-42 Task "The second"; ctl issue XX-44 Task "The last"; ctl links XX-44
setenv JST_QA required
push_change app development core/models.py dev >/dev/null
ctl issue XX-45 Subtask "Refresh: development into the story" XX-40
reads; rpo "$MAIN" story XX-40 --role reviewer >/dev/null
is "  …the same reads with 3 features as with 4" \
  "$(count 'gh acme/parent graphql') $(count 'gh acme/app graphql') $(count 'jira GET /search/jql') $(count 'jira GET /issue/XX-40/comment') $(count 'git fetch')" "$R4"
rpo "$MAIN" advance XX-40 --role assigner >/dev/null
contract_run repos-story refresh-feature rpc "$MAIN" story XX-40 --role reviewer

# The refresh feature resolved and merged; the story is current: QA, round 1 failed.
resolve_merge app feature/XX-45-refresh-development-into-the-story development core/models.py "story and dev"
ctl pr acme/app 14 feature/XX-45-refresh-development-into-the-story "$SB"; M14=$(ctl merge acme/app 14)
pointer feature/XX-45-refresh-development-into-the-story app "$M14" development   # the root refreshed too
ctl pr acme/parent 24 feature/XX-45-refresh-development-into-the-story "$SB"; ctl merge acme/parent 24 >/dev/null
git -C "$MAIN" fetch -q origin; git -C "$MAIN" branch -q -f "$SB" "$(git -C "$MAIN" rev-list --max-parents=0 HEAD | head -1)"
out=$(rp "$MAIN" advance XX-40 --role reviewer)
is "advance: the story's worktree for QA, from origin's story branch, not the stale local one (the audit's third bug)" \
  "$(git -C "$WT/worktree-XX-40" rev-parse HEAD)" "$(tip parent "$SB")"
for r in parent app; do ctl status "$(tip "$r" "$SB")" jsw/qa failure "v1 failed · round 1 · run app:415"; done
ctl comment XX-40 10240 "Finding: QA round 1, plan XX-43 step 4: the saved filter is lost on reload"
contract_run repos-story failed rpc "$MAIN" story XX-40 --role reviewer

# The user confirmed a fixes feature; it merges; round 2 passes; the story's own PR opens, then its approval.
ctl issue XX-46 Subtask "Fixes: round 1" XX-40
rpo "$MAIN" advance XX-40 --role assigner >/dev/null
push_change app feature/XX-46-fixes-round-1 filter.txt kept >/dev/null
ctl pr acme/app 15 feature/XX-46-fixes-round-1 "$SB"; M15=$(ctl merge acme/app 15)
pointer feature/XX-46-fixes-round-1 app "$M15"
ctl pr acme/parent 25 feature/XX-46-fixes-round-1 "$SB"; ctl merge acme/parent 25 >/dev/null
ctl comment XX-40 10241 "Finding dismissed: 10240 fixed by XX-46"
for r in parent app; do ctl status "$(tip "$r" "$SB")" jsw/qa success "v1 passed · round 2 · run app:416"; done
H20=$(sha40 abcdef012345); ctl pr acme/app 20 "$SB" development "$H20"; ctl run acme/app "$H20" ci.yml completed success
contract_run repos-story qa-passed rpc "$MAIN" story XX-40 --role reviewer
ctl status "$H20" jsw/review success "v1 approved · reviewer · run app:417"
contract_run repos-next story-approved rpc "$MAIN" next XX-40 --role reviewer

# --- a workspace with two members: half merged --------------------------------------------------------------------
mkworld w2 app server
ctl issue XX-5 Task "The fix"
setenv JST_CI_REQUIRED "app:ci.yml server:ci.yml"
push_change parent feature/XX-5-the-fix .keep fix >/dev/null
push_change app feature/XX-5-the-fix fix.txt fix >/dev/null; push_change server feature/XX-5-the-fix fix.txt fix >/dev/null
H11=$(sha40 0123456789ab); H7=$(sha40 fedcba987654)
ctl pr acme/app 11 feature/XX-5-the-fix development "$H11"; ctl pr acme/server 7 feature/XX-5-the-fix development "$(sha40 77)"
ctl status "$H11" jsw/review success "v1 approved · reviewer · run app:412"; ctl status "$(sha40 77)" jsw/review success "v1 approved · reviewer · run app:412"
ctl run acme/app "$H11" ci.yml completed success
out=$(rpo "$MAIN" next XX-5 --role reviewer)
is "two members, both approved: merge both, then land" "$(field "$out" state) $(field "$out" reason)" \
  "approved a jsw/review success covers every head: merge app#11 and server#7, then land; CI pending on server#7: merge once it's green"
ctl merge acme/app 11 >/dev/null
out=$(rpo "$MAIN" next XX-5 --role reviewer)
is "one merged, the other still covered: merging" "$(field "$out" state) $(field "$out" action) $(field "$out" who)" "merging merge user"
ctl pr acme/server 7 feature/XX-5-the-fix development "$H7"; ctl run acme/server "$H7" ci.yml in_progress
contract_run repos-next stopped rpc "$MAIN" next XX-5 --role reviewer

# --- 4. scenarios -------------------------------------------------------------------------------------------------
echo "4. scenarios: a single repo, the audit's bugs, partial reads, the lock and the lease, jira.sh"
mkworld ws
ctl issue XX-7 Task "A single one"
ctl issue XX-60 Story "Solo story"
ctl issue XX-61 Subtask "Base piece" XX-60
ctl issue XX-62 Subtask "Next piece" XX-60; ctl links XX-62 XX-61
SB=feature/XX-60-solo-story

# A single issue on layer 1, in one repo: ready, in-progress, in-review, approved, merged.
# nx <KEY> [<field>…] — next's fields (default: state action who), space-separated; the output kept in OUT.
nx() { local k="$1" f; shift; OUT=$(rpo "$MAIN" next "$k" --role reviewer); [ $# -gt 0 ] || set -- state action who
       for f; do printf '%s\n' "$(field "$OUT" "$f")"; done | paste -sd' ' -; }
is "single repo, a single issue with no branch: ready, cut by the script" "$(nx XX-7)" "ready cut script"
push_change parent feature/XX-7-a-single-one work.txt w >/dev/null
is "  …a branch, no PR: in-progress, the executor's" "$(nx XX-7)" "in-progress execute model"
ctl pr acme/parent 31 feature/XX-7-a-single-one development
is "  …its PR open: in-review" "$(nx XX-7)" "in-review review model"
ctl status "$(tip parent feature/XX-7-a-single-one)" jsw/review failure "v1 changes requested · reviewer · run session:4f1c2a9e-0b7d-4c3e-9a51-6d2f8e0b1c47"
is "  …changes requested: back to the executor" "$(nx XX-7)" "in-progress execute model"
push_change parent feature/XX-7-a-single-one work.txt w2 >/dev/null
is "  …new commits, no verdict on them: in-review again" "$(nx XX-7)" "in-review review model"
ctl status "$(tip parent feature/XX-7-a-single-one)" jsw/review success "v1 approved · reviewer · run app:9" other-account
is "  …an approval the bot didn't post: stopped, record-invalid" "$(nx XX-7 state action who code)" "stopped decide user record-invalid"
ctl status "$(tip parent feature/XX-7-a-single-one)" jsw/review success "v1 approved · reviewer · run app:9"
is "  …approved on its head: the user merges" "$(nx XX-7)" "approved merge user"
ctl merge acme/parent 31 >/dev/null
is "  …merged and reachable: nothing to do, ready for Done" "$(nx XX-7 state action who notice)" "merged - - ready-for-done"
ctl jstatus XX-7 Done
is "  …once Done: no notice" "$(nx XX-7 state action who notice)" "merged - - -"
ctl prset acme/parent 31 merge_oid "$(sha40 abc)"
is "a merge commit git can't find: unknown (merge-base 128), exit 4" "$(nx XX-7); $(rp "$MAIN" next XX-7 --role reviewer | tail -1)" "unknown retry -; exit=4"
ctl prset acme/parent 31 merge_oid "$(push_change parent side/elsewhere side.txt s)"
is "a merge commit not on its base: stopped, merged-not-in-base" "$(nx XX-7 state action who code)" "stopped decide user merged-not-in-base"

# A story in a single repo: advance cuts its branch, then (read again) its first feature.
out=$(rp "$MAIN" advance XX-60 --role assigner)
is "advance on a planned story: its branch, then its ready feature, in one run" "$(printf '%s\n' "$out" | grep '^did=' | cut -d' ' -f1-3)" \
  "$(printf 'did=cut XX-60 %s\ndid=cut XX-61 feature/XX-61-base-piece' "$SB")"
is "  …XX-62 waits for XX-61" "$(printf '%s\n' "$out" | grep '^remains=XX-6[12]')" "remains=XX-61 in-progress execute model"
out=$(rp "$MAIN" next XX-62 --role executor)
is "the executor's guard: a blocked feature exits 3" "$(field "$out" state) $(printf '%s\n' "$out" | tail -1)" "blocked exit=3"
push_change parent feature/XX-61-base-piece base.txt b >/dev/null
ctl pr acme/parent 41 feature/XX-61-base-piece "$SB"; ctl merge acme/parent 41 >/dev/null
# The audit's second bug: a merged feature whose branch was deleted reads merged, not ready again.
git --git-dir "$R/parent.git" branch -q -D feature/XX-61-base-piece
git -C "$MAIN" worktree remove -f "$WT/worktree-XX-61"; git -C "$MAIN" branch -q -D feature/XX-61-base-piece
is "a merged feature whose branch is gone reads merged (found by its PR into the story's branch)" "$(nx XX-61)" "merged - -"
out=$(rp "$MAIN" advance XX-60 --role assigner)
is "advance: XX-62 became ready, cut it" "$(printf '%s\n' "$out" | grep '^did=' | cut -d' ' -f1-3)" "did=cut XX-62 feature/XX-62-next-piece"
# A commit on the story's branch no rule covers: stopped, foreign-commit.
push_change parent "$SB" stray.txt s >/dev/null
out=$(rpo "$MAIN" story XX-60 --role reviewer)
is "a commit pushed straight onto the story's branch: stopped, foreign-commit" "$(field "$out" state) $(field "$out" code)" "stopped foreign-commit"

# Every partial read is unknown, never none (§12), and advance changes nothing on one.
reads_unknown() { # reads_unknown <label> — next XX-7's state, and advance's exit
  local o; o=$(rpo "$MAIN" next XX-7 --role reviewer)
  is "$1: unknown" "$(field "$o" state) $(rp "$MAIN" advance XX-60 --role assigner | tail -1)" "unknown exit=4"; }
ctl set acme/parent has_next 1;     reads_unknown "GraphQL: hasNextPage";               ctl set acme/parent has_next ""
ctl set acme/parent total_extra 1;  reads_unknown "GraphQL: totalCount above the nodes"; ctl set acme/parent total_extra ""
ctl set acme/parent errors boom;    reads_unknown "GraphQL: errors with partial data";  ctl set acme/parent errors ""
ctl set acme/parent moved_ref development; reads_unknown "a ref the query and the fetch disagree on"; ctl set acme/parent moved_ref ""
ctl jset search_no_islast true;     reads_unknown "Jira: no final isLast page";        ctl jset search_no_islast false
ctl jset comments_total_extra true
is "Jira: a story's comment list whose total exceeds what came back: unknown" "$(field "$(rpo "$MAIN" story XX-60 --role reviewer)" state)" unknown
ctl jset comments_total_extra false
ctl jset page 1; ctl jset comment_page 1
ctl comment XX-60 1 "Finding: one"; ctl comment XX-60 2 "Finding: two"
out=$(rpo "$MAIN" story XX-60 --role reviewer)
is "Jira: one issue per page, one comment per page: still a complete read" "$(field "$out" state) $(field "$out" findings)" "stopped 2"
ctl jset page 100; ctl jset comment_page 100

# The lock: a fresh one held elsewhere refuses advance; a stale one is taken over and reported.
lockref() { # lockref <story> <age in s> — someone else's lock on origin
  local c; c=$(printf 'jsw lock %s\nholder=someone@elsewhere pid 1\nsince=%s\n' "$1" "$(( $(date +%s) - $2 ))" | git --git-dir "$R/parent.git" commit-tree "$(git --git-dir "$R/parent.git" mktree </dev/null)")
  git --git-dir "$R/parent.git" update-ref "refs/jsw/lock/$1" "$c"; }
ctl issue XX-63 Subtask "Third piece" XX-60
git --git-dir "$R/parent.git" update-ref -d "refs/heads/$SB~0" 2>/dev/null
lockref XX-60 5
out=$(rp "$MAIN" advance XX-60 --role assigner)
is "lock: held by another writer, advance refuses and cuts nothing" "$(printf '%s\n' "$out" | sed -n 's/ (refs.*//; s/ since [0-9]*s ago//p' | head -1); $(printf '%s\n' "$out" | tail -1); $(git --git-dir "$R/parent.git" branch --list 'feature/XX-63*' | wc -l | tr -d ' ')" \
  "error=XX-60 is locked by someone@elsewhere pid 1; exit=1; 0"
lockref XX-60 5000
out=$(rp "$MAIN" advance XX-60 --role assigner)
is "lock: a stale one is taken over, said on stderr, and the work done" "$(printf '%s\n' "$out" | grep -c 'took over a stale lock on XX-60') $(printf '%s\n' "$out" | grep -c '^did=cut XX-63')" "1 1"
is "  …and released after" "$(git --git-dir "$R/parent.git" for-each-ref refs/jsw/lock | wc -l | tr -d ' ')" 0

# The lease: one run's worktree; another holder is refused; show; clear.
W63="$WT/worktree-XX-63"
is "lease take" "$(cd "$W63" && bash "$P/repos.sh" lease take --holder run-1 | sed -n 's/^holder=//p')" run-1
is "lease take by another run, while fresh: refused" "$(cd "$W63" && bash "$P/repos.sh" lease take --holder run-2 | sed 's/ since.*//'; echo "exit=$?")" \
  "error=$W63 is leased by run-1
exit=0"
is "lease show" "$(cd "$W63" && bash "$P/repos.sh" lease show | grep -E '^(holder|stale)=' | paste -sd' ' -)" "holder=run-1 stale=no"
is "lease clear" "$(cd "$W63" && bash "$P/repos.sh" lease clear >/dev/null; bash "$P/repos.sh" lease show)" "lease=none"

# --- record review (JSW-87, stories-spec.md §10): the verdict as jsw/review, posted and read back ------------------
# rec_world <world> [member] — XX-8, a single issue in review: its branch pushed (in the member, with one), its PR
# open, and its worktree checked out on it (the member too), as the reviewer finds it. Sets W8, RREPO (the repo with
# the PR: . or the member), RSLUG, RDIR (that repo's checkout in the worktree).
rec_world() {
  local m="${2:-}"
  mkworld "$1" ${m:+"$m"}
  ctl issue XX-8 Task "Recorded"
  push_change parent feature/XX-8-recorded work.txt w >/dev/null
  W8="$WT/worktree-XX-8"
  git -C "$MAIN" fetch -q origin; git -C "$MAIN" worktree add -q "$W8" -b feature/XX-8-recorded origin/feature/XX-8-recorded 2>/dev/null
  cp "$MAIN/.jst/jira-sdlc-tools.local.env" "$W8/.jst/"   # what ensure_local_env gives a worktree
  if [ -n "$m" ]; then
    push_change "$m" feature/XX-8-recorded app.txt a >/dev/null
    git -C "$W8" submodule -q update --init "$m" 2>/dev/null
    git -C "$W8/$m" fetch -q origin; git -C "$W8/$m" checkout -q -B feature/XX-8-recorded origin/feature/XX-8-recorded
    RREPO=$m; RSLUG=acme/$m; RDIR="$W8/$m"; ctl pr "acme/$m" 52 feature/XX-8-recorded development
  else
    RREPO=.; RSLUG=acme/parent; RDIR=$W8; ctl pr acme/parent 51 feature/XX-8-recorded development
  fi
}
# rec <JSW_RUN or -> <args…> — record review from XX-8's worktree; stdout+stderr, then exit=.
rec() { local run="$1"; shift
        (cd "$W8" && if [ "$run" = - ]; then env -u JSW_RUN bash "$P/repos.sh" record review "$@" --role reviewer
                     else JSW_RUN=$run bash "$P/repos.sh" record review "$@" --role reviewer; fi; echo "exit=$?") 2>&1; }
# rv — next XX-8's review column for the repo with the PR.
rv() { rpo "$MAIN" next XX-8 --role reviewer | awk -F'\t' -v r="$RREPO" '$1 == r { print $7 }'; }
# record_of <sha> — the newest jsw/review on <sha> in the fake, as the record contract's case is written.
record_of() { python3 - "$FAKE_STATE/gh.json" "$1" <<'PY'
import json, sys
st = json.load(open(sys.argv[1])); s = [r for r in st["statuses"].get(sys.argv[2], []) if r["context"] == "jsw/review"][-1]
print(f"context={s['context']}\nstate={s['state']}\ndescription={s['description']}\ncreator={'bot' if s.get('creator', st['viewer']) == st['viewer'] else 'other'}")
PY
}

for layout in single workspace; do
  if [ "$layout" = single ]; then rec_world rs; else rec_world rw app; fi
  L="record review ($layout)"
  H=$(git -C "$RDIR" rev-parse HEAD)
  out=$(cd "$W8" && env -u JSW_RUN -u CLAUDE_CODE_SESSION_ID bash "$P/repos.sh" record review approved --role reviewer; echo "exit=$?")
  is "$L: no run to name, nothing posted" "$(printf '%s\n' "$out" | sed 's/ (a run.*//' | paste -sd';' -); $(rv)" "error=no run to name: neither JSW_RUN;exit=1; none"
  # A stale read right after the write: GitHub still answers none, so the next read is unknown, then approved.
  ctl set "$RSLUG" stale 1
  out=$(rec 412 approved)
  is "$L: approved, posted on the PR's head" "$(printf '%s\n' "$out" | sed 's/ 2026-.*//')" \
    "$(printf 'recorded=%s#%s %s success\nrecord=v1 approved · reviewer · run app:412\nexit=0' "$( [ "$RREPO" = . ] && echo parent || echo "$RREPO")" "$( [ "$RREPO" = . ] && echo 51 || echo 52)" "${H:0:12}")"
  is "  …the lock is released, and the ledger keeps what it posted" \
    "$(git --git-dir "$R/parent.git" for-each-ref --format='%(refname)' refs/jsw); $(git --git-dir "$R/parent.git" log -1 --format=%B refs/jsw/posted/XX-8 | grep -c "^posted=$H jsw/review 900")" \
    "refs/jsw/posted/XX-8; 1"
  out=$(rpo "$MAIN" next XX-8 --role reviewer)
  is "  …read right after it, GitHub answering the older status: unknown, read again" "$(field "$out" state) $(field "$out" action)" "unknown retry"
  ctl reveal; ctl set "$RSLUG" stale ""
  is "  …read again once GitHub shows it: approved, the user's merge" "$(nx XX-8) $(rv)" "approved merge user success"
  [ "$layout" = single ] && contract_is record-review approved "$(record_of "$H")"
  # A push since the review: the record names the old head, the new one has none.
  push_change "$( [ "$RREPO" = . ] && echo parent || echo "$RREPO")" feature/XX-8-recorded work2.txt more >/dev/null
  is "  …new commits pushed: in-review again (no status on them)" "$(nx XX-8)" "in-review review model"
  out=$(rec 412 approved)
  is "  …a verdict on a head this worktree hasn't checked out: refused, nothing posted" \
    "$(printf '%s\n' "$out" | sed -n 's/^error=\([^ ]*\)'"'"'s head [0-9a-f]* isn'"'"'t the HEAD checked out here.*/\1 refused/p'); $(printf '%s\n' "$out" | tail -1); $(rv)" \
    "$( [ "$RREPO" = . ] && echo parent#51 || echo app#52) refused; exit=1; none"
  git -C "$RDIR" pull -q --ff-only origin feature/XX-8-recorded 2>/dev/null; H=$(git -C "$RDIR" rev-parse HEAD)
  out=$(rec 412 changes-requested)
  is "  …changes requested on the new head: the executor's turn" "$(printf '%s\n' "$out" | tail -1) $(nx XX-8) $(rv)" "exit=0 in-progress execute model failure"
  [ "$layout" = single ] && contract_is record-review changes-requested "$(record_of "$H")"
  # A look-alike: an approval another account posted is no record.
  ctl status "$H" jsw/review success "v1 approved · reviewer · run app:412" other-account
  is "  …a look-alike (another account's approval): stopped, record-invalid" "$(nx XX-8 state action who code) $(rv)" "stopped decide user record-invalid invalid"
  out=$(cd "$W8" && env -u JSW_RUN CLAUDE_CODE_SESSION_ID=4f1c2a9e-0b7d-4c3e-9a51-6d2f8e0b1c47 bash "$P/repos.sh" record review approved --role reviewer; echo "exit=$?")
  is "  …the reviewer's own record supersedes it (headless: the session names the run): approved" \
    "$(printf '%s\n' "$out" | sed -n 's/^record=//p') $(nx XX-8)" "v1 approved · reviewer · run session:4f1c2a9e-0b7d-4c3e-9a51-6d2f8e0b1c47 approved merge user"
  [ "$layout" = single ] && contract_is record-review headless "$(record_of "$H")"
  is "  …the ledger keeps all three posts" "$(git --git-dir "$R/parent.git" log -1 --format=%B refs/jsw/posted/XX-8 | grep -c '^posted=')" 3
done

# Every case of the record contract, read by the machine as it says (reads=): posted on the head, then next's review.
for c in $(sed -n 's/^=== \([^ ]*\).*/\1/p' "$CONTRACTS_DIR/record-review.txt"); do
  want=$(sed -n "s/^=== $c .*reads=\([^ ]*\).*/\1/p" "$CONTRACTS_DIR/record-review.txt")
  body=$(contract_body record-review "$c")
  v() { printf '%s\n' "$body" | sed -n "s/^$1=//p"; }
  creator=$(v creator); [ "$creator" = bot ] && creator=bot || creator=other-account
  ctl status "$H" "$(v context)" "$(v state)" "$(v description)" "$creator"
  got=$(rv); case "$got" in success) got=approved ;; failure) got=changes-requested ;; esac
  if [ "$got" = "$want" ]; then ok "contract record-review/$c: the machine reads it $want"; st=ok
  else no "contract record-review/$c: reads=$want, the machine reads $got"; st=FAIL; fi
  [ -n "${CONTRACT_LOG:-}" ] && printf 'record-review\t%s\t%s\n' "$c" "$st" >> "$CONTRACT_LOG"
done
use ws

# jira.sh: the paged reads and the keyed create.
J() { (cd "$MAIN" && bash "$P/jira.sh" --role assigner "$@"); }
ctl jset page 1
reads; out=$(J issue search --jql "key = XX-60 OR parent = XX-60" --fields summary)
is "jira.sh issue search: every page, joined, isLast" "$(printf '%s' "$out" | jq -c '[.issues[].key], .isLast' | paste -sd' ' -) $(count 'jira GET /search/jql')" \
  '["XX-60","XX-61","XX-62","XX-63"] true 4'
ctl jset search_no_islast true
is "jira.sh issue search: no final isLast is incomplete, exit 9" "$(J issue search --jql "key = XX-60 OR parent = XX-60" 2>&1; echo "exit=$?")" \
  "jira: incomplete: the search returned no final isLast page
exit=9"
ctl jset search_no_islast false; ctl jset page 100
ctl jset comment_page 1
is "jira.sh comment list: every page, joined" "$(J issue comment list XX-60 | jq -c '[.comments[].id], .total' | paste -sd' ' -)" '["1","2"] 2'
ctl jset comments_total_extra true
is "jira.sh comment list: fewer than total is incomplete, exit 9" "$(J issue comment list XX-60 2>&1; echo "exit=$?")" \
  "jira: incomplete: 2 of 3 comments on XX-60 came back
exit=9"
ctl jset comments_total_extra false; ctl jset comment_page 100
printf 'A fixes feature.\n' > "$LAB/desc.txt"
k1=$(J issue create --project XX --type Subtask --parent XX-60 --summary "Fixes: round 1" --desc-file "$LAB/desc.txt" --create-key qa-XX-60-r1)
k2=$(J issue create --project XX --type Subtask --parent XX-60 --summary "Fixes: round 1" --desc-file "$LAB/desc.txt" --create-key qa-XX-60-r1)
is "jira.sh issue create --create-key: a re-run finds the first one, never a second" "$k1 $k2 $(python3 -c "import json; print(sum(1 for i in json.load(open('$FAKE_STATE/jira.json'))['issues'].values() if 'jsw-key-qa-XX-60-r1' in i.get('labels', [])))")" "XX-64 XX-64 1"

echo
echo "check-machine: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
