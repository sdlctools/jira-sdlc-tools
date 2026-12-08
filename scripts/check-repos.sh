#!/usr/bin/env bash
# check-repos.sh — regression checks for how the scripts find the project, in
# projects that hold their repos as git submodules, and proof that a
# single-repo project sees no change.
#
#   1. jst_root (posix/_jst_root.sh) resolves the project root from every place
#      a skill can run: the root, a subfolder, a member submodule, a nested
#      submodule, a linked worktree and its members, a project vendored into an
#      unrelated repo, and outside any repo.
#   2. The single-repo regression: statuscheck's table from this checkout must
#      match the one from the commit this branch is based on — for a plain repo
#      and for a repo whose only submodule is vendored, each in the main
#      checkout and in a linked worktree — except for the `repo_strategy |
#      INFO | single` row, which must appear exactly once: added when the base
#      predates it (JST-322), unchanged once it has it. Submodules support must not
#      change anything else for a project that doesn't use it. Likewise the two
#      stack rows a project without a stack prints (`stack_doc | INFO | no …`,
#      `stack | INFO | no …`, onboarding slice 3): each exactly once, added when
#      the base predates them. A base from before
#      JST-331 (statuscheck still logging gh in) also may differ on the three gh
#      rows and the gh_auth remedy, which that change rewrote.
#   3. repos.sh (strategy, list) against golden output, and the statuscheck
#      rows built from it, on a parent with members, a pinned submodule, an
#      uninitialized member and invalid JST_MEMBERS values.
#   4–5. prs, gate and land; provision, sync, push, open-prs and remove-check,
#      with a fake gh and real git.
#   6. conflicts (JSW-32): dry-run merges against the base and between two
#      issue branches, the gate's phase=conflict and how a hand resolution
#      lifts it, a git too old for merge-tree, and the gitlink case: a pointer
#      both sides moved, a pause only when neither contains the other, and
#      land's own fix (base_merged=).
#   7. stories (JSW-72): plan (a fake curl answers as Jira does, with a fake gh)
#      through every feature and story state, a cycle, and its errors; cut for a
#      story's branch, a ready feature and the story's worktree, and its
#      refusals; the story base: a feature's member PRs target the story's
#      branch, and provision --add grows the story into a member.
#
# Builds throwaway repos in $TMPDIR with local bare remotes. No credentials,
# and no network beyond what statuscheck's own gh/Jira rows do (GITHUB_PAT_TOKEN
# is blank, as in check-ensure-local-env.sh, so gh is never even started; where
# a fake gh answers instead, the token is a fake one, since gh.sh refuses none).
#
# Usage:  bash scripts/check-repos.sh [--ports] [--sweep [<verb>…]] [--base <ref>]
#           --ports   also run the win/ ports (needs pwsh; skipped when absent):
#                     Get-JstRoot must agree with jst_root, and statuscheck.ps1
#                     gets the same old-vs-new regression
#           --sweep   the verdict sweeps alone, instead of the default run (JSW-105,
#                     JSW-108): each git call of a verb failing in turn (vsweep,
#                     csweep). Name verbs to sweep only those: since, resolutions,
#                     gate, remove-check, plan, cut, conflicts (none: every one).
#                     It builds only the fixtures the named verbs' sweeps need; the
#                     default run's checks on that path still run, as silent
#                     guards (a sweep on a broken fixture proves nothing).
#                     SWEEP_SHARD=k/n runs only the calls whose number is k
#                     modulo n, as check-machine.sh's. Minutes per verb (measured
#                     locally, JSW-108: plan 5 min 43 s, gate 3 min 47 s, cut 2 min
#                     6 s, the rest under 1 min 30 s; every verb in one run 12 min
#                     37 s), so not in the default run (1 min 43 s): CI's
#                     repos-sweep matrix runs one job per verb (validator.yml). A
#                     run that changed a verb sweeps only that verb (AGENTS.md).
#                     Each verb's sweep cases are declared (SWEEP_CASES, the one
#                     list; JSW-112): every case of a verb asked for (each named
#                     one, or every one) not reached, once per port, fails the run
#                     naming it (its line sat in no block the run went through;
#                     JSW-109 caught only a verb with none), and so does a case
#                     reached but not declared, or reached twice. A shard counts
#                     as having run a case once it reaches its line. A sweep whose
#                     healthy run counted no git call (a broken fixture, a counter
#                     that didn't record) fails, naming it. The default run checks
#                     that validator.yml's repos-sweep matrix has the declared verbs
#           --base    the commit to compare statuscheck against (default: the
#                     merge base of HEAD and origin/development, else development)
# Exit 0 — every check passed. Exit 1 — at least one failed, named on stdout.
# Exit 2 — a usage error (an unknown argument, verb or SWEEP_SHARD).

set -u
cd "$(dirname "$0")/.." || exit 1
ROOT=$PWD
SCRIPTS=plugins/jira-sdlc/skills/_shared/scripts
HELPER="$ROOT/$SCRIPTS/posix/_jst_root.sh"
PSHELPER="$ROOT/$SCRIPTS/win/_jst_root.ps1"
PORTS="" BASE="" VSWEEP="" VONLY=""
# The sweeps' cases (JSW-112), `<verb>: <label>`, one per vsweep/csweep line, the label as that line passes it: the one
# list. The verbs are its own (SWEEP_VERBS), --sweep checks every case of each verb it sweeps against it, and a label
# names one case of its verb (a label used twice fails). A new sweep line is a new line here.
read -r -d '' SWEEP_CASES <<'CASES'
since: approved: the approved commit is the head
since: approved: a clean base merge since
since: resolution-review
since: full: a plain commit since
resolutions: an agent's merge, a hand merge and a clean one
gate: merged (the pointers on the base)
gate: review-landing, the pointers on the root PR's branch and on the base
gate: review-landing (the pointers on the root PR's branch)
gate: land (the root PR open, the pointers nowhere)
gate: review (a member PR open beside the root's)
gate: land: another landing moved a pointer the root PR moves too (gitlink)
remove-check: everything pushed (safe)
remove-check: a commit pushed nowhere (unpushed)
remove-check: commits on no remote, the head of a merged PR (safe)
plan: the story's PR open (landing)
plan: with members, a merged feature (its member PR and its landing PR)
plan: with members, the story's PRs open (landing)
cut: with members, a merged feature (refused)
conflicts: one migration number under two names, against the base and another branch
conflicts: a migration the merge base has, edited (sensitive)
conflicts: a pointer both sides moved, one containing the other (gitlink)
conflicts: pointers that diverged (conflict)
CASES
SWEEP_VERBS=$(printf '%s\n' "$SWEEP_CASES" | sed 's/: .*//' | awk '!seen[$0]++' | paste -sd' ' -)
while [ $# -gt 0 ]; do
  case "$1" in
    --ports) PORTS=1; shift ;;
    --sweep) VSWEEP=1; shift
             while [ $# -gt 0 ] && [ "${1#-}" = "$1" ]; do
               case " $SWEEP_VERBS " in
                 *" $1 "*) VONLY="${VONLY:+$VONLY }$1"; shift ;;
                 *) echo "check-repos: --sweep: no sweep for '$1' (one of: $SWEEP_VERBS)" >&2; exit 2 ;;
               esac
             done ;;
    --base)  BASE="${2:-}"; shift 2 ;;
    *) echo "check-repos: unknown argument '$1'" >&2; exit 2 ;;
  esac
done
if [ -n "${SWEEP_SHARD:-}" ]; then   # read by the sweeps only: the default run ignores it
  [[ "$SWEEP_SHARD" =~ ^[0-9]+/[0-9]+$ ]] && [ "${SWEEP_SHARD%/*}" -lt "${SWEEP_SHARD#*/}" ] \
    || { echo "check-repos: SWEEP_SHARD='$SWEEP_SHARD' is not k/n with 0 <= k < n" >&2; exit 2; }
fi
if [ -n "$PORTS" ] && ! command -v pwsh >/dev/null 2>&1; then
  echo "check-repos: pwsh not installed — skipping the win/ ports"; PORTS=""
fi

LAB=$(cd "$(mktemp -d)" && pwd -P)   # -P: git reports physical paths
export XDG_CONFIG_HOME="$LAB/xdg-config"   # no machine default profile (JSW-37) reaches the fixtures
cleanup() { rm -rf "$LAB"; }
trap cleanup EXIT

PASS=0; FAIL=0; REACHED=""   # REACHED: the sweep lines this run reached, `<port> <verb>: <label>` (one line per sweep)
# With --sweep, a check that isn't a sweep's own line is a guard on a sweep's fixture (the default run's check, on the
# path that builds it): silent and uncounted when it passes, a failure when it doesn't.
ok() { case "$VSWEEP:$1" in 1:sweep:*|:*) PASS=$((PASS+1)); printf '  ok    %s\n' "$1" ;; esac; }
no() { FAIL=$((FAIL+1)); case "$VSWEEP:$1" in 1:sweep:*|:*) printf '  FAIL  %s\n' "$1" ;; *) printf '  FAIL  a sweep'"'"'s fixture: %s\n' "$1" ;; esac; }
# sw_on <verb…> — with --sweep, any of these verbs' sweeps asked for (every one when none was named); never without it
sw_on() { local x; [ -n "$VSWEEP" ] || return 1; [ -n "$VONLY" ] || return 0
  for x; do case " $VONLY " in *" $x "*) return 0 ;; esac; done; return 1; }
# runs [<verb>…] — does this run go through a block: the default run always; --sweep only when the block builds the
# fixture of one of these verbs' sweeps (none named: the default run's alone)
runs() { [ -z "$VSWEEP" ] && return 0; [ $# -gt 0 ] && sw_on "$@"; }
# shard_skip <i> — SWEEP_SHARD=k/n: call i is another shard's (i modulo n isn't k), as check-machine.sh's
shard_skip() { [ -n "${SWEEP_SHARD:-}" ] && [ $(( $1 % ${SWEEP_SHARD#*/} )) -ne "${SWEEP_SHARD%/*}" ]; }
is() { if [ "$2" = "$3" ]; then ok "$1"; else no "$1 (want '$3', got '$2')"; fi; }
. "$ROOT/scripts/lib/contracts.sh"
dup=$(printf '%s\n' "$SWEEP_CASES" | sort | uniq -d | paste -sd';' -)
[ -z "$dup" ] || no "sweep: SWEEP_CASES declares a case twice (a label names one case of its verb): $dup"
# sw_reached <verb> <label> — this sweep line was reached (the port in $port), whatever SWEEP_SHARD left it to fail
sw_reached() { REACHED="$REACHED${port:-sh} $1: $2
"; }
# sw_count <counter file> — the healthy run's call count; none (no file, an empty one, 0) prints 0 and returns 1: a
# fixture that broke before the verb ran, or a counter that didn't record, never a sweep of nothing that passes
sw_count() { local c; c=$(cat "$1" 2>/dev/null)
  case "$c" in ''|0|*[!0-9]*) printf '0'; return 1 ;; esac; printf '%s' "$c"; }   # contract_run: the contract files' cases (check-contracts.sh)
CONTRACT_SHAS=1                       # the fixtures' commits are new each run

# Fixtures — the same shapes as check-ensure-local-env.sh's mkproj/mkmember.
gsub() { git -c protocol.file.allow=always "$@"; }
mkrepo() { # mkrepo <dir> — a committed repo on development, no .jst/
  mkdir -p "$1"; git -C "$1" init -q -b development
  git -C "$1" config user.email t@t; git -C "$1" config user.name t
  echo x > "$1/README.md"; git -C "$1" add README.md; git -C "$1" commit -qm init
}
mkproj() { # mkproj <dir> — a repo with .jst/ as jst-install leaves it (untracked)
  mkrepo "$1"; mkdir -p "$1/.jst" "$1/src"
  printf 'PROJECT-KEY=XX\nDEFAULT_BASE_BRANCH=development\nPRODUCTION_BRANCH=main\n' > "$1/.jst/jira-sdlc-tools.env"
  printf 'jira-sdlc-tools.local.env\n' > "$1/.jst/.gitignore"
  printf 'JIRA_ACCOUNT_URL=example.invalid\nGITHUB_PAT_TOKEN=\n' > "$1/.jst/jira-sdlc-tools.local.env"
}
mkremote() { # mkremote <remotes-dir> <name> [<nested-name>] — a bare repo, optionally holding a submodule
  local r="$1" n="$2"
  mkrepo "$r/seed-$n"
  if [ -n "${3:-}" ]; then
    gsub -C "$r/seed-$n" submodule add -q "$r/$3.git" "$3"; git -C "$r/seed-$n" commit -qm "add $3"
  fi
  git clone -q --bare "$r/seed-$n" "$r/$n.git"
}
addsub() { # addsub <project> <remote> <path> — add, init, commit (.jst/ stays untracked)
  gsub -C "$1" submodule add -q -b development "$2" "$3"
  gsub -C "$1" submodule update -q --init --recursive
  git -C "$1" commit -qm "add $3"
}
wtsub() { git -C "$1" worktree add -q "$2" -b "$3"; gsub -C "$2" submodule update -q --init --recursive; }

R="$LAB/remotes"; mkdir -p "$R"
mkremote "$R" lib; mkremote "$R" app lib; mkremote "$R" vendored

if runs; then   # sections 1 to 3's checks: no sweep's fixture (not with --sweep)
# --- 1. jst_root ----------------------------------------------------------------
echo "jst_root — the project root from every place a skill can run"

root_sh() { ( cd "$1" && bash -c ". '$HELPER'; jst_root" 2>/dev/null ) || true; }
root_ps() { ( cd "$1" && pwsh -NoProfile -Command ". '$PSHELPER'; Get-JstRoot" 2>/dev/null ) || true; }
expect_root() { # expect_root <label> <run-in> <want>
  is "$1" "$(root_sh "$2")" "$3"
  [ -n "$PORTS" ] && is "$1 (win)" "$(root_ps "$2")" "$3"
}

mkproj "$LAB/single"
expect_root "single repo"                      "$LAB/single"     "$LAB/single"
expect_root "single repo, subfolder"           "$LAB/single/src" "$LAB/single"

mkproj "$LAB/c"; addsub "$LAB/c" "$R/app.git" app
expect_root "parent"                           "$LAB/c"          "$LAB/c"
expect_root "member"                           "$LAB/c/app"      "$LAB/c"
expect_root "nested submodule"                 "$LAB/c/app/lib"  "$LAB/c"
mkdir "$LAB/c/app/.jst"
expect_root "member with a .jst/ of its own"   "$LAB/c/app"      "$LAB/c"
rmdir "$LAB/c/app/.jst"

wtsub "$LAB/c" "$LAB/d" feature/XX-1-a   # .jst/ is untracked, so the worktree is born without it
expect_root "worktree member, no .jst/ yet"    "$LAB/d/app"      "$LAB/d"
mkdir "$LAB/d/.jst"
expect_root "worktree"                         "$LAB/d"          "$LAB/d"
expect_root "worktree member"                  "$LAB/d/app"      "$LAB/d"
expect_root "worktree nested submodule"        "$LAB/d/app/lib"  "$LAB/d"

mkrepo "$LAB/outer"; mkremote "$R" proj; addsub "$LAB/outer" "$R/proj.git" proj; mkdir "$LAB/outer/proj/.jst"
expect_root "project vendored into a repo without .jst/" "$LAB/outer/proj" "$LAB/outer/proj"

mkdir -p "$LAB/norepo"
expect_root "outside any git repository"       "$LAB/norepo"     ""

# --- 2. single-repo regression ----------------------------------------------------
echo "statuscheck — single-repo tables match the base, plus repo_strategy if it predates it"

if [ -z "$BASE" ]; then
  BASE=$(git merge-base HEAD origin/development 2>/dev/null || git merge-base HEAD development 2>/dev/null || true)
fi
if [ -z "$BASE" ] || ! git cat-file -e "$BASE^{commit}" 2>/dev/null; then
  no "no base commit to compare against (pass --base <ref>)"
else
  echo "  (comparing against $(git rev-parse --short "$BASE"))"
  mkdir -p "$LAB/old"
  git archive "$BASE" "$SCRIPTS" | tar -x -C "$LAB/old"
  # JST-331 replaced statuscheck's gh login with the per-request gh.sh, which
  # rewords gh_auth (and its remedy) and the two rows skipped behind it. Against
  # a base that still logs in, those differ by design; drop them from both sides.
  if grep -q 'gh auth login --with-token' "$LAB/old/$SCRIPTS/posix/statuscheck.sh"; then
    gh_filt() { grep -vE '^\| (gh_auth|gh_repo_access|current_pr) \||^- `gh_auth`:'; }
  else
    gh_filt() { cat; }
  fi
  # JSW-37 added the credentials row. The fixtures hold no credential at all, so
  # against a base without it the row FAILs, and gh_auth and jira_auth say "fix
  # the credentials row first" — by design; drop those from both sides. (The
  # behaviour with credentials is check-credentials.sh's.)
  if ! grep -q 'row credentials' "$LAB/old/$SCRIPTS/posix/statuscheck.sh"; then
    cred_filt() { grep -vE '^\| (credentials|gh_auth) \||^- `(credentials|gh_auth|jira_auth)`:'; }
  else
    cred_filt() { cat; }
  fi

  # Each run gets a freshly built fixture at the same path: statuscheck
  # provisions .jst/ in a worktree, so a second run would start from another state.
  f_main()   { mkproj "$1"; }
  f_wt()     { mkproj "$1.main"; git -C "$1.main" worktree add -q "$1" -b feature/XX-2-a; }
  f_vmain()  { mkproj "$1"; addsub "$1" "$R/vendored.git" vendor/lib; }
  f_vwt()    { f_vmain "$1.main"; wtsub "$1.main" "$1" feature/XX-3-a; }

  run_sc() { # run_sc <scripts-root> <port> <dir> <out-prefix> — stdout, stderr and exit code, apart
    # A skill's step 1: ensure_local_env first (it provisions a fresh worktree's
    # .jst/ — without it, statuscheck stops at its jst_dir gate and nothing
    # past the first row gets compared), then statuscheck.
    if [ "$2" = sh ]; then
      ( cd "$3" && bash "$1/$SCRIPTS/posix/ensure_local_env.sh" \
          && GITHUB_PAT_TOKEN= bash "$1/$SCRIPTS/posix/statuscheck.sh" --role executor ) >"$4.out" 2>"$4.err"
    else
      ( cd "$3" && pwsh -NoProfile -File "$1/$SCRIPTS/win/ensure_local_env.ps1" \
          && GITHUB_PAT_TOKEN= TEMP=/tmp STATUSCHECK_FORCE_OS=windows \
          pwsh -NoProfile -File "$1/$SCRIPTS/win/statuscheck.ps1" --role executor ) >"$4.out" 2>"$4.err"
    fi
    echo "exit=$?" >>"$4.out"
  }
  # The table and the exit code are the contract the skills read, so they must
  # be identical. stderr is compared for bash only: under pwsh on Linux,
  # statuscheck.ps1 can't launch "$PSHOME\pwsh.exe" for its ensure_local_env
  # child, and that error quotes the script's path and line number — which
  # moves with any edit above it. (AGENTS.md: Linux-under-pwsh noise.)
  same() { # same <label> <fixture-fn> <port>
    local d="$LAB/rx" i
    for i in old new; do
      rm -rf "$d" "$d.main"; "$2" "$d"
      if [ "$i" = old ]; then run_sc "$LAB/old" "$3" "$d" "$LAB/sc.old"
      else                    run_sc "$ROOT"    "$3" "$d" "$LAB/sc.new"; fi
    done
    # Allowed: the new table is the old one, plus exactly one repo_strategy row
    # when the base predates it (JST-322) — once the base has the row, nothing.
    local stack_none='^\| (stack_doc \| INFO \| no \.jst/STACK\.md|stack \| INFO \| no \./stack) '
    # JSW-86: the story machine's requirement rows, git_version and jq, each exactly once (added when the base predates them).
    local machine_rows='^\| (git_version|jq) \| '
    # JSW-89: the CI gate's two rows, ci_required and ci_required_features, each exactly once (INFO: none declared here).
    local ci_rows='^\| (ci_required|ci_required_features) \| INFO \| none: '
    # JSW-90: story QA's settings row, story_qa, exactly once (INFO: every default here).
    local qa_row='^\| story_qa \| INFO \| JST_QA=reported \(default\) '
    # JSW-91: the user's commands' ask rule row, user_ask, exactly once (WARN: these fixtures write no Claude settings).
    local ask_row='^\| user_ask \| WARN \| no Bash'
    grep -v '^| repo_strategy | INFO | single' "$LAB/sc.new.out" | grep -Ev "$stack_none" | grep -Ev "$machine_rows" | grep -Ev "$ci_rows" | grep -Ev "$qa_row" | grep -Ev "$ask_row" | gh_filt | cred_filt > "$LAB/sc.new.base"
    grep -v '^| repo_strategy | INFO | single' "$LAB/sc.old.out" | grep -Ev "$stack_none" | grep -Ev "$machine_rows" | grep -Ev "$ci_rows" | grep -Ev "$qa_row" | grep -Ev "$ask_row" | gh_filt | cred_filt > "$LAB/sc.old.base"
    added=$(( $(grep -c '^| repo_strategy | INFO | single' "$LAB/sc.new.out") - $(grep -c '^| repo_strategy | INFO | single' "$LAB/sc.old.out") ))
    if [ "$(grep -c '^| repo_strategy | INFO | single' "$LAB/sc.new.out")" = 1 ] && [ "$added" -ge 0 ] \
       && [ "$(grep -cE "$stack_none" "$LAB/sc.new.out")" = 2 ] \
       && [ "$(grep -cE "$machine_rows" "$LAB/sc.new.out")" = 2 ] \
       && [ "$(grep -cE "$ci_rows" "$LAB/sc.new.out")" = 2 ] \
       && [ "$(grep -cE "$qa_row" "$LAB/sc.new.out")" = 1 ] \
       && [ "$(grep -cE "$ask_row" "$LAB/sc.new.out")" = 1 ] \
       && cmp -s "$LAB/sc.old.base" "$LAB/sc.new.base" \
       && { [ "$3" = ps ] || cmp -s "$LAB/sc.old.err" "$LAB/sc.new.err"; }; then ok "$1 — $(grep '^| repo_strategy' "$LAB/sc.new.out" | cut -d'|' -f4 | sed 's/^ //; s/ $//')"
    else no "$1 (repo_strategy rows added: $added)"; diff "$LAB/sc.old.out" "$LAB/sc.new.out" | sed 's/^/        /'
         [ "$3" = ps ] || diff "$LAB/sc.old.err" "$LAB/sc.new.err" | sed 's/^/        /'; fi
  }
  for port in sh ${PORTS:+ps}; do
    sfx=""; [ "$port" = ps ] && sfx=" (win)"
    same "plain repo, main checkout$sfx"                f_main  "$port"
    same "plain repo, linked worktree$sfx"              f_wt    "$port"
    same "vendored submodule, main checkout$sfx"        f_vmain "$port"
    same "vendored submodule, linked worktree$sfx"      f_vwt   "$port"
  done
fi
fi   # sections 1 and 2

# --- 3. repos.sh and the rows built from it ---------------------------------------
REPOS_SH="$ROOT/$SCRIPTS/posix/repos.sh"
REPOS_PS="$ROOT/$SCRIPTS/win/repos.ps1"
# norm: the lab path → <LAB>, so the golden output is stable.
norm() { sed "s#$LAB#<LAB>#g"; }
repos_sh() { ( cd "$1" && bash "$REPOS_SH" "$2" 2>&1; echo "exit=$?" ) | norm; }
repos_ps() { ( cd "$1" && pwsh -NoProfile -File "$REPOS_PS" "$2" 2>&1; echo "exit=$?" ) | norm; }
golden() { # golden <label> <dir> <verb> <expected, \t for tabs>
  local want; want=$(printf '%b' "$4")
  is "$1" "$(repos_sh "$2" "$3")" "$want"
  [ -n "$PORTS" ] && is "$1 (win)" "$(repos_ps "$2" "$3")" "$want"
}
setmembers() { # setmembers <project> <value> — rewrite JST_MEMBERS in the team env file
  sed -i '/^JST_MEMBERS/d' "$1/.jst/jira-sdlc-tools.env"
  [ -n "$2" ] && printf 'JST_MEMBERS = %s\n' "$2" >> "$1/.jst/jira-sdlc-tools.env"
  return 0
}
# The whole credential group (JSW-37: a partial set is refused), dummy values.
FAKE_JIRA='JIRA_ASSIGNER_EMAIL=a@example.invalid\nJIRA_ASSIGNER_TOKEN=fake\nJIRA_EXECUTOR_EMAIL=e@example.invalid\nJIRA_EXECUTOR_TOKEN=fake\nJIRA_REVIEWER_EMAIL=r@example.invalid\nJIRA_REVIEWER_TOKEN=fake\n'

if runs; then   # section 3's checks
echo "repos.sh — strategy and list, golden output"

# A parent with two members (app holds a nested submodule), one vendored
# submodule left pinned, and GitHub-shaped origins. .jst/ is committed, so the
# root reads clean.
mkremote "$R" server
M="$LAB/m"
mkproj "$M"; git -C "$M" remote add origin git@github.com:acme/parent.git
addsub "$M" "$R/app.git" app; addsub "$M" "$R/server.git" server; addsub "$M" "$R/vendored.git" vendor/lib
git -C "$M" config -f .gitmodules submodule.server.url ../server.git   # relative, resolved against origin
git -C "$M/app" remote set-url origin git@github.com:acme/app.git
git -C "$M/server" remote set-url origin https://github.com/acme/server.git
setmembers "$M" "app server"
git -C "$M" add .gitmodules .jst/.gitignore .jst/jira-sdlc-tools.env; git -C "$M" commit -qm "members"

H='repo\trole\tinitialized\tslug\tbase\tbranch\tdirty\tahead'
golden "single: no members, submodules pinned" "$LAB/outer" strategy \
  'strategy=single\nroot=<LAB>/outer\nmembers=\npinned=proj\nexit=0'
golden "single: one row" "$LAB/single" list \
  "$H\n.\troot\tyes\t-\tdevelopment\tdevelopment\tyes\t-\nexit=0"
golden "submodules: members and pinned" "$M" strategy \
  'strategy=submodules\nroot=<LAB>/m\nmembers=app server\npinned=vendor/lib\nexit=0'
golden "submodules: root then members" "$M" list \
  "$H\n.\troot\tyes\tacme/parent\tdevelopment\tdevelopment\tno\t-\napp\tmember\tyes\tacme/app\tdevelopment\tdevelopment\tno\t0\nserver\tmember\tyes\tacme/server\tdevelopment\tdevelopment\tno\t0\nexit=0"
golden "from inside a member: the same set" "$M/app" strategy \
  'strategy=submodules\nroot=<LAB>/m\nmembers=app server\npinned=vendor/lib\nexit=0'

wtsub "$M" "$LAB/mw" feature/XX-9-a
golden "worktree: members detached" "$LAB/mw" list \
  "$H\n.\troot\tyes\tacme/parent\tdevelopment\tfeature/XX-9-a\tno\t-\napp\tmember\tyes\t-\tdevelopment\t(detached)\tno\t-\nserver\tmember\tyes\t-\tdevelopment\t(detached)\tno\t-\nexit=0"

gsub -C "$M" submodule deinit -q -f server
golden "uninitialized member: slug from .gitmodules, relative URL resolved" "$M" list \
  "$H\n.\troot\tyes\tacme/parent\tdevelopment\tdevelopment\tno\t-\napp\tmember\tyes\tacme/app\tdevelopment\tdevelopment\tno\t0\nserver\tmember\tno\tacme/server\tdevelopment\t-\t-\t-\nexit=0"
gsub -C "$M" submodule update -q --init server
git -C "$M/server" switch -q development   # re-init leaves it detached at the gitlink
git -C "$M/server" remote set-url origin https://github.com/acme/server.git

setmembers "$M" "app nope"
golden "invalid: not a submodule" "$M" strategy \
  "strategy=submodules\nroot=<LAB>/m\nmembers=\npinned=\nerror=JST_MEMBERS lists 'nope', which isn't a top-level submodule in .gitmodules\nexit=2"
setmembers "$M" "app/lib"
golden "invalid: a nested submodule" "$M" list \
  "error=JST_MEMBERS lists 'app/lib', which isn't a top-level submodule in .gitmodules\nexit=2"
setmembers "$M" "app app"
golden "invalid: listed twice" "$M" list "error=JST_MEMBERS lists 'app' twice\nexit=2"
setmembers "$LAB/single" "app"
golden "invalid: no .gitmodules" "$LAB/single" strategy \
  "strategy=submodules\nroot=<LAB>/single\nmembers=\npinned=\nerror=JST_MEMBERS is set, but the project has no .gitmodules — list the submodule paths that take part in issues, or leave it empty for a single-repo project\nexit=2"
setmembers "$LAB/single" ""
golden "usage: no verb" "$M" "" "repos: a verb is required — one of: strategy, list, prs, gate, conflicts, resolutions, since, land, provision, sync, push, open-prs, remove-check, plan, cut, next, story, advance, lease, record, refresh, dismiss, fixes, release-hold, merge, relink\nexit=2"
golden "usage: outside a repo" "$LAB/norepo" strategy "repos: not inside a git repository\nexit=2"
setmembers "$M" "app server"

echo "statuscheck — repo_strategy and member_repo rows (fake gh)"

# A fake gh that answers only what statuscheck asks, so the rows' OK / 404 /
# missing-base paths run without a network. GH_CONFIG_DIR points at the lab
# too, so even a real gh reached by mistake can't touch your login.
mkdir -p "$LAB/bin" "$LAB/ghcfg"
cat > "$LAB/bin/gh" <<'GH'
#!/usr/bin/env bash
[ "${GH_TOKEN:-}" = fake-token ] || { echo "fake gh: GH_TOKEN is not the project's PAT" >&2; exit 1; }
case "$1 $2" in
  "auth "*)      echo "fake gh: statuscheck must not log gh in or out: $*" >&2; exit 1 ;;
  "pr list")     case " $* " in *" --json number,state,baseRefName,url "*) ;; *) echo "fake gh: bad --json: $*" >&2; exit 1 ;; esac
                 echo "[]"; exit 0 ;;
  "api user")    echo fake; exit 0 ;;
esac
[ "$1" = api ] || { echo "fake gh: unexpected: $*" >&2; exit 1; }
shift; [ "$1" = --paginate ] && shift
case "$1" in
  repos/acme/parent|repos/acme/app|repos/acme/server|repos/acme/nobase) echo '{}' ;;
  repos/acme/app/branches)    printf 'development\nmain\n' ;;
  repos/acme/server/branches) printf 'development\n' ;;
  repos/acme/nobase/branches) printf 'main\n' ;;
  *) echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;;
esac
GH
chmod +x "$LAB/bin/gh"
sed -i 's/^GITHUB_PAT_TOKEN=.*/GITHUB_PAT_TOKEN=fake-token/' "$M/.jst/jira-sdlc-tools.local.env"
printf '%b' "$FAKE_JIRA" >> "$M/.jst/jira-sdlc-tools.local.env"

sc_rows() { # sc_rows <dir> <port> — the repo rows of statuscheck's table
  if [ "$2" = sh ]; then
    ( cd "$1" && PATH="$LAB/bin:$PATH" GH_CONFIG_DIR="$LAB/ghcfg" bash "$ROOT/$SCRIPTS/posix/statuscheck.sh" --role executor 2>/dev/null )
  else
    ( cd "$1" && PATH="$LAB/bin:$PATH" GH_CONFIG_DIR="$LAB/ghcfg" TEMP=/tmp STATUSCHECK_FORCE_OS=windows \
        pwsh -NoProfile -File "$ROOT/$SCRIPTS/win/statuscheck.ps1" --role executor 2>/dev/null )
  fi | grep -E '^\| (gh_auth|repo_strategy|member_repo)' | norm
}
rows() { # rows <label> <expected rows, \n-separated>
  local want port sfx; want=$(printf '%b' "$2")
  for port in sh ${PORTS:+ps}; do
    sfx=""; [ "$port" = ps ] && sfx=" (win)"
    is "$1$sfx" "$(sc_rows "$M" "$port")" "$want"
  done
}
GHA="| gh_auth | OK | GITHUB_PAT_TOKEN authenticates as fake (GET /user, per request — gh's own login is never read or changed) |"
RSOK='| repo_strategy | OK | submodules — members: app server · pinned: vendor/lib |'
APPOK='| member_repo[app] | OK | acme/app · base development · on development |'
rows "every member usable (server has no main: WARN)" \
  "$GHA\n$RSOK\n$APPOK\n| member_repo[server] | WARN | acme/server · base development · on development — no 'main' branch there, so a hotfix can't touch this member |"
if [ -n "$PORTS" ]; then   # the whole table, not just these rows: no filtering needed with the fake gh
  full() { ( cd "$M" && PATH="$LAB/bin:$PATH" GH_CONFIG_DIR="$LAB/ghcfg" TEMP=/tmp STATUSCHECK_FORCE_OS=windows "$@" --role executor 2>/dev/null; echo "exit=$?" ); }
  full bash "$ROOT/$SCRIPTS/posix/statuscheck.sh" > "$LAB/t.sh"
  full pwsh -NoProfile -File "$ROOT/$SCRIPTS/win/statuscheck.ps1" > "$LAB/t.ps"
  if cmp -s "$LAB/t.sh" "$LAB/t.ps"; then ok "the whole table is identical in both ports"
  else no "the whole table differs between ports"; diff "$LAB/t.sh" "$LAB/t.ps" | norm | sed 's/^/        /'; fi
fi
git -C "$M/server" remote set-url origin git@github.com:acme/hidden.git
rows "the PAT can't see a member (404)" \
  "$GHA\n$RSOK\n$APPOK\n| member_repo[server] | FAIL | the PAT authenticates but 404s on acme/hidden — the fine-grained token's 'only selected repositories' list probably doesn't include this member |"
git -C "$M/server" remote set-url origin git@github.com:acme/nobase.git
rows "a member's base isn't on GitHub" \
  "$GHA\n$RSOK\n$APPOK\n| member_repo[server] | FAIL | base branch 'development' isn't on acme/nobase — issue branches are cut from it and PRs target it |"
git -C "$M/server" remote set-url origin /not/github
rows "a member whose origin isn't GitHub" \
  "$GHA\n$RSOK\n$APPOK\n| member_repo[server] | WARN | origin is not a github.com remote — can't probe it with gh, and 'gh pr create' won't work against it |"
git -C "$M" config -f .gitmodules submodule.server.branch .
rows "a member with 'branch = .'" \
  "$GHA\n$RSOK\n$APPOK\n| member_repo[server] | FAIL | .gitmodules sets 'branch = .' for server — a member's base has to be a real branch name |"
git -C "$M" config -f .gitmodules submodule.server.branch development
gsub -C "$M" submodule deinit -q -f server
rows "a member not checked out" "$GHA\n$RSOK\n$APPOK\n| member_repo[server] | FAIL | not checked out |"
setmembers "$M" "app nope"
rows "invalid JST_MEMBERS" "$GHA\n| repo_strategy | FAIL | JST_MEMBERS lists 'nope', which isn't a top-level submodule in .gitmodules |"
fi   # section 3's checks

# --- 4. prs and gate (and land's refusals) ---------------------------------------------
echo "repos.sh — prs, gate and land's refusals (fake gh, real git)"

# Members with GitHub-shaped origins that really fetch from local bare repos:
# url.*.insteadOf in a lab-only global config. The fake gh reads its answers
# from $FGH: prs/<owner_repo>@<branch> holds `gh pr list`'s rows.
export GIT_CONFIG_GLOBAL="$LAB/gitconfig"
LR="$LAB/lr"; mkdir -p "$LR"
git config --global protocol.file.allow always
git config --global user.email t@t; git config --global user.name t
for n in parent app server solo; do
  git config --global "url.$LR/$n.git.insteadOf" "git@github.com:acme/$n.git"
done
for n in app server; do mkremote "$LR" "$n"; done
mkrepo "$LR/seed-parent"; git clone -q --bare "$LR/seed-parent" "$LR/parent.git"
mkrepo "$LR/seed-solo";   git clone -q --bare "$LR/seed-solo"   "$LR/solo.git"

L="$LAB/L"
git clone -q git@github.com:acme/parent.git "$L"
mkdir -p "$L/.jst"
printf 'PROJECT-KEY=XX\nDEFAULT_BASE_BRANCH=development\nPRODUCTION_BRANCH=main\nJST_MEMBERS = app server\n' > "$L/.jst/jira-sdlc-tools.env"
printf 'jira-sdlc-tools.local.env\n' > "$L/.jst/.gitignore"
printf 'JIRA_ACCOUNT_URL=example.atlassian.net\nGITHUB_PAT_TOKEN=fake-token\n%b' "$FAKE_JIRA" > "$L/.jst/jira-sdlc-tools.local.env"
git -C "$L" submodule add -q -b development git@github.com:acme/app.git app
git -C "$L" submodule add -q -b development git@github.com:acme/server.git server
git -C "$L" add .jst/.gitignore .jst/jira-sdlc-tools.env; git -C "$L" commit -qm "members"; git -C "$L" push -q origin development

B=feature/XX-5-land
git -C "$L" branch "$B"; git -C "$L" push -q origin "$B"
git -C "$L/app" switch -qc "$B"; echo change > "$L/app/f.txt"; git -C "$L/app" add f.txt; git -C "$L/app" commit -qm "XX-5 change"; git -C "$L/app" push -q origin "$B"
FEATURE=$(git -C "$L/app" rev-parse HEAD)
W="$LAB/W"; git -C "$L" worktree add -q "$W" "$B"
( cd "$W" && bash "$ROOT/$SCRIPTS/posix/ensure_local_env.sh" >/dev/null )   # a skill's step 1: the worktree's credentials
git -C "$W" submodule update -q --init
git -C "$W/app" fetch -q origin; git -C "$W/app" switch -q "$B"

FGH="$LAB/fgh"; mkdir -p "$FGH/prs" "$FGH/merge" "$FGH/branches" "$FGH/ahead" "$LAB/bin4" "$LAB/ghcfg"
export FGH
cat > "$LAB/bin4/gh" <<'GH'
#!/usr/bin/env bash
[ "${GH_TOKEN:-}" = fake-token ] || { echo "fake gh: GH_TOKEN is not the project's PAT" >&2; exit 1; }
D="$FGH"; key() { local b="${2//\//%}"; printf '%s@%s' "${1//\//_}" "$b"; }
dec() { printf '%s' "$1" | sed 's#%2F#/#g'; }
opt() { local want="$1"; shift; while [ $# -gt 0 ]; do [ "$1" = "$want" ] && { printf '%s' "$2"; return; }; shift; done; }
case "$1 $2" in
  "pr list")
    case "$(opt --json "$@")" in   # an unquoted a,b,c that reached gh split apart (win) lands here
      headRefOid|number,state,baseRefName,url) ;; *) echo "fake gh: bad --json: $*" >&2; exit 1 ;; esac
    k=$(key "$(opt -R "$@")" "$(opt --head "$@")"); echo "pr list $k" >> "$D/calls"
    if [ "$(opt --json "$@")" = headRefOid ]; then cat "$D/heads/$k" 2>/dev/null; exit 0; fi
    [ -f "$D/prs/$k.error" ] && { cat "$D/prs/$k.error" >&2; exit 1; }
    [ -f "$D/prs/$k.emptyonce" ] && { rm "$D/prs/$k.emptyonce"; exit 0; }
    [ -f "$D/prs/$k" ] && cat "$D/prs/$k"; exit 0 ;;
  "pr view")
    s=$(opt -R "$@")
    if [ "$(opt --json "$@")" = body ]; then cat "$D/body/${s//\//_}#$3" 2>/dev/null; exit 0; fi
    cat "$D/merge/${s//\//_}#$3"; exit 0 ;;
  "pr edit")
    s=$(opt -R "$@"); cp "$(opt --body-file "$@")" "$D/body/${s//\//_}#$3"
    echo "$s#$3" >> "$D/edited"; exit 0 ;;
  "pr create")
    s=$(opt -R "$@"); h=$(opt --head "$@"); b=$(opt --base "$@")
    cp "$(opt --body-file "$@")" "$D/created.body"
    printf '%s %s %s %s\n' "$s" "$b" "$h" "$(opt --title "$@")" >> "$D/created"
    n=99; [ -f "$D/next" ] && n=$(cat "$D/next")
    mkdir -p "$D/body"; cp "$(opt --body-file "$@")" "$D/body/${s//\//_}#$n"
    u="https://github.com/$s/pull/$n"
    printf '%s\tOPEN\t%s\t%s\n' "$n" "$b" "$u" >> "$D/prs/$(key "$s" "$h")"
    echo "$u"; exit 0 ;;
esac
if [ "$1" = api ]; then
  p=$2; s=$(printf '%s' "$p" | cut -d/ -f2,3)
  case "$p" in
    repos/*/branches/*)
      [ -f "$D/branches/$(key "$s" "$(dec "$(printf '%s' "$p" | cut -d/ -f5-)")")" ] && { echo '{}'; exit 0; }
      echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;;
    repos/*/compare/*)
      spec=${p#*/compare/}; f="$D/ahead/$(key "$s" "$(dec "${spec#*...}")")"
      if [ -f "$f" ]; then cat "$f"; else echo 0; fi; exit 0 ;;
  esac
fi
echo "fake gh: unexpected: $*" >&2; exit 1
GH
chmod +x "$LAB/bin4/gh"
K() { printf '%s@%s' "acme_$1" "${2//\//%}"; }            # K <repo> <branch> — a fake-gh data key ('/' → '%')
setpr() { printf '%b\n' "$3" > "$FGH/prs/$(K "$1" "$2")"; } # setpr <repo> <branch> <rows, \t \n escapes>
clearfgh() { rm -f "$FGH"/prs/* "$FGH"/branches/* "$FGH"/ahead/* "$FGH"/merge/* "$FGH/calls"; }

withtok() { # withtok <dir> — the fake PAT gh.sh needs, in the dir's project root,
  # kept out of git status through info/exclude so no verb sees a dirty tree
  local r f; r=$(cd "$1" && bash -c ". '$HELPER'; jst_root") || return 0
  f="$r/.jst/jira-sdlc-tools.local.env"
  grep -q '^GITHUB_PAT_TOKEN=fake-token' "$f" 2>/dev/null && return 0
  mkdir -p "$r/.jst"; printf 'GITHUB_PAT_TOKEN=fake-token\n%b' "$FAKE_JIRA" >> "$f"
  printf '/.jst/jira-sdlc-tools.local.env\n' >> "$(git -C "$r" rev-parse --path-format=absolute --git-path info/exclude)"
}
rp() { # rp <port> <dir> <args…> — run repos with the fake gh; stdout, then exit=<rc>
  local port="$1" dir="$2"; shift 2
  withtok "$dir"
  if [ "$port" = sh ]; then ( cd "$dir" && PATH="${RP_PRE:-}$LAB/bin4:$PATH" GH_CONFIG_DIR="$LAB/ghcfg" bash "$REPOS_SH" "$@" 2>/dev/null; echo "exit=$?" )
  else ( cd "$dir" && PATH="${RP_PRE:-}$LAB/bin4:$PATH" GH_CONFIG_DIR="$LAB/ghcfg" pwsh -NoProfile -File "$REPOS_PS" "$@" 2>/dev/null; echo "exit=$?" ); fi | norm
}
both4() { # both4 <label> <dir> <expected> <args…> — the same expected output from both ports

  local label="$1" dir="$2" want port; want=$(printf '%b' "$3"); shift 3
  for port in sh ${PORTS:+ps}; do
    is "$label$([ "$port" = ps ] && echo ' (win)')" "$(rp "$port" "$dir" "$@")" "$want"
  done
}
rpc() { # rpc <dir> <args…> — repos.sh (posix) with the fake gh, stderr kept: what contract_run compares
  local dir="$1"; shift; withtok "$dir"
  ( cd "$dir" && PATH="${RP_PRE:-}$LAB/bin4:$PATH" GH_CONFIG_DIR="$LAB/ghcfg" bash "$REPOS_SH" "$@" )
}
cr() { [ -z "$VSWEEP" ] && [ "${port:-sh}" = sh ] && contract_run "$@"; return 0; }   # in a ports loop: the posix port's run only; not with --sweep
PH='repo\tslug\tpr\tstate\tbase\turl'
U='https://github.com/acme'

REAL_GIT=$(command -v git)
# A git whose calls fail as git does (128, a fatal line) (JSW-104): those matching FAIL_GIT (a glob over " <args> "), or
# the FAIL_GIT_NTH-th, counted in $FAIL_GIT_DIR/n (each call traced, $FAIL_GIT_DIR/failed written when one was failed).
mkdir -p "$LAB/failgit"
cat > "$LAB/failgit/git" <<GIT
#!/usr/bin/env bash
[ -n "\${FAIL_GIT:-}" ] && case " \$* " in \$FAIL_GIT) echo "fatal: injected" >&2; exit 128 ;; esac
if [ -n "\${FAIL_GIT_NTH:-}" ]; then
  n=\$(( \$(cat "\$FAIL_GIT_DIR/n" 2>/dev/null || echo 0) + 1 )); echo "\$n" > "\$FAIL_GIT_DIR/n"; echo "\$n \$*" >> "\$FAIL_GIT_DIR/trace"
  [ "\$n" = "\$FAIL_GIT_NTH" ] && { echo "\$n \$*" > "\$FAIL_GIT_DIR/failed"; echo "fatal: injected" >&2; exit 128; }
fi
exec "$REAL_GIT" "\$@"
GIT
chmod +x "$LAB/failgit/git"
failing() { local rc; export FAIL_GIT="$1"; shift; RP_PRE="$LAB/failgit:"; "$@"; rc=$?; RP_PRE=""; unset FAIL_GIT; return "$rc"; }   # failing <glob> <cmd…>
# vsweep <verb> <judge> <label> <dir> <off> <args…> — csweep's sweep for any verb that answers a verdict (JSW-105): the
# verb read plainly, then with each of its git calls failing in turn. A failure must show (the output changes), except
# for s_list's columns no verdict reads and <off> (a glob, `-` for none); and what it shows, <judge> <plain> <out> says
# is unknown (it prints what's wrong, nothing when it's right). A git call on the verdict's path added later without its
# exit checked fails it. The calls s_list makes, which the allowlist excuses, are also made by some verbs themselves
# (remove-check's status, unpushed_ok's branch): those get a targeted `failing` test each.
vsweep() { local verb="$1" judge="$2" label="$3" dir="$4" off="$5" d="$LAB/vsweep" n i plain out call v bad="" hit=0; shift 5
  sw_on "$verb" || return 0   # --sweep only: minutes (JSW-105); the verbs it names (JSW-108)
  rm -rf "$d"; mkdir -p "$d"; export FAIL_GIT_DIR="$d" FAIL_GIT_NTH=0; RP_PRE="$LAB/failgit:"
  rp "$port" "$dir" "$verb" "$@" >/dev/null; rm -f "$d/n"   # once to fetch, then counted
  plain=$(rp "$port" "$dir" "$verb" "$@")
  n=$(sw_count "$d/n") || bad="the healthy run counted no git call: its fixture broke before $verb ran, or the counter didn't record
"
  i=1
  while [ "$i" -le "$n" ]; do
    if shard_skip "$i"; then i=$((i + 1)); continue; fi
    rm -f "$d/n" "$d/failed"; FAIL_GIT_NTH=$i; out=$(rp "$port" "$dir" "$verb" "$@")
    if [ -f "$d/failed" ]; then
      hit=$((hit + 1)); call=$(cut -d' ' -f2- "$d/failed" | cut -c1-140)
      if [ "$out" = "$plain" ]; then
        case " $call " in
          *" config --get remote.origin.url "*|*" remote get-url origin "*|*" branch --show-current "*|*" status --porcelain"*|*" rev-list --count @{u}..HEAD "*) ;;
          # gh.sh's own root lookup for its credentials (_jst_config: $PWD when it fails, the same root here): no verdict
          " rev-parse --show-toplevel "|*" rev-parse --show-superproject-working-tree "*) ;;
          $off) ;;
          *) bad="$bad$call → unseen
" ;;
        esac
      else
        v=$("$judge" "$plain" "$out")
        [ -z "$v" ] || bad="$bad$call → $v
"
      fi
    fi
    i=$((i + 1))
  done
  RP_PRE=""; unset FAIL_GIT_NTH FAIL_GIT_DIR; sw_reached "$verb" "$label"
  is "sweep: $verb, $label$(shard_of "$n"): each of its $hit git calls failing in turn: seen, and never an answer but unknown$sfx" "$bad" ""; }
# shard_of <n> — the sweep line's shard, with SWEEP_SHARD: which share of the <n> calls this job failed
shard_of() { [ -z "${SWEEP_SHARD:-}" ] || printf ' (shard %s of %s calls)' "$SWEEP_SHARD" "$1"; }
# The judges: <plain> <out> → what's wrong with <out>, a failed read's answer, or nothing.
xit() { printf '%s\n' "$1" | sed -n 's/^exit=//p' | tail -1; }
j_since() {   # since: verdict=error, exit 4; never approved, full or resolution-review
  case "$(xit "$2")" in 4) ;; 0|1) echo "verdict=$(printf '%s\n' "$2" | sed -n 's/^verdict=//p') exit=$(xit "$2")"; return ;; *) return ;; esac
  [ "$(printf '%s\n' "$2" | sed -n 's/^verdict=//p')" = error ] || echo "verdict=$(printf '%s\n' "$2" | sed -n 's/^verdict=//p') exit=4"; }
j_rows() {   # j_rows <plain> <out> <result column> — a table's rows (keyed by their first two columns): exit 4 (a run that
  # fails as a whole, another exit than 0, 1 or 4, is seen too), every row it changes `error`, a row dropped only from a
  # repo that reads error
  case "$(xit "$2")" in 4) ;; 0|1) echo "exit=$(xit "$2"), the output changed: $(diff <(printf '%s\n' "$1") <(printf '%s\n' "$2") | grep '^>' | head -1)"; return ;; *) return ;; esac
  printf '%s\n' "$2" | awk -F'\t' -v col="$3" 'NR == FNR { if (NF >= col) p[$1 FS $2] = $col; next }
    NF >= col { seen[$1 FS $2] = 1; if ($col == "error") err[$1] = 1; else if (p[$1 FS $2] != $col) print $1 " " $2 " " $col }
    END { for (k in p) if (!(k in seen)) { split(k, f, FS); if (!(f[1] in err)) print f[1] " " f[2] " dropped" } }' <(printf '%s\n' "$1") - | paste -sd';' -; }
j_resolutions() {   # j_rows, or the run stopped as a whole (git's version unread: one root error row, exit 4)
  [ "$(printf '%s\n' "$2" | sed 1d)" = "$(printf '.\t-\terror\tgit version failed: fatal: injected\nexit=4')" ] && return
  j_rows "$1" "$2" 3; }
j_plan() {   # plan: exit 4 with a line it changed unknown (its second word), or a refusal that says it couldn't read. The
  # story's own line is derived over its features (a feature unknown: "m of n merged"), which exit 4 says not to trust.
  case "$(xit "$2")" in 4) ;; 0|1) echo "exit=$(xit "$2"): $(diff <(printf '%s\n' "$1") <(printf '%s\n' "$2") | grep '^>' | head -1)"; return ;; *) return ;; esac
  diff <(printf '%s\n' "$1") <(printf '%s\n' "$2") | sed -n 's/^> //p' | awk '/^error=/ || $2 == "unknown" { f = 1 } END { exit !f }' \
    || echo "exit=4, but no line says unknown"; }
j_cut() {   # cut, swept where it refuses: never cut= (it went on to cut), never exit 0
  case "$2" in *cut=*) echo "cut=$(printf '%s\n' "$2" | sed -n 's/^cut=//p') exit=$(xit "$2")"; return ;; esac
  [ "$(xit "$2")" != 0 ] || echo "exit=0: $(printf '%s\n' "$2" | head -1)"; }
j_gate() {   # gate: phase=stop with an unknown= line (or no answer at all: another exit than 0)
  [ "$(xit "$2")" = 0 ] || return 0
  case "$2" in phase=stop*unknown=*) ;; *) echo "phase=$(printf '%s\n' "$2" | sed -n 's/^phase=//p') $(printf '%s\n' "$2" | sed -n 2p | cut -c1-80)" ;; esac; }
j_remove() {   # remove-check: safe=no, exit 1, and every row it changes reads unknown (its result column, the second)
  case "$(xit "$2")" in 0) echo "safe=yes"; return ;; 1) ;; *) return ;; esac
  printf '%s\n' "$2" | awk -F'\t' 'NR == FNR { if (NF >= 3) p[$1] = $2 FS $3; next }
    NF >= 3 && (p[$1] != $2 FS $3) && $2 != "unknown" { print $1 " " $2 }' <(printf '%s\n' "$1") - | paste -sd';' -; }
if runs; then   # prs: no sweep's fixture
clearfgh; setpr app "$B" "11\tOPEN\tdevelopment\t$U/app/pull/11"
both4 "prs: a member's open PR, none elsewhere" "$W" \
  "$PH\n.\tacme/parent\t-\tnone\t-\t-\napp\tacme/app\t11\tOPEN\tdevelopment\t$U/app/pull/11\nserver\tacme/server\t-\tnone\t-\t-\nexit=0" prs
touch "$FGH/prs/$(K app "$B").emptyonce"
both4 "prs: an empty answer is asked again before it counts" "$W" \
  "$PH\n.\tacme/parent\t-\tnone\t-\t-\napp\tacme/app\t11\tOPEN\tdevelopment\t$U/app/pull/11\nserver\tacme/server\t-\tnone\t-\t-\nexit=0" prs
echo "gh: HTTP 502" > "$FGH/prs/$(K server "$B").error"
both4 "prs: a gh failure is unknown, not none (exit 4)" "$W" \
  "$PH\n.\tacme/parent\t-\tnone\t-\t-\napp\tacme/app\t11\tOPEN\tdevelopment\t$U/app/pull/11\nserver\tacme/server\t-\terror\t-\t-\nexit=4" prs
rm "$FGH/prs/$(K server "$B").error"
both4 "prs --state open drops the rest" "$W" \
  "$PH\n.\tacme/parent\t-\tnone\t-\t-\napp\tacme/app\t-\tnone\t-\t-\nserver\tacme/server\t-\tnone\t-\t-\nexit=0" prs --state open --branch feature/XX-6-other
fi

# gate — the phases, on fake data (git state doesn't matter here)
G() { printf 'phase=%s\nreason=%s\nroot=%s\nmembers=%s\n' "$1" "$2" "$3" "$4"; }
T() { printf '%b' "$PH"; for r in "$@"; do printf '\n%b' "$r"; done; printf '\nexit=0'; }
NP=".\tacme/parent\t-\tnone\t-\t-"; NA="app\tacme/app\t-\tnone\t-\t-"; NS="server\tacme/server\t-\tnone\t-\t-"
OA="app\tacme/app\t11\tOPEN\tdevelopment\t$U/app/pull/11"; MA="app\tacme/app\t11\tMERGED\tdevelopment\t$U/app/pull/11"
if runs gate; then   # the gate's phases on W: the gate sweeps' fixture
clearfgh
both4 "gate: none" "$W" "$(G none "no PR on $B in any repo" none none)\n$(T "$NP" "$NA" "$NS")" gate
cr repos-gate none rpc "$W" gate
setpr app "$B" "11\tOPEN\tdevelopment\t$U/app/pull/11"
both4 "gate: review (a member PR open)" "$W" "$(G review "member PRs open: app" none open)\n$(T "$NP" "$OA" "$NS")" gate
cr repos-gate review rpc "$W" gate
# With every member PR merged, the gate reads where the merge commits' pointers are (JSW-88): app#11 really merged.
MRG="$LAB/mrg"; git clone -q git@github.com:acme/app.git "$MRG"; git -C "$MRG" merge -q --no-ff "origin/$B" -m "Merge pull request #11"
git -C "$MRG" push -q origin development; MC11=$(git -C "$MRG" rev-parse HEAD); rm -rf "$MRG"
ptr_on() { # ptr_on <root branch> <sha> — the root's <branch> on origin records app at <sha> (a scratch clone)
  local d="$LAB/ptr"; rm -rf "$d"; git clone -q git@github.com:acme/parent.git "$d"; git -C "$d" checkout -q "$1"
  git -C "$d" update-index --cacheinfo "160000,$2,app"; git -C "$d" commit -qm "XX-5: land app"; git -C "$d" push -q origin "$1"; rm -rf "$d"; }
setpr app "$B" "11\tMERGED\tdevelopment\t$U/app/pull/11"; printf '%s\n' "$MC11" > "$FGH/merge/acme_app#11"
both4 "gate: land (every member PR merged, its pointer nowhere yet: the lander's)" "$W" \
  "$(G land "every member PR is merged (app); the workspace's pointers to land: repos.sh land XX-5" none merged)\n$(T "$NP" "$MA" "$NS")" gate
cr repos-gate land rpc "$W" gate
setpr parent "$B" "99\tOPEN\tdevelopment\t$U/parent/pull/99"
OP=".\tacme/parent\t99\tOPEN\tdevelopment\t$U/parent/pull/99"
both4 "gate: land, the root's PR open, the pointers not on its branch yet" "$W" \
  "$(G land "every member PR is merged (app); the workspace's pointers to land: repos.sh land XX-5" open merged)\n$(T "$OP" "$MA" "$NS")" gate
ptr_on "$B" "$MC11"
both4 "gate: review-landing (the lander put the pointers on the root PR's branch: merge it last)" "$W" \
  "$(G review-landing "every member PR is merged (app) and its pointer is on the root PR #99's branch — merge it last" open merged)\n$(T "$OP" "$MA" "$NS")" gate
cr repos-gate review-landing rpc "$W" gate
setpr parent "$B" "99\tMERGED\tdevelopment\t$U/parent/pull/99"; ptr_on development "$MC11"
both4 "gate: merged (the pointers on the base)" "$W" "$(G merged "every member PR is merged (app) and its pointer landed on development" merged merged)\n$(T ".\tacme/parent\t99\tMERGED\tdevelopment\t$U/parent/pull/99" "$MA" "$NS")" gate
cr repos-gate merged rpc "$W" gate
# JSW-105: the gate's own git reads on the landing path (gate_pointers, the landing PR's classify) failing in turn: a
# stop that says unknown=, never another phase. Each member's base read (.gitmodules) is on the path too, and swept with
# the rest (JSW-107: one that failed answered "its base is 'error'"): nothing is excused.
gsweeps() { local port sfx
  for port in sh ${PORTS:+ps}; do sfx=""; [ "$port" = ps ] && sfx=" (win)"; vsweep gate j_gate "$1" "$W" -; done; }
gsweeps "merged (the pointers on the base)"
setpr parent "$B" "99\tOPEN\tdevelopment\t$U/parent/pull/99"
gsweeps "review-landing, the pointers on the root PR's branch and on the base"
git --git-dir "$LR/parent.git" update-ref refs/heads/development "$(git --git-dir "$LR/parent.git" rev-parse development^)"
both4 "gate: review-landing again, the base without the pointer" "$W" \
  "$(G review-landing "every member PR is merged (app) and its pointer is on the root PR #99's branch — merge it last" open merged)\n$(T "$OP" "$MA" "$NS")" gate
gsweeps "review-landing (the pointers on the root PR's branch)"
git --git-dir "$LR/parent.git" update-ref "refs/heads/$B" "$(git --git-dir "$LR/parent.git" rev-parse "$B^")"
both4 "gate: land again, the root PR's branch without the pointer" "$W" \
  "$(G land "every member PR is merged (app); the workspace's pointers to land: repos.sh land XX-5" open merged)\n$(T "$OP" "$MA" "$NS")" gate
gsweeps "land (the root PR open, the pointers nowhere)"
setpr parent "$B" "99\tMERGED\tdevelopment\t$U/parent/pull/99"; ptr_on development "$MC11"
clearfgh; setpr app "$B" "11\tOPEN\tdevelopment\t$U/app/pull/11"; setpr parent "$B" "99\tOPEN\tdevelopment\t$U/parent/pull/99"
both4 "gate: review — the root's own PR open beside a member's merges last (item 168)" "$W" \
  "$(G review "member PRs open: app; the root PR #99 merges last, after the lander" open open)\n$(T "$OP" "$OA" "$NS")" gate
cr repos-gate review-root-open rpc "$W" gate
# JSW-107: the review phase with members, a member PR open beside the root's: its base judges the PR, the conflict check
# reads both repos, each git call failing in turn.
gsweeps "review (a member PR open beside the root's)"
fi   # the gate sweeps' fixture
if runs; then   # the rest of section 4: no sweep's fixture
clearfgh; setpr app "$B" "11\tCLOSED\tdevelopment\t$U/app/pull/11"
both4 "gate: stop — closed without merging" "$W" \
  "$(G stop "acme/app#11 was closed without merging — abandoned on purpose? Ask before reviewing or replacing it" none none)\n$(T "$NP" "app\tacme/app\t11\tCLOSED\tdevelopment\t$U/app/pull/11" "$NS")" gate
cr repos-gate stop rpc "$W" gate
setpr app "$B" "11\tOPEN\tmain\t$U/app/pull/11"
both4 "gate: stop — an open PR off its base" "$W" \
  "$(G stop "acme/app#11 targets 'main', but its base is 'development'" none none)\n$(T "$NP" "app\tacme/app\t11\tOPEN\tmain\t$U/app/pull/11" "$NS")" gate
setpr app "$B" "11\tOPEN\tdevelopment\t$U/app/pull/11\n12\tOPEN\tdevelopment\t$U/app/pull/12"
both4 "gate: stop — several open PRs in one repo" "$W" \
  "$(G stop "several OPEN PRs in app" none none)\n$(T "$NP" "$OA" "app\tacme/app\t12\tOPEN\tdevelopment\t$U/app/pull/12" "$NS")" gate
clearfgh; setpr app "$B" "11\tOPEN\tdevelopment\t$U/app/pull/11"; touch "$FGH/branches/$(K server "$B")"; echo 2 > "$FGH/ahead/$(K server "$B")"
both4 "gate: stop — pushed, no PR" "$W" \
  "$(G stop "server has commits on $B ahead of development, but no PR — pushed, no PR" none open)\n$(T "$NP" "$OA" "$NS")" gate
echo 0 > "$FGH/ahead/$(K server "$B")"
both4 "gate: an empty member branch doesn't take part" "$W" "$(G review "member PRs open: app" none open)\n$(T "$NP" "$OA" "$NS")" gate
clearfgh; echo "gh: HTTP 502" > "$FGH/prs/$(K app "$B").error"
both4 "gate: stop — PRs unknown" "$W" \
  "$(G stop "PRs unknown for: app — gh failed; unknown is not none" unknown unknown)\nunknown=prs\n$(T "$NP" "app\tacme/app\t-\terror\t-\t-" "$NS")" gate
cr repos-gate stop-unknown-prs rpc "$W" gate
# JSW-107: a member's base unreadable from .gitmodules (member_base's `error`: a read that failed, or `branch = .`) is
# no base to judge its PRs, or its commits ahead, against: a stop that says unknown=, never "its base is 'error'".
clearfgh; setpr app "$B" "11\tOPEN\tdevelopment\t$U/app/pull/11"
for port in sh ${PORTS:+ps}; do sfx=""; [ "$port" = ps ] && sfx=" (win)"
  is "gate: a member's base unreadable, its PR open: stop, unknown=prs, never its base 'error'$sfx" \
    "$(failing "* --get submodule.app.branch *" rp $port "$W" gate | sed -n 1,5p)" \
    "$(G stop "app: its base can't be read from .gitmodules, so its PRs and commits can't be judged against it — unknown is not none" none none)
unknown=prs"
  is "gate: a member's base unreadable, no PR of its own: stop, unknown=prs, never review$sfx" \
    "$(failing "* --get submodule.server.branch *" rp $port "$W" gate | sed -n 1,5p)" \
    "$(G stop "server: its base can't be read from .gitmodules, so its PRs and commits can't be judged against it — unknown is not none" none open)
unknown=prs"
done
# An ahead_by GitHub doesn't give as a number is no count: unknown, never "no commits ahead".
touch "$FGH/branches/$(K server "$B")"; echo null > "$FGH/ahead/$(K server "$B")"
both4 "gate: stop — no ahead count for a member's branch: unknown, never none" "$W" \
  "$(G stop "could not tell whether server takes part: GitHub gave no ahead_by count ('null') — unknown is not none" none open)\nunknown=prs\n$(T "$NP" "$OA" "$NS")" gate
clearfgh
# gate on a single repo: today's single-step phase check
SO="$LAB/solo"; git clone -q git@github.com:acme/solo.git "$SO"; mkdir -p "$SO/.jst"
printf 'DEFAULT_BASE_BRANCH=development\n' > "$SO/.jst/jira-sdlc-tools.env"
SB=feature/XX-7-solo; NSO=".\tacme/solo\t-\tnone\t-\t-"
git -C "$SO" push -q origin "HEAD:refs/heads/$SB"   # the gate's conflict check reads the branch off origin
clearfgh
both4 "single: gate none" "$SO" "$(G none "no PR on $SB in any repo" none n/a)\n$(T "$NSO")" gate --branch "$SB"
setpr solo "$SB" "5\tOPEN\tdevelopment\t$U/solo/pull/5"
both4 "single: gate review" "$SO" "$(G review "PR #5 open" open n/a)\n$(T ".\tacme/solo\t5\tOPEN\tdevelopment\t$U/solo/pull/5")" gate --branch "$SB"
both4 "single: gate stop when the PR is off --base" "$SO" \
  "$(G stop "acme/solo#5 targets 'development', but its base is 'main'" none n/a)\n$(T ".\tacme/solo\t5\tOPEN\tdevelopment\t$U/solo/pull/5")" gate --branch "$SB" --base main
setpr solo "$SB" "5\tMERGED\tdevelopment\t$U/solo/pull/5"
both4 "single: gate merged" "$SO" "$(G merged "PR #5 merged" merged n/a)\n$(T ".\tacme/solo\t5\tMERGED\tdevelopment\t$U/solo/pull/5")" gate --branch "$SB"
# land — the lander (JSW-88) is POSIX only, and a single repo has nothing to land; its scenarios are
# scripts/check-machine.sh's (stateful fakes of GitHub and Jira).
is "single: land has nothing to land" "$(rp sh "$SO" land XX-7 --role reviewer)" \
  "$(printf 'result=nothing\nkey=XX-7\nbranch=-\ncommit=-\nmembers=-\npr=-\nreason=a single repo: its PR'"'"'s merge is the landing\nexit=0')"
cr repos-land single rpc "$SO" land XX-7 --role reviewer
[ -n "${PORTS:-}" ] && is "land (win): POSIX only, refused" "$( (cd "$W" && pwsh -NoProfile -File "$REPOS_PS" land XX-5 --role reviewer 2>&1; echo "exit=$?") | tail -1)" "exit=2"
is "land: a key is required" "$( (cd "$W" && bash "$REPOS_SH" land --role reviewer 2>&1; echo "exit=$?") | paste -sd' ' -)" "repos: land needs an issue key (got '') exit=2"
is "land --check: a commit is required" "$( (cd "$W" && bash "$REPOS_SH" land --check 2>&1; echo "exit=$?") | paste -sd' ' -)" "repos: land --check needs --commit <sha>: the commit to check exit=2"
fi   # the rest of section 4
# --- 5. the executor's verbs: provision, sync, push, open-prs ----------------------
runs remove-check && echo "repos.sh — provision, sync, push, open-prs and remove-check (fake gh, real git)"

# These verbs change state, so every port gets a workspace of its own: a parent
# with members app and server, and bare remotes, under GitHub owner <ns>.
E=feature/XX-8-exec
mk5() { # mk5 <ns> [none] — build $LAB/<ns>/W, the issue worktree, with app on $E (none: no member on it yet)
  local ns="$1" r="$LAB/$1/remotes" n
  mkdir -p "$r"
  for n in parent app server; do git config --global "url.$r/$n.git.insteadOf" "git@github.com:$ns/$n.git"; done
  mkremote "$r" app; mkremote "$r" server
  mkrepo "$r/seed-parent"; git clone -q --bare "$r/seed-parent" "$r/parent.git"
  git clone -q "git@github.com:$ns/parent.git" "$LAB/$ns/main"
  mkdir -p "$LAB/$ns/main/.jst"
  printf 'DEFAULT_BASE_BRANCH=development\nJST_MEMBERS = app server\n' > "$LAB/$ns/main/.jst/jira-sdlc-tools.env"
  git -C "$LAB/$ns/main" submodule add -q -b development "git@github.com:$ns/app.git" app
  git -C "$LAB/$ns/main" submodule add -q -b development "git@github.com:$ns/server.git" server
  git -C "$LAB/$ns/main" add .jst; git -C "$LAB/$ns/main" commit -qm members; git -C "$LAB/$ns/main" push -q origin development
  git -C "$LAB/$ns/main" branch "$E"; git -C "$LAB/$ns/main" push -q -u origin "$E"
  if [ "${2:-}" != none ]; then
    git -C "$LAB/$ns/main/app" switch -qc "$E"; git -C "$LAB/$ns/main/app" push -q -u origin "$E"   # app takes part
  fi
  git -C "$LAB/$ns/main" worktree add -q "$LAB/$ns/W" "$E"
}
if runs; then   # provision, sync, push, open-prs: no sweep's fixture
for port in sh ${PORTS:+ps}; do
  ns="e-$port"; mk5 "$ns"; W5="$LAB/$ns/W"; sfx=""; [ "$port" = ps ] && sfx=" (win)"
  is "provision: app onto the branch, server pinned$sfx" "$(rp $port "$W5" provision)" "$(printf 'provisioned=app\npinned=server\nexit=0')"
  is "  …app is on $E$sfx" "$(git -C "$W5/app" branch --show-current)" "$E"
  is "  …its parentbranch is set inside the worktree's member$sfx" "$(git -C "$W5/app" config "branch.$E.parentbranch")" development
  is "  …the push-order guard is on$sfx" "$(git -C "$W5" config push.recurseSubmodules)" check
  is "provision again: the same, nothing changed$sfx" "$(rp $port "$W5" provision)" "$(printf 'provisioned=app\npinned=server\nexit=0')"
  is "provision --add a non-member$sfx" "$(rp $port "$W5" provision --add nope)" "$(printf 'error=--add nope: not a member (JST_MEMBERS lists the members)\nexit=1')"
  is "provision --add server: scope growth$sfx" "$(rp $port "$W5" provision --add server)" "$(printf 'provisioned=app server\npinned=\nexit=0')"
  is "  …server's branch is on its origin$sfx" "$(git -C "$W5/server" ls-remote --heads origin "$E" | wc -l | tr -d ' ')" 1
  is "sync: both current$sfx" "$(rp $port "$W5" sync)" "$(printf 'synced=app server\nexit=0')"
  cr repos-sync synced rpc "$W5" sync
  # A conflict: app's base and app's branch change the same line.
  echo base > "$LAB/$ns/seed-tmp"; git clone -q "git@github.com:$ns/app.git" "$LAB/$ns/c"
  echo "from base" > "$LAB/$ns/c/README.md"; git -C "$LAB/$ns/c" commit -qam base; git -C "$LAB/$ns/c" push -q origin development
  echo "from the branch" > "$W5/app/README.md"; git -C "$W5/app" commit -qam branch
  is "sync: a conflict stops the run and names it$sfx" "$(rp $port "$W5" sync)" "$(printf 'conflict=app\nfiles=README.md\nsynced=\nexit=1')"
  cr repos-sync conflict rpc "$W5" sync
  git -C "$W5/app" merge --abort
  git -C "$W5/app" reset -q --hard "origin/$E"   # back to the pushed branch
  echo work > "$W5/app/work.txt"; git -C "$W5/app" add work.txt; git -C "$W5/app" commit -qm "XX-8 work"
  is "push: the member with work, not the root$sfx" "$(rp $port "$W5" push)" "$(printf 'pushed=app\nexit=0')"
  is "  …it reached the member's origin$sfx" "$(git -C "$W5/app" rev-list --count "origin/$E..HEAD")" 0
  is "push again: nothing to push$sfx" "$(rp $port "$W5" push)" "$(printf 'pushed=\nexit=0')"
  cr repos-sync pushed-nothing rpc "$W5" push
  # open-prs: app has commits ahead of its base; server's branch is empty, so it gets no PR.
  clearfgh; rm -rf "$FGH/body" "$FGH/created" "$FGH/edited"; echo 7 > "$FGH/next"
  printf 'XX-8: the work.\n' > "$LAB/$ns/body.md"
  is "open-prs: one PR, for the member with commits$sfx" "$(rp $port "$W5" open-prs --title "XX-8: work" --body-file "$LAB/$ns/body.md")" \
    "$(printf 'repo\tslug\tpr\taction\turl\napp\t%s/app\t7\tcreated\thttps://github.com/%s/app/pull/7\nexit=0' "$ns" "$ns")"
  is "  …it went to the member's base$sfx" "$(cat "$FGH/created")" "$ns/app development $E XX-8: work"
  grep -q "^- $ns/app#7 — OPEN$" "$FGH/body/${ns}_app#7" && ok "  …its body carries the PR set$sfx" || no "  …PR-set section$sfx: $(cat "$FGH/body/${ns}_app#7")"
  is "open-prs again: it exists, nothing created$sfx" "$(rp $port "$W5" open-prs --title "XX-8: work" --body-file "$LAB/$ns/body.md")" \
    "$(printf 'repo\tslug\tpr\taction\turl\napp\t%s/app\t7\texists\thttps://github.com/%s/app/pull/7\nexit=0' "$ns" "$ns")"
  # Scope grew: server gets a commit, and its new PR joins the set in both bodies.
  echo more > "$W5/server/more.txt"; git -C "$W5/server" add more.txt; git -C "$W5/server" commit -qm "XX-8 more"; rp $port "$W5" push >/dev/null
  echo 8 > "$FGH/next"
  rp $port "$W5" open-prs --title "XX-8: work" --body-file "$LAB/$ns/body.md" >/dev/null
  grep -q "^- $ns/server#8 — OPEN$" "$FGH/body/${ns}_app#7" && ok "  …a new PR is added to the set in the older PR$sfx" || no "  …app body: $(cat "$FGH/body/${ns}_app#7")"
  is "  …and the section isn't duplicated$sfx" "$(grep -c '<!-- jst:pr-set -->' "$FGH/body/${ns}_app#7")" 1
done
# The assigner's case: no member has the branch yet, and --add names the in-scope ones.
for port in sh ${PORTS:+ps}; do
  ns="a-$port"; mk5 "$ns" none; WA="$LAB/$ns/W"; sfx=""; [ "$port" = ps ] && sfx=" (win)"
  is "provision --add with a non-member in the list stops first$sfx" "$(rp $port "$WA" provision --add "app,nope")" \
    "$(printf 'error=--add nope: not a member (JST_MEMBERS lists the members)\nexit=1')"
  is "  …and created nothing$sfx" "$(git ls-remote --heads "$LAB/$ns/remotes/app.git" "$E" | wc -l | tr -d ' ')" 0   # the remote itself: the member isn't checked out yet
  is "provision --add \"app server\": both branches cut and pushed$sfx" "$(rp $port "$WA" provision --add "app server")" \
    "$(printf 'provisioned=app server\npinned=\nexit=0')"
  is "  …both on their origins$sfx" "$(for m in app server; do git -C "$WA/$m" ls-remote --heads origin "$E"; done | wc -l | tr -d ' ')" 2
  is "  …the main checkout's members didn't move$sfx" "$(git -C "$LAB/$ns/main/app" branch --show-current)" development
  is "provision --add again: idempotent$sfx" "$(rp $port "$WA" provision --add "app server")" "$(printf 'provisioned=app server\npinned=\nexit=0')"
done
# The assigner's workspace-only case (JST-329): no member in scope, so plain provision.
# `git worktree add` leaves member folders empty, and statuscheck FAILs any member
# list reports uninitialized — provision must check them all out, pinned.
inits() { ( cd "$1" && bash "$REPOS_SH" list ) | awk -F'\t' '$2 == "member" { printf "%s=%s ", $1, $3 }'; }
for port in sh ${PORTS:+ps}; do
  ns="wo-$port"; mk5 "$ns" none; WO="$LAB/$ns/W"; sfx=""; [ "$port" = ps ] && sfx=" (win)"
  is "workspace-only: a fresh worktree's members aren't checked out$sfx" "$(inits "$WO")" "app=no server=no "
  is "workspace-only: provision pins every member$sfx" "$(rp $port "$WO" provision)" "$(printf 'provisioned=\npinned=app server\nexit=0')"
  is "  …all checked out now, so statuscheck passes them$sfx" "$(inits "$WO")" "app=yes server=yes "
  is "  …each detached at its recorded gitlink$sfx" \
    "$(for m in app server; do printf '%s:%s ' "$(git -C "$WO/$m" branch --show-current)" "$( [ "$(git -C "$WO/$m" rev-parse HEAD)" = "$(git -C "$WO" rev-parse "HEAD:$m")" ] && echo pinned )"; done)" ":pinned :pinned "
  is "  …and no member branch was created$sfx" "$(for m in app server; do git ls-remote --heads "$LAB/$ns/remotes/$m.git" "$E"; done | wc -l | tr -d ' ')" 0
  # The work is the root's alone: it gets the PR, straight into --base, with no landing step.
  echo w > "$WO/w.txt"; git -C "$WO" add w.txt; git -C "$WO" commit -qm "XX-8 root work"
  is "workspace-only: push pushes the root$sfx" "$(rp $port "$WO" push)" "$(printf 'pushed=.\nexit=0')"
  clearfgh; rm -rf "$FGH/body" "$FGH/created"; echo 5 > "$FGH/next"; printf 'XX-8.\n' > "$LAB/$ns/body.md"
  is "workspace-only: open-prs opens the root's PR into --base$sfx" \
    "$(rp $port "$WO" open-prs --title "XX-8: root" --body-file "$LAB/$ns/body.md" --base development)" \
    "$(printf 'repo\tslug\tpr\taction\turl\n.\t%s/parent\t5\tcreated\thttps://github.com/%s/parent/pull/5\nexit=0' "$ns" "$ns")"
  is "  …the gate reviews it as single-step$sfx" "$(rp $port "$WO" gate --base development | sed -n '1,4p')" \
    "$(printf 'phase=review\nreason=PR #5 open\nroot=open\nmembers=none')"
  grep -q 'jst:pr-set' "$FGH/body/${ns}_parent#5" && no "  …a PR-set section on a set of one$sfx" || ok "  …no PR-set section on a set of one$sfx"
  # A workspace-only sub-task: its own worktree, provisioned plain, its PR into the parent branch.
  ES=feature/XX-9-sub; WS="$LAB/$ns/WS"
  git -C "$LAB/$ns/main" worktree add -q -b "$ES" "$WS" "$E"
  is "workspace-only sub-task: provision pins every member$sfx" "$(rp $port "$WS" provision)" "$(printf 'provisioned=\npinned=app server\nexit=0')"
  echo s > "$WS/s.txt"; git -C "$WS" add s.txt; git -C "$WS" commit -qm "XX-9 sub work"; rp $port "$WS" push >/dev/null
  echo 6 > "$FGH/next"
  is "workspace-only sub-task: open-prs opens the root's PR into the parent branch$sfx" \
    "$(rp $port "$WS" open-prs --title "XX-9: sub" --body-file "$LAB/$ns/body.md" --base "$E")" \
    "$(printf 'repo\tslug\tpr\taction\turl\n.\t%s/parent\t6\tcreated\thttps://github.com/%s/parent/pull/6\nexit=0' "$ns" "$ns")"
  is "  …based on the parent branch$sfx" "$(tail -1 "$FGH/created")" "$ns/parent $E $ES XX-9: sub"
done
# A member in scope "when unsure" (assigner 5D) that stayed empty doesn't take part either,
# as gate counts it — so the root's work still gets its PR (JST-329 review).
for port in sh ${PORTS:+ps}; do
  ns="ie-$port"; mk5 "$ns" none; WI="$LAB/$ns/W"; sfx=""; [ "$port" = ps ] && sfx=" (win)"
  rp $port "$WI" provision --add app >/dev/null
  echo w > "$WI/w.txt"; git -C "$WI" add w.txt; git -C "$WI" commit -qm "XX-8 root only"; rp $port "$WI" push >/dev/null
  clearfgh; rm -rf "$FGH/body" "$FGH/created"; echo 5 > "$FGH/next"; printf 'XX-8.\n' > "$LAB/$ns/body.md"
  is "an empty in-scope member: open-prs still opens the root's PR$sfx" \
    "$(rp $port "$WI" open-prs --title "XX-8: x" --body-file "$LAB/$ns/body.md" --base development)" \
    "$(printf 'repo\tslug\tpr\taction\turl\n.\t%s/parent\t5\tcreated\thttps://github.com/%s/parent/pull/5\nexit=0' "$ns" "$ns")"
  is "  …and gate agrees: one PR, under review$sfx" "$(rp $port "$WI" gate --base development | sed -n '1,4p')" \
    "$(printf 'phase=review\nreason=PR #5 open\nroot=open\nmembers=none')"
done
# The other side: a member whose PR already merged (a merge commit, so nothing is ahead)
# still takes part — and the root's own work gets its own PR (JSW-88), merged last, after the lander.
for port in sh ${PORTS:+ps}; do
  ns="mm-$port"; mk5 "$ns"; WM="$LAB/$ns/W"; sfx=""; [ "$port" = ps ] && sfx=" (win)"
  rp $port "$WM" provision >/dev/null
  echo a > "$WM/app/a.txt"; git -C "$WM/app" add a.txt; git -C "$WM/app" commit -qm "XX-8 app"; rp $port "$WM" push >/dev/null
  git -C "$WM/app" push -q origin "HEAD:development"   # merged: the base now holds it
  echo w > "$WM/w.txt"; git -C "$WM" add w.txt; git -C "$WM" commit -qm "XX-8 root"; git -C "$WM" push -q origin "$E"
  clearfgh; rm -rf "$FGH/body" "$FGH/created"; echo 99 > "$FGH/next"; printf 'XX-8.\n' > "$LAB/$ns/body.md"
  printf '11\tMERGED\tdevelopment\thttps://github.com/%s/app/pull/11\n' "$ns" > "$FGH/prs/${ns}_app@${E//\//%}"
  is "a member's merged PR: the root's own commits still get their PR$sfx" \
    "$(rp $port "$WM" open-prs --title "XX-8: x" --body-file "$LAB/$ns/body.md" --base development)" \
    "$(printf 'repo\tslug\tpr\taction\turl\n.\t%s/parent\t99\tcreated\thttps://github.com/%s/parent/pull/99\nexit=0' "$ns" "$ns")"
  is "  …into the root's base$sfx" "$(cat "$FGH/created" 2>/dev/null)" "$ns/parent development $E XX-8: x"
done
fi   # provision, sync, push, open-prs
# remove-check: is a worktree safe to delete? Squash merges leave commits on no remote.
if runs remove-check; then   # the remove-check sweeps' fixture
for port in sh ${PORTS:+ps}; do
  ns="rc-$port"; mk5 "$ns"; WR="$LAB/$ns/W"; sfx=""; [ "$port" = ps ] && sfx=" (win)"
  rp $port "$WR" provision >/dev/null
  echo w > "$WR/app/w.txt"; git -C "$WR/app" add w.txt; git -C "$WR/app" commit -qm w; rp $port "$WR" push >/dev/null
  RCH='repo\tresult\tdetail'
  is "remove-check: everything pushed → safe$sfx" "$(rp $port "$WR" remove-check)" \
    "$(printf "$RCH"'\n.\tok\tclean, everything pushed\napp\tok\tclean, everything pushed\nserver\tok\tclean, everything pushed\nsafe=yes\nexit=0')"
  cr repos-remove-check safe rpc "$WR" remove-check
  # JSW-105: a git read remove-check makes failing in turn: unknown (safe=no), never safe=yes. Its own status and branch
  # reads are the same calls as s_list's columns, which the sweep excuses unseen: each also fails on its own.
  vsweep remove-check j_remove "everything pushed (safe)" "$WR" "* --get submodule.*.branch *"
  is "remove-check: …git status failing: unknown, never clean$sfx" "$(failing "* status --porcelain*" rp $port "$WR" remove-check | grep -E '^\.|^app|^safe')" \
    "$(printf '.\tunknown\tgit status failed: fatal: injected\napp\tunknown\tgit status failed: fatal: injected\nsafe=no')"
  is "remove-check: …git branch failing: unknown, never every branch pushed$sfx" "$(failing "* branch --show-current *" rp $port "$WR" remove-check | grep -E '^\.|^app|^safe')" \
    "$(printf '.\tunknown\tgit branch failed: fatal: injected\napp\tunknown\tgit branch failed: fatal: injected\nsafe=no')"
  # The root's git dir is the main checkout's: another branch's unpushed commits outlive this worktree (JSW-14).
  git -C "$LAB/$ns/main" switch -qc side; echo s > "$LAB/$ns/main/s.txt"; git -C "$LAB/$ns/main" add s.txt
  git -C "$LAB/$ns/main" commit -qm side; git -C "$LAB/$ns/main" switch -q development
  is "remove-check: another branch's unpushed commits in the shared root aren't this worktree's$sfx" \
    "$(rp $port "$WR" remove-check | grep -E '^\.|^safe')" "$(printf '.\tok\tclean, everything pushed\nsafe=yes')"
  echo r > "$WR/r.txt"; git -C "$WR" add r.txt; git -C "$WR" commit -qm r
  is "  …but its own branch's are$sfx" "$(rp $port "$WR" remove-check | grep -E '^\.|^safe')" \
    "$(printf ".\tunpushed\t$E has commits on no remote (1), and no merged PR covers them\nsafe=no")"
  git -C "$WR" reset -q --hard HEAD~1
  echo stray > "$WR/server/stray.txt"
  is "remove-check: an untracked file in a member is work$sfx" "$(rp $port "$WR" remove-check | grep -E '^server|^safe|^exit')" \
    "$(printf 'server\tdirty\t1 uncommitted or untracked path(s)\nsafe=no\nexit=1')"
  cr repos-remove-check dirty rpc "$WR" remove-check
  rm "$WR/server/stray.txt"
  echo u > "$WR/app/u.txt"; git -C "$WR/app" add u.txt; git -C "$WR/app" commit -qm u
  is "remove-check: a commit pushed nowhere$sfx" "$(rp $port "$WR" remove-check | grep -E '^app|^safe')" \
    "$(printf "app\tunpushed\t$E has commits on no remote (1), and no merged PR covers them\nsafe=no")"
  vsweep remove-check j_remove "a commit pushed nowhere (unpushed)" "$WR" "* --get submodule.*.branch *"
  # The squash case: the PR merged as a new commit and its branch was deleted.
  git -C "$WR/app" push -q origin "$E"; git -C "$WR/app" push -q origin --delete "$E"; git -C "$WR/app" fetch -q --prune
  mkdir -p "$FGH/heads"; git -C "$WR/app" rev-parse HEAD > "$FGH/heads/$(printf '%s@%s' "${ns}_app" "${E//\//%}")"
  is "remove-check: commits on no remote, but the head of a merged PR → safe$sfx" "$(rp $port "$WR" remove-check | grep -E '^app|^safe')" \
    "$(printf 'app\tok\tcommits on no remote are the head of a merged PR\nsafe=yes')"
  vsweep remove-check j_remove "commits on no remote, the head of a merged PR (safe)" "$WR" "* --get submodule.*.branch *"
  git -C "$WR/app" rev-parse HEAD~1 > "$FGH/heads/$(printf '%s@%s' "${ns}_app" "${E//\//%}")"
  is "remove-check: a merged PR whose head is older doesn't cover newer commits$sfx" "$(rp $port "$WR" remove-check | grep -E '^safe')" "safe=no"
done
fi   # the remove-check sweeps' fixture
# Single repo: push always pushes, open-prs opens the root's PR with no PR-set section.
if runs; then
for port in sh ${PORTS:+ps}; do
  sfx=""; [ "$port" = ps ] && sfx=" (win)"; S5="$LAB/solo-$port"
  git clone -q git@github.com:acme/solo.git "$S5"; mkdir -p "$S5/.jst"; printf 'DEFAULT_BASE_BRANCH=development\n' > "$S5/.jst/jira-sdlc-tools.env"
  git -C "$S5" switch -qc "feature/XX-9-$port"; echo x > "$S5/x.txt"; git -C "$S5" add x.txt; git -C "$S5" commit -qm x
  is "single: provision has nothing to do$sfx" "$(rp $port "$S5" provision)" "$(printf 'provisioned=\npinned=\nexit=0')"
  is "single: push pushes the branch$sfx" "$(rp $port "$S5" push)" "$(printf 'pushed=.\nexit=0')"
  clearfgh; rm -rf "$FGH/body" "$FGH/created"; echo 3 > "$FGH/next"; printf 'XX-9.\n' > "$LAB/b9.md"
  is "single: open-prs opens the root's PR into --base$sfx" "$(rp $port "$S5" open-prs --title "XX-9: x" --body-file "$LAB/b9.md" --base development)" \
    "$(printf 'repo\tslug\tpr\taction\turl\n.\tacme/solo\t3\tcreated\thttps://github.com/acme/solo/pull/3\nexit=0')"
  grep -q 'jst:pr-set' "$FGH/body/acme_solo#3" && no "single: a PR-set section was added$sfx" || ok "  …no PR-set section on a single repo$sfx"
done
fi

# --- 6. conflicts, the gate's pause, the gitlink re-land (JSW-32, JSW-88) -------------
runs resolutions since conflicts gate && echo "repos.sh — conflicts, gate's phase=conflict and the gitlink re-land (fake gh, real git)"

mkdir -p "$LAB/oldgit"   # a git too old for merge-tree --write-tree: only `git version` lies
printf '#!/usr/bin/env bash\n[ "$1" = version ] && { echo "git version 2.30.0"; exit 0; }\nexec "%s" "$@"\n' "$REAL_GIT" > "$LAB/oldgit/git"
chmod +x "$LAB/oldgit/git"
mkdir -p "$LAB/nofetch"   # a git that can't reach any origin: ls-remote fails, the rest is real
printf '#!/usr/bin/env bash\nfor a in "$@"; do [ "$a" = ls-remote ] && { echo "fatal: unable to access origin" >&2; exit 128; }; done\nexec "%s" "$@"\n' "$REAL_GIT" > "$LAB/nofetch/git"
chmod +x "$LAB/nofetch/git"
# csweep <label> <dir> <conflicts args…> — `conflicts` read plainly, then with each of its git calls failing in turn
# (the port in $port): a failure shows (the output changes), and every row it changes reads `error`, never another
# result (clean, behind, gitlink, conflict); a row of the plain run that a failure drops counts as changed, unless its
# repo reads error (a repo that can't be read at all is one error row, its other rows not printed). The calls whose output `conflicts` never reads (s_list's slug, branch,
# dirty and ahead columns), and <off> (a glob, `-` for none: a read this case doesn't use), may fail unseen; a run that
# exits other than 0 or 4 failed as a whole, which is seen. A git call
# added later without its exit checked fails it. csweep <label> <dir> <off> <conflicts args…>
csweep() { local label="$1" dir="$2" off="$3" d="$LAB/csweep" n i plain out call bad="" hit=0; shift 3
  sw_on conflicts || return 0   # --sweep only (JSW-108: it ran in the default run, JSW-104)
  rm -rf "$d"; mkdir -p "$d"; export FAIL_GIT_DIR="$d" FAIL_GIT_NTH=0; RP_PRE="$LAB/failgit:"
  rp "$port" "$dir" conflicts "$@" >/dev/null; rm -f "$d/n"   # once to fetch, then counted
  plain=$(rp "$port" "$dir" conflicts "$@"); printf '%s\n' "$plain" > "$d/plain"
  n=$(sw_count "$d/n") || bad="the healthy run counted no git call: its fixture broke before conflicts ran, or the counter didn't record
"
  i=1
  while [ "$i" -le "$n" ]; do
    if shard_skip "$i"; then i=$((i + 1)); continue; fi
    rm -f "$d/n" "$d/failed"; FAIL_GIT_NTH=$i; out=$(rp "$port" "$dir" conflicts "$@")
    if [ -f "$d/failed" ]; then
      hit=$((hit + 1)); call=$(cut -d' ' -f2- "$d/failed" | cut -c1-140)
      if [ "$out" = "$plain" ]; then   # unseen: allowed only for a read this run doesn't use
        case " $call " in
          *" config --get remote.origin.url "*|*" remote get-url origin "*|*" branch --show-current "*|*" status --porcelain"*|*" rev-list --count @{u}..HEAD "*) ;;
          $off) ;;
          *) bad="$bad$call → unseen
" ;;
        esac
      elif case "$out" in *exit=0|*exit=4) false ;; *) true ;; esac; then
        :   # the run failed as a whole (another exit): a failed read, seen; what it printed is no table
      else
        bad="$bad$(printf '%s\n' "$out" | awk -F'\t' -v c="$call" 'NR == FNR { if (NF >= 3) p[$1 FS $2] = $3; next }
          NF >= 3 { seen[$1 FS $2] = 1; if ($3 == "error") err[$1] = 1; else if (p[$1 FS $2] != $3) print c " → " $1 " " $3 }
          END { for (k in p) if (!(k in seen)) { split(k, f, FS); if (!(f[1] in err)) print c " → " f[1] " " f[2] " dropped" } }' "$d/plain" -)"
        case "$bad" in *[!$'\n']) bad="$bad
" ;; esac
      fi
    fi
    i=$((i + 1))
  done
  RP_PRE=""; unset FAIL_GIT_NTH FAIL_GIT_DIR; sw_reached conflicts "$label"
  is "sweep: conflicts, $label$(shard_of "$n"): each of its $hit git calls failing in turn: seen, and never a result but error$sfx" "$bad" ""; }
CFH='repo\tagainst\tresult\tfiles\tsensitive\trecipe'
RSH='repo\tcommit\tby\tfiles'
SNH=$(printf 'commit\tkind')
setprn() { printf '%b\n' "$4" > "$FGH/prs/${1}_$2@${3//\//%}"; }   # setprn <ns> <repo> <branch> <rows>
edit() { # edit <dir> <file> <text> <message> — commit one change and push it to the current branch
  printf '%s\n' "$3" > "$1/$2"; git -C "$1" add "$2"; git -C "$1" commit -qm "$4"; git -C "$1" push -q origin HEAD
}
if runs resolutions since conflicts gate; then   # their sweeps' fixture: one issue's branch through merges, then pointers
for port in sh ${PORTS:+ps}; do
  ns="cf-$port"; mk5 "$ns" none; MN="$LAB/$ns/main"; sfx=""; [ "$port" = ps ] && sfx=" (win)"
  C1=feature/XX-11-one; C2=feature/XX-12-two
  for b in "$C1" "$C2"; do git -C "$MN" branch "$b"; git -C "$MN" push -q origin "$b"; done
  # Two issues editing the same line of app's README, each on its own branch.
  git -C "$MN/app" switch -qc "$C1"; edit "$MN/app" README.md one "XX-11 one"
  git -C "$MN/app" switch -q development; git -C "$MN/app" switch -qc "$C2"; edit "$MN/app" README.md two "XX-12 two"
  git -C "$MN/app" switch -q development
  W1="$LAB/$ns/W1"; git -C "$MN" worktree add -q "$W1" "$C1"; rp $port "$W1" provision >/dev/null
  clearfgh
  is "conflicts: against the base, clean; a member without the branch takes no part$sfx" "$(rp $port "$W1" conflicts)" \
    "$(printf "$CFH"'\n.\torigin/development\tclean\t-\t-\t-\napp\torigin/development\tclean\t-\t-\t-\nexit=0')"
  cr repos-conflicts clean rpc "$W1" conflicts
  is "conflicts --against: two open branches conflict (P9), the base doesn't$sfx" "$(rp $port "$W1" conflicts --against "$C2")" \
    "$(printf "$CFH"'\n.\torigin/development\tclean\t-\t-\t-\n.\t%s\tclean\t-\t-\t-\napp\torigin/development\tclean\t-\t-\t-\napp\t%s\tconflict\tREADME.md\t-\t-\nexit=0' "$C2" "$C2")"
  cr repos-conflicts against-branch rpc "$W1" conflicts --against "$C2"
  is "  …the dry run touched nothing$sfx" "$(git -C "$W1/app" status --porcelain; git -C "$W1/app" rev-parse --abbrev-ref HEAD)" "$C1"
  setprn "$ns" app "$C1" "21\tOPEN\tdevelopment\thttps://github.com/$ns/app/pull/21"
  is "gate: two open branches conflicting is no pause$sfx" "$(rp $port "$W1" gate | sed -n 1p)" "phase=review"
  is "conflicts: an --against branch the root's origin lacks is an error (exit 4), the member no row$sfx" \
    "$(rp $port "$W1" conflicts --against feature/XX-99-gone)" \
    "$(printf "$CFH"'\n.\torigin/development\tclean\t-\t-\t-\n.\tfeature/XX-99-gone\terror\torigin has no feature/XX-99-gone\t-\t-\napp\torigin/development\tclean\t-\t-\t-\nexit=4')"
  cr repos-conflicts error rpc "$W1" conflicts --against feature/XX-99-gone
  # The base moves: a clean change makes it behind, then a change to the same line conflicts.
  SC="$LAB/$ns/scratch-app"; git clone -q "git@github.com:$ns/app.git" "$SC"
  edit "$SC" other.txt x "base: another file"
  is "conflicts: behind, when it merges clean but lacks the base$sfx" "$(rp $port "$W1" conflicts | grep '^app')" "$(printf 'app\torigin/development\tbehind\t-\t-\t-')"
  cr repos-conflicts behind rpc "$W1" conflicts
  edit "$SC" README.md base "base: the same line"
  is "conflicts: the base changed the same line$sfx" "$(rp $port "$W1" conflicts | grep '^app')" "$(printf 'app\torigin/development\tconflict\tREADME.md\t-\t-')"
  cr repos-conflicts conflict rpc "$W1" conflicts
  is "gate: phase=conflict replaces review, naming the repo and files$sfx" "$(rp $port "$W1" gate | sed -n '1,4p')" \
    "$(printf 'phase=conflict\nreason=conflicts with origin/development in app: README.md\nroot=none\nmembers=open')"
  cr repos-gate conflict rpc "$W1" gate
  is "  …and --base is read in the root only$sfx" "$(rp $port "$W1" gate --base development | sed -n 1p)" "phase=conflict"
  RP_PRE="$LAB/oldgit:"
  is "conflicts: a git older than 2.38 is an error per repo, never clean$sfx" "$(rp $port "$W1" conflicts)" \
    "$(printf "$CFH"'\n.\torigin/development\terror\tgit 2.30.0 has no merge-tree --write-tree (needs 2.38 or later)\t-\t-\napp\torigin/development\terror\tgit 2.30.0 has no merge-tree --write-tree (needs 2.38 or later)\t-\t-\nserver\torigin/development\terror\tgit 2.30.0 has no merge-tree --write-tree (needs 2.38 or later)\t-\t-\nexit=4')"
  is "gate: on that git, the phase stands and says the check didn't run$sfx" "$(rp $port "$W1" gate | sed -n '1,2p')" \
    "$(printf 'phase=review\nreason=member PRs open: app (conflicts not checked: git 2.30.0 has no merge-tree --write-tree, needs 2.38)')"
  RP_PRE=""
  # The hand resolution: merge the base, resolve, push. The pause lifts.
  git -C "$W1/app" merge -q origin/development >/dev/null 2>&1; echo "one and base" > "$W1/app/README.md"
  git -C "$W1/app" add README.md; git -C "$W1/app" commit -qm "XX-11 merge development"; git -C "$W1/app" push -q origin "$C1"
  is "gate: resolved and pushed, the pause lifts$sfx" "$(rp $port "$W1" gate | sed -n '1,2p')" "$(printf 'phase=review\nreason=member PRs open: app')"
  is "  …conflicts reads it clean against the base$sfx" "$(rp $port "$W1" conflicts | grep '^app')" "$(printf 'app\torigin/development\tclean\t-\t-\t-')"
  echo "unpushed" > "$W1/app/README.md"; git -C "$W1/app" commit -qam "XX-11 local only"
  is "  …it reads origin's branch, not the local one$sfx" "$(rp $port "$W1" conflicts | grep '^app')" "$(printf 'app\torigin/development\tclean\t-\t-\t-')"
  git -C "$W1/app" reset -q --hard "origin/$C1"
  # JSW-33: the resolutions verb lists the merges that resolved a conflict, newest first.
  is "resolutions: the hand merge, by=hand, with the file it resolved$sfx" "$(rp $port "$W1" resolutions)" \
    "$(printf "$RSH"'\napp\t%s\thand\tREADME.md\nexit=0' "$(git -C "$W1/app" rev-parse "origin/$C1")")"
  cr repos-resolutions resolutions-hand rpc "$W1" resolutions
  HANDM=$(git -C "$W1/app" rev-parse "origin/$C1")
  edit "$SC" README.md "base again" "base: the same line again"
  git -C "$W1/app" fetch -q origin; git -C "$W1/app" merge -q origin/development >/dev/null 2>&1; echo "one, base again" > "$W1/app/README.md"
  git -C "$W1/app" add README.md
  git -C "$W1/app" commit -qm "XX-11 merge development: resolve 1 conflicted file" -m "Conflict-Resolved: README.md"
  git -C "$W1/app" push -q origin "$C1"
  is "  …the resolve mode's merge (its trailer) is by=agent, listed first$sfx" "$(rp $port "$W1" resolutions)" \
    "$(printf "$RSH"'\napp\t%s\tagent\tREADME.md\napp\t%s\thand\tREADME.md\nexit=0' "$(git -C "$W1/app" rev-parse HEAD)" "$HANDM")"
  edit "$SC" other2.txt y "base: a clean change"
  git -C "$W1/app" fetch -q origin; git -C "$W1/app" merge -q --no-edit origin/development >/dev/null 2>&1; git -C "$W1/app" push -q origin "$C1"
  is "  …a merge that merged clean isn't one$sfx" "$(rp $port "$W1" resolutions | sed -n 2p | cut -f3)" "agent"
  # JSW-105: each git read resolutions makes failing in turn is an error row (exit 4), never a shorter clean listing.
  # server has no branch of this issue: it takes no part, and its base is never read.
  vsweep resolutions j_resolutions "an agent's merge, a hand merge and a clean one" "$W1" "* --get submodule.server.branch *"
  is "resolutions: …git rev-list failing: an error row, never no resolutions$sfx" \
    "$(failing "* rev-list --merges *" rp $port "$W1" resolutions | grep -E '^app|^exit')" \
    "$(printf 'app\t-\terror\tgit rev-list failed: fatal: injected\nexit=4')"
  # JSW-33: since — does an approval still cover the branch? Only resolutions and clean base merges keep it.
  AGENTM=$(git -C "$W1/app" rev-parse HEAD^1); BASEM=$(git -C "$W1/app" rev-parse HEAD)
  is "since: the approved commit is the head, approved$sfx" "$(rp $port "$W1" since --repo app --commit "$BASEM")" \
    "$(printf 'verdict=approved\nreason=origin/%s is the approved commit\n%s\nexit=0' "$C1" "$SNH")"
  cr repos-resolutions since-approved rpc "$W1" since --repo app --commit "$BASEM"
  is "  …only a clean merge of the base since, approved$sfx" "$(rp $port "$W1" since --repo app --commit "$AGENTM")" \
    "$(printf 'verdict=approved\nreason=only clean merges of origin/development since the approval\n%s\n%s\tbase-merge\nexit=0' "$SNH" "$BASEM")"
  is "  …a resolution and a clean base merge since, the resolution review$sfx" "$(rp $port "$W1" since --repo app --commit "$HANDM")" \
    "$(printf 'verdict=resolution-review\nreason=1 conflict-resolving merge(s) since the approval, the rest clean merges of origin/development\n%s\n%s\tresolution\n%s\tbase-merge\nexit=0' "$SNH" "$AGENTM" "$BASEM")"
  cr repos-resolutions since-resolution-review rpc "$W1" since --repo app --commit "$HANDM"
  # JSW-105: each git read since makes failing in turn is verdict=error (exit 4): never approved, never another verdict.
  vsweep since j_since "approved: the approved commit is the head" "$W1" "* --get submodule.server.branch *" --repo app --commit "$BASEM"
  vsweep since j_since "approved: a clean base merge since" "$W1" "* --get submodule.server.branch *" --repo app --commit "$AGENTM"
  vsweep since j_since "resolution-review" "$W1" "* --get submodule.server.branch *" --repo app --commit "$HANDM"
  is "since: …git rev-list failing: verdict=error, never no commits since (approved)$sfx" \
    "$(failing "* rev-list --reverse *" rp $port "$W1" since --repo app --commit "$AGENTM" | sed -n '1,2p;$p')" \
    "$(printf 'verdict=error\nreason=git rev-list failed: fatal: injected\nexit=4')"
  is "since: …an approved commit this clone hasn't: full, as a force push that dropped it$sfx" \
    "$(rp $port "$W1" since --repo app --commit 1234567890abcdef1234567890abcdef12345678 | sed -n '1p;$p')" "$(printf 'verdict=full\nexit=0')"
  edit "$W1/app" extra.txt late "XX-11 a commit after the approval"; PLAIN=$(git -C "$W1/app" rev-parse HEAD)
  is "  …a plain commit since is a full re-review$sfx" "$(rp $port "$W1" since --repo app --commit "$BASEM")" \
    "$(printf 'verdict=full\nreason=1 commit(s) since the approval no review read (a commit, or a merge that isn'"'"'t a clean one of origin/development)\n%s\n%s\tcommit\nexit=0' "$SNH" "$PLAIN")"
  cr repos-resolutions since-full rpc "$W1" since --repo app --commit "$BASEM"
  vsweep since j_since "full: a plain commit since" "$W1" "* --get submodule.server.branch *" --repo app --commit "$BASEM"
  edit "$SC" other3.txt z "base: another clean change"
  git -C "$W1/app" fetch -q origin; git -C "$W1/app" merge -q --no-commit origin/development >/dev/null 2>&1
  echo "slipped in" > "$W1/app/README.md"; git -C "$W1/app" add README.md; git -C "$W1/app" commit -qm "XX-11 merge development"
  git -C "$W1/app" push -q origin "$C1"; EDITM=$(git -C "$W1/app" rev-parse HEAD)
  is "  …a clean base merge carrying edits of its own is a merge, a full re-review$sfx" "$(rp $port "$W1" since --repo app --commit "$PLAIN" | sed -n '1p;4p')" \
    "$(printf 'verdict=full\n%s\tmerge' "$EDITM")"
  git -C "$W1/app" reset -q --hard "$AGENTM"; echo "rebased" > "$W1/app/extra.txt"; git -C "$W1/app" add extra.txt
  git -C "$W1/app" commit -qm "XX-11 rewritten"; git -C "$W1/app" push -qf origin "$C1"
  is "  …a force push that drops the approved commit is a full re-review$sfx" "$(rp $port "$W1" since --repo app --commit "$EDITM" | sed -n '1,2p')" \
    "$(printf 'verdict=full\nreason=origin/%s doesn'"'"'t contain the approved %s (a rebase or a force push)' "$C1" "$EDITM")"
  is "  …--repo names one of the project's repos$sfx" "$(rp $port "$W1" since --repo nope --commit "$EDITM")" "exit=2"
  is "  …and --commit is a sha$sfx" "$(rp $port "$W1" since --repo app --commit HEAD)" "exit=2"
  runs conflicts gate || continue   # the rest is the conflicts and gate sweeps' fixture (since's and resolutions' are done)
  # Sensitive files ask, recipes don't (JSW-33): a CI workflow and a numbered migration both sides added.
  C3=feature/XX-16-sens; git -C "$MN" branch "$C3"; git -C "$MN" push -q origin "$C3"
  git -C "$MN/app" fetch -q origin; git -C "$MN/app" switch -qc "$C3" origin/development
  mkdir -p "$MN/app/.github/workflows" "$MN/app/core/migrations"
  printf 'ours\n' > "$MN/app/.github/workflows/ci.yml"; printf 'ours\n' > "$MN/app/core/migrations/0002_ours.py"
  git -C "$MN/app" add .github core; git -C "$MN/app" commit -qm "XX-16 ci and a migration"
  git -C "$MN/app" push -q origin "$C3"; git -C "$MN/app" switch -q development
  git -C "$SC" pull -q origin development
  mkdir -p "$SC/.github/workflows" "$SC/core/migrations"
  printf 'theirs\n' > "$SC/.github/workflows/ci.yml"; printf 'theirs\n' > "$SC/core/migrations/0002_ours.py"
  git -C "$SC" add .github core; git -C "$SC" commit -qm "base: ci and a migration"; git -C "$SC" push -q origin HEAD
  W3="$LAB/$ns/W3"; git -C "$MN" worktree add -q "$W3" "$C3"; rp $port "$W3" provision >/dev/null
  setprn "$ns" app "$C3" "26\tOPEN\tdevelopment\thttps://github.com/$ns/app/pull/26"
  is "conflicts: a CI workflow is sensitive, a migration both sides added is the migration-number recipe$sfx" \
    "$(rp $port "$W3" conflicts | grep '^app')" \
    "$(printf 'app\torigin/development\tconflict\t.github/workflows/ci.yml core/migrations/0002_ours.py\t.github/workflows/ci.yml\tmigration-number:core/migrations/0002_ours.py')"
  cr repos-conflicts sensitive-recipe rpc "$W3" conflicts
  is "gate: phase=conflict says which files are sensitive$sfx" "$(rp $port "$W3" gate | sed -n '1p;5p')" \
    "$(printf 'phase=conflict\nsensitive=app:.github/workflows/ci.yml')"
  cr repos-gate conflict-sensitive rpc "$W3" gate
  # Origin unreachable (a git whose ls-remote fails, as a network outage does): the check can't be read.
  RP_PRE="$LAB/nofetch:"
  is "gate: a check it can't read is stop, and says unknown=conflicts$sfx" "$(rp $port "$W3" gate | sed -n '1p;5p')" \
    "$(printf 'phase=stop\nunknown=conflicts')"
  cr repos-gate stop-unknown-conflicts rpc "$W3" gate
  RP_PRE=""
  setprn "$ns" app "$C3" "26\tCLOSED\tdevelopment\thttps://github.com/$ns/app/pull/26"
  is "  …and a stop that is a decision says nothing of the kind$sfx" "$(rp $port "$W3" gate | grep -c '^unknown=')" "0"
  setprn "$ns" app "$C3" "26\tOPEN\tdevelopment\thttps://github.com/$ns/app/pull/26"
  # JSW-36: one migration number under two names, one per side. Git merges it clean; Django's migrate doesn't.
  mig() { # mig <branch> <file…> — a root branch, and app's branch off origin/development adding to each file, pushed
    local b="$1" f; shift; git -C "$MN" branch "$b"; git -C "$MN" push -q origin "$b"
    git -C "$MN/app" fetch -q origin; git -C "$MN/app" switch -qc "$b" origin/development
    for f; do mkdir -p "$MN/app/${f%/*}"; printf '%s\n' "$b" >> "$MN/app/$f"; git -C "$MN/app" add "$f"; done
    git -C "$MN/app" commit -qm "$b migrations"; git -C "$MN/app" push -q origin "$b"; git -C "$MN/app" switch -q development
  }
  onbase() { # onbase <file…> — the base adds to each file
    local f; git -C "$SC" pull -q origin development
    for f; do mkdir -p "$SC/${f%/*}"; printf 'base\n' >> "$SC/$f"; git -C "$SC" add "$f"; done
    git -C "$SC" commit -qm "base: migrations"; git -C "$SC" push -q origin HEAD
  }
  C4=feature/XX-17-mig-a; C5=feature/XX-18-mig-c
  mig "$C4" shop/migrations/0002_a.py; mig "$C5" shop/migrations/0002_c.py; onbase shop/migrations/0002_b.py
  W4="$LAB/$ns/W4"; git -C "$MN" worktree add -q "$W4" "$C4"; rp $port "$W4" provision >/dev/null
  setprn "$ns" app "$C4" "27\tOPEN\tdevelopment\thttps://github.com/$ns/app/pull/27"
  is "conflicts: 0002_a and the base's 0002_b in one folder are the migration-number recipe, ours named$sfx" \
    "$(rp $port "$W4" conflicts --against "$C5" | grep '^app')" \
    "$(printf 'app\torigin/development\tconflict\tshop/migrations/0002_a.py shop/migrations/0002_b.py\t-\tmigration-number:shop/migrations/0002_a.py\napp\t%s\tconflict\tshop/migrations/0002_a.py shop/migrations/0002_c.py\t-\tmigration-number:shop/migrations/0002_a.py' "$C5")"
  is "gate: …a pause, naming both files, none sensitive$sfx" "$(rp $port "$W4" gate | sed -n '1,2p;5p')" \
    "$(printf 'phase=conflict\nreason=conflicts with origin/development in app: shop/migrations/0002_a.py shop/migrations/0002_b.py\nsensitive=')"
  C6=feature/XX-19-mig-apps; mig "$C6" blog/migrations/0003_x.py; onbase news/migrations/0003_z.py
  is "conflicts: one number in two apps' folders is no conflict$sfx" "$(rp $port "$W4" conflicts --branch "$C6" | grep '^app')" \
    "$(printf 'app\torigin/development\tbehind\t-\t-\t-')"
  C7=feature/XX-20-mig-numbers; mig "$C7" shop/migrations/0005_y.py; onbase shop/migrations/0006_w.py
  is "conflicts: two numbers in one folder are no conflict$sfx" "$(rp $port "$W4" conflicts --branch "$C7" | grep '^app')" \
    "$(printf 'app\torigin/development\tbehind\t-\t-\t-')"
  C8=feature/XX-21-mig-edit; mig "$C8" core/migrations/0002_ours.py; onbase core/migrations/0002_ours.py core/migrations/0002_other.py
  is "conflicts: a migration the merge base has, only edited, is sensitive, never the recipe$sfx" \
    "$(rp $port "$W4" conflicts --branch "$C8" | grep '^app')" \
    "$(printf 'app\torigin/development\tconflict\tcore/migrations/0002_ours.py\tcore/migrations/0002_ours.py\t-')"
  # JSW-104 revision 1: a git read classify makes that fails is an error row, never read as an answer: the migrations a
  # side added (a clash missed: behind), whether the merge base has a migration (absent: the recipe, not sensitive),
  # whether the base is already in (behind).
  is "conflicts: …git diff-tree failing: error, never the clash missed$sfx" "$(failing "* diff-tree *" rp $port "$W4" conflicts | grep '^app')" \
    "$(printf 'app\torigin/development\terror\tgit diff-tree failed: fatal: injected\t-\t-')"
  is "conflicts: …git failing to read the merge base's migration: error, never the recipe$sfx" \
    "$(failing "*0002_ours.py*" rp $port "$W4" conflicts --branch "$C8" | grep '^app')" \
    "$(printf 'app\torigin/development\terror\tgit ls-tree failed: fatal: injected\t-\t-')"
  is "conflicts: …git merge-base --is-ancestor failing: error, never behind$sfx" \
    "$(failing "* merge-base --is-ancestor *" rp $port "$W4" conflicts --branch "$C6" | grep '^app')" \
    "$(printf 'app\torigin/development\terror\tgit merge-base failed: fatal: injected\t-\t-')"
  # server has no branch of these issues: it takes no part, and its base is never read.
  csweep "one migration number under two names, against the base and another branch" "$W4" "* --get submodule.server.branch *" --against "$C5"
  csweep "a migration the merge base has, edited (sensitive)" "$W4" "* --get submodule.server.branch *" --branch "$C8"

  # Member pointers (P16). Another issue's landing moved app's pointer on the root's base to A1;
  # this issue's app PR merged after it, so its merge commit MC contains A1.
  LB=feature/XX-13-land; git -C "$MN" branch "$LB"; git -C "$MN" push -q origin "$LB"
  git -C "$MN/app" switch -qc "$LB"; edit "$MN/app" f.txt feature "XX-13 change"; FEAT=$(git -C "$MN/app" rev-parse HEAD)
  git -C "$MN/app" switch -q development; git -C "$MN/app" pull -q origin development
  edit "$MN/app" g.txt a1 "XX-10 landed"; A1=$(git -C "$MN/app" rev-parse HEAD)
  git -C "$MN" add app; git -C "$MN" commit -qm "XX-10: land app"; git -C "$MN" push -q origin development
  git -C "$MN/app" merge -q --no-ff "$LB" -m "Merge pull request #31 (XX-13)"; git -C "$MN/app" push -q origin development
  MC=$(git -C "$MN/app" rev-parse HEAD)
  WL="$LAB/$ns/WL"; git -C "$MN" worktree add -q "$WL" "$LB"; rp $port "$WL" provision >/dev/null
  setprn "$ns" app "$LB" "31\tMERGED\tdevelopment\thttps://github.com/$ns/app/pull/31"
  printf '%s\n' "$MC" > "$FGH/merge/${ns}_app#31"
  # A branch whose pointer contains the base's: git fast-forwards it, GitHub calls it a conflict.
  ptr() { # ptr <branch> <sha> — a scratch root branch off $LB with app's pointer at <sha>, pushed
    git -C "$WL" switch -qc "$1" "$LB" 2>/dev/null; git -C "$WL" update-index --cacheinfo "160000,$2,app"
    git -C "$WL" commit -qm "pointer"; git -C "$WL" push -q origin "$1"; git -C "$WL" switch -q "$LB"
  }
  ptr feature/XX-14-ff "$MC"; ptr feature/XX-15-diverged "$FEAT"
  setprn "$ns" parent feature/XX-14-ff "41\tOPEN\tdevelopment\thttps://github.com/$ns/parent/pull/41"
  setprn "$ns" app feature/XX-14-ff "31\tMERGED\tdevelopment\thttps://github.com/$ns/app/pull/31"
  setprn "$ns" parent feature/XX-15-diverged "42\tOPEN\tdevelopment\thttps://github.com/$ns/parent/pull/42"
  setprn "$ns" app feature/XX-15-diverged "31\tMERGED\tdevelopment\thttps://github.com/$ns/app/pull/31"
  is "conflicts: a pointer that contains the other side's is gitlink$sfx" "$(rp $port "$WL" conflicts --branch feature/XX-14-ff | grep '^\.')" \
    "$(printf '.\torigin/development\tgitlink\tapp\t-\tgitlink:app')"
  cr repos-conflicts gitlink rpc "$WL" conflicts --branch feature/XX-14-ff
  is "gate: gitlink is no pause: the lander re-lands it$sfx" "$(rp $port "$WL" gate --branch feature/XX-14-ff | sed -n 1p)" "phase=land"
  # JSW-105: the landing PR's classify and gate_pointers failing in turn: a stop with unknown=, never review-landing.
  vsweep gate j_gate "land: another landing moved a pointer the root PR moves too (gitlink)" "$WL" - --branch feature/XX-14-ff
  # JSW-104: git diff hides a pointer's move when told to (submodule.<name>.ignore, in the config or .gitmodules, or
  # diff.ignoreSubmodules): the pointer both sides moved is still read, and still a gitlink, never a real conflict.
  for how in config:submodule.app.ignore .gitmodules:submodule.app.ignore config:diff.ignoreSubmodules; do
    cf="$WL/.gitmodules"; [ "${how%%:*}" = config ] && cf="$(git -C "$WL" rev-parse --path-format=absolute --git-common-dir)/config"
    git config -f "$cf" "${how#*:}" all
    is "conflicts: …with ${how#*:}=all in the ${how%%:*}, still gitlink$sfx" "$(rp $port "$WL" conflicts --branch feature/XX-14-ff | grep '^\.')" \
      "$(printf '.\torigin/development\tgitlink\tapp\t-\tgitlink:app')"
    git config -f "$cf" --unset "${how#*:}"; git -C "$WL" checkout -q -- .gitmodules
  done
  # JSW-104 revision 1 (review run 487): a git diff that fails prints nothing, which read as "no pointer moved": behind.
  cf="$(git -C "$WL" rev-parse --path-format=absolute --git-common-dir)/config"
  git config -f "$cf" diff.orderFile no-such-orderfile
  is "conflicts: …diff.orderFile naming a missing file (git diff exits 128): error, never behind$sfx" \
    "$(rp $port "$WL" conflicts --branch feature/XX-14-ff | grep '^\.')" \
    "$(printf '.\torigin/development\terror\tgit diff failed: fatal: failed to read orderfile '"'"'no-such-orderfile'"'"': No such file or directory\t-\t-')"
  git config -f "$cf" --unset diff.orderFile
  # JSW-104 revision 2: the containment check failing (git merge-base, both commits here) read as a conflict: now error.
  is "conflicts: …whether one pointer contains the other, git merge-base failing: error, never conflict$sfx" \
    "$(failing "* merge-base --is-ancestor *" rp $port "$WL" conflicts --branch feature/XX-14-ff | grep '^\.')" \
    "$(printf '.\torigin/development\terror\tapp: git can'"'"'t tell whether one of its pointers contains the other\t-\t-')"
  # Neither member has a branch of these two issues: neither takes part, and their bases are never read.
  csweep "a pointer both sides moved, one containing the other (gitlink)" "$WL" "* --get submodule.*.branch *" --branch feature/XX-14-ff
  csweep "pointers that diverged (conflict)" "$WL" "* --get submodule.*.branch *" --branch feature/XX-15-diverged
  is "conflicts: pointers that diverged are a real conflict$sfx" "$(rp $port "$WL" conflicts --branch feature/XX-15-diverged | grep '^\.')" \
    "$(printf '.\torigin/development\tconflict\tapp\t-\t-')"
  is "gate: …on a root PR whose member merged, the lander's: it moves the pointer to the merge commit, which contains both$sfx" \
    "$(rp $port "$WL" gate --branch feature/XX-15-diverged | sed -n '1,2p')" \
    "$(printf 'phase=land\nreason=every member PR is merged (app); the workspace'"'"'s pointers to land: repos.sh land XX-15')"
  if [ "$port" = sh ]; then OUT=$(cd "$WL" && bash "$REPOS_SH" gate --against x 2>&1; echo "exit=$?")
  else OUT=$(cd "$WL" && pwsh -NoProfile -File "$REPOS_PS" gate --against x 2>&1; echo "exit=$?"); fi
  is "usage: --against belongs to conflicts$sfx" "$OUT" \
    "$(printf 'repos: --against is for conflicts only\nexit=2')"
done
fi   # section 6

# --- 7. stories: plan, cut and the story base (JSW-72) ------------------------------
if runs plan cut; then   # the plan and cut sweeps' fixture
echo "repos.sh — stories: plan, cut and the story base (fake Jira, fake gh, real git)"

# jira.sh with a fake curl: issue view <KEY> answers $FJ/<KEY>.json, any other key 404s.
export XDG_CACHE_HOME="$LAB/cache"; mkdir -p "$XDG_CACHE_HOME/jira-sdlc"
printf 'cloud-1' > "$XDG_CACHE_HOME/jira-sdlc/example.atlassian.net.cloudid"
FJ="$LAB/fj"; mkdir -p "$FJ"; export FJ
cat > "$LAB/bin4/curl" <<'CURL'
#!/usr/bin/env bash
out=/dev/null url=""
while [ $# -gt 0 ]; do case "$1" in -o) out=$2; shift 2 ;; -X|-u|-H|-w|--data|--max-time) shift 2 ;; -*) shift ;; *) url=$1; shift ;; esac; done
k=${url#*/rest/api/3/issue/}; k=${k%%\?*}
if [ -f "$FJ/$k.json" ]; then cat "$FJ/$k.json" > "$out"; printf 200
else printf '{"errorMessages":["Issue does not exist or you do not have permission to see it."]}' > "$out"; printf 404; fi
CURL
chmod +x "$LAB/bin4/curl"
# The win/ port reads Jira through jira.ps1, which speaks HTTPS to Atlassian's host: JST_JIRA_PS points it at this
# fake instead, answering as jira.sh over the fake curl does (repos.sh ignores it).
cat > "$LAB/fake-jira.ps1" <<'FJPS'
$k = ''; for ($i = 0; $i -lt $args.Count; $i++) { if ($args[$i] -eq 'view') { $k = [string]$args[$i + 1] } }
$f = Join-Path $env:FJ "$k.json"
if (Test-Path -LiteralPath $f) { [Console]::Out.Write((Get-Content -LiteralPath $f -Raw)); exit 0 }
[Console]::Error.WriteLine('jira: HTTP 404 — not found (or no permission — Jira masks 403 as 404): ["Issue does not exist or you do not have permission to see it."]')
exit 4
FJPS
export JST_JIRA_PS="$LAB/fake-jira.ps1"
jstory() { # jstory <key> <summary> <feature…> — a story as issue view answers it; EPIC=<key> files it under an epic
  local k="$1" t="$2" f subs="" p=""; shift 2
  for f; do subs="${subs:+$subs,}{\"key\":\"$f\"}"; done
  [ -z "${EPIC:-}" ] || p=",\"parent\":{\"key\":\"$EPIC\",\"fields\":{\"issuetype\":{\"name\":\"Epic\",\"subtask\":false,\"hierarchyLevel\":1}}}"
  printf '{"key":"%s","fields":{"summary":"%s","issuetype":{"name":"Story","subtask":false,"hierarchyLevel":0}%s,"subtasks":[%s]}}' "$k" "$t" "$p" "$subs" > "$FJ/$k.json"
}
jfeat() { # jfeat <key> <story> <summary> <last verdict: approved|changes|-> <blocker…>
  local k="$1" st="$2" t="$3" v="$4" b links="" c=""; shift 4
  for b; do links="${links:+$links,}{\"id\":\"1\",\"type\":{\"name\":\"Blocks\"},\"inwardIssue\":{\"key\":\"$b\"}}"; done
  para() { printf '{"body":{"type":"doc","version":1,"content":[{"type":"paragraph","content":[{"type":"text","text":"%s"}]}]}}' "$1"; }
  case "$v" in
    approved) c="$(para 'CHANGES REQUESTED — an earlier run'),$(para 'APPROVED — every dimension passes')" ;;
    changes)  c="$(para 'APPROVED — an earlier run'),$(para 'CHANGES REQUESTED — two findings')" ;;
    *)        c="$(para 'Task memory (jira-task-executor)')" ;;
  esac
  printf '{"key":"%s","fields":{"summary":"%s","issuetype":{"name":"Subtask","subtask":true,"hierarchyLevel":-1},"parent":{"key":"%s"},"issuelinks":[%s],"comment":{"comments":[%s]}}}' \
    "$k" "$t" "$st" "$links" "$c" > "$FJ/$k.json"
}
jstory XX-40 "The story!" XX-41 XX-42 XX-43 XX-44
jfeat XX-41 XX-40 "First piece" -
jfeat XX-42 XX-40 "Second, after the first" - XX-41
jfeat XX-43 XX-40 "Third piece" approved
jfeat XX-44 XX-40 "Last piece" - XX-42 XX-43
jstory XX-50 "A loop" XX-51 XX-52
jfeat XX-51 XX-50 "One" - XX-52
jfeat XX-52 XX-50 "Two" changes XX-51
jstory XX-60 "Members story" XX-61 XX-62
# A story under an Epic (JSW-75): the epic is its Jira parent, never its story.
EPIC=XX-69 jstory XX-70 "Under an epic" XX-71
jfeat XX-71 XX-70 "Its piece" -
jfeat XX-61 XX-60 "App piece" -
jfeat XX-62 XX-60 "Server piece" - XX-61

mk7() { # mk7 <ns> [members] — $LAB/<ns>/main: a project on GitHub owner <ns> (members: app and server), WORKTREES_DIR $LAB/<ns>/wt
  local ns="$1" r="$LAB/$1/remotes" n
  mkdir -p "$r" "$LAB/$ns/wt"
  for n in parent app server; do git config --global "url.$r/$n.git.insteadOf" "git@github.com:$ns/$n.git"; done
  mkrepo "$r/seed-parent"; git clone -q --bare "$r/seed-parent" "$r/parent.git"
  git clone -q "git@github.com:$ns/parent.git" "$LAB/$ns/main"; mkdir -p "$LAB/$ns/main/.jst"
  printf 'PROJECT-KEY=XX\nDEFAULT_BASE_BRANCH=development\nWORKTREES_DIR=%s\nJIRA_ACCOUNT_URL=example.atlassian.net\n' "$LAB/$ns/wt" > "$LAB/$ns/main/.jst/jira-sdlc-tools.env"
  printf 'jira-sdlc-tools.local.env\n' > "$LAB/$ns/main/.jst/.gitignore"
  if [ -n "${2:-}" ]; then
    printf 'JST_MEMBERS = app server\n' >> "$LAB/$ns/main/.jst/jira-sdlc-tools.env"
    mkremote "$r" app; mkremote "$r" server
    git -C "$LAB/$ns/main" submodule add -q -b development "git@github.com:$ns/app.git" app
    git -C "$LAB/$ns/main" submodule add -q -b development "git@github.com:$ns/server.git" server
  fi
  git -C "$LAB/$ns/main" add .jst; git -C "$LAB/$ns/main" commit -qm jst; git -C "$LAB/$ns/main" push -q origin development
}
for port in sh ${PORTS:+ps}; do
  runs plan || break   # a single repo's story: the plan sweep's fixture (cut's is the one with members, below)
  ns="st-$port"; mk7 "$ns"; SM="$LAB/$ns/main"; WT="$LAB/$ns/wt"; WTN="<LAB>/$ns/wt"; sfx=""; [ "$port" = ps ] && sfx=" (win)"
  SB=feature/XX-40-the-story; ST="https://github.com/$ns/story"
  pr() { setprn "$ns" parent "$1" "$2"; }   # pr <branch> <rows> — the root's PRs from <branch>
  is "plan: usage — --role is required$sfx" "$(rp $port "$SM" plan XX-40)" "exit=2"
  is "plan: usage — a key is required$sfx" "$(rp $port "$SM" plan --role reviewer)" "exit=2"
  both4p() { is "$1$sfx" "$(rp $port "$SM" "${@:3}")" "$(printf '%b' "$2")"; }
  both4p "plan: no story branch yet — every root ready, the rest blocked" \
    "story=XX-40\nbranch=-\nXX-41 ready no branch yet: repos.sh cut XX-41\nXX-42 blocked by XX-41\nXX-43 ready no branch yet: repos.sh cut XX-43\nXX-44 blocked by XX-42 XX-43\nXX-40 collecting no branch on origin yet: repos.sh cut XX-40\nexit=0" \
    plan XX-40 --role reviewer
  cr repos-plan no-branch rpc "$SM" plan XX-40 --role reviewer
  both4p "cut: a feature waits for its story's branch" \
    "error=the story XX-40 has no branch on origin yet — repos.sh cut XX-40 cuts it\nexit=1" cut XX-41 --role assigner
  both4p "cut: the story's branch, from origin/development" \
    "cut=XX-40\nbranch=$SB\nbase=development\nworktree=\nmembers=\nexit=0" cut XX-40 --role assigner
  is "  …pushed, its parentbranch set$sfx" "$(git -C "$SM" ls-remote --heads origin "$SB" | wc -l | tr -d ' ') $(git -C "$SM" config "branch.$SB.parentbranch")" "1 development"
  both4p "cut: the story again — no worktree while it collects" \
    "error=XX-40 is collecting (0 of 4 features merged) — its worktree comes once every feature has merged\nexit=1" cut XX-40 --role assigner
  both4p "cut: a blocked feature is refused" "error=XX-42 is blocked by XX-41 — cut it once they merge\nexit=1" cut XX-42 --role assigner
  both4p "cut: a ready feature — branch from the story's, worktree" \
    "cut=XX-41\nbranch=feature/XX-41-first-piece\nbase=$SB\nworktree=$WTN/worktree-XX-41\nmembers=\nexit=0" cut XX-41 --role assigner
  is "  …its worktree is on it, cut from the story's tip, parentbranch the story's$sfx" \
    "$(git -C "$WT/worktree-XX-41" branch --show-current) $(git -C "$WT/worktree-XX-41" rev-parse HEAD) $(git -C "$SM" config branch.feature/XX-41-first-piece.parentbranch)" \
    "feature/XX-41-first-piece $(git -C "$SM" rev-parse "origin/$SB") $SB"
  both4p "cut: again — idempotent, the same worktree" \
    "cut=XX-41\nbranch=feature/XX-41-first-piece\nbase=$SB\nworktree=$WTN/worktree-XX-41\nmembers=\nexit=0" cut XX-41 --role assigner
  rp $port "$SM" cut XX-43 --role assigner >/dev/null
  pr feature/XX-41-first-piece "1\tMERGED\t$SB\t$ST/pull/1"
  pr feature/XX-43-third-piece "3\tOPEN\t$SB\t$ST/pull/3"
  both4p "plan: merged, ready, approved (open, last verdict APPROVED), blocked; the story collects" \
    "story=XX-40\nbranch=$SB\nXX-41 merged $ns/parent#1 merged into $SB\nXX-42 ready no branch yet: repos.sh cut XX-42\nXX-43 approved $ns/parent#3 open; the last verdict APPROVED\nXX-44 blocked by XX-42 XX-43\nXX-40 collecting 1 of 4 features merged\nexit=0" \
    plan XX-40 --role reviewer
  cr repos-plan collecting rpc "$SM" plan XX-40 --role reviewer
  pr feature/XX-43-third-piece "3\tOPEN\tdevelopment\t$ST/pull/3"
  is "plan: a feature PR off the story's branch is in-progress, saying so$sfx" "$(rp $port "$SM" plan XX-40 --role reviewer | grep '^XX-43')" \
    "XX-43 in-progress $ns/parent#3 targets 'development', but its base is '$SB'"
  echo "gh: HTTP 502" > "$FGH/prs/${ns}_parent@feature%XX-43-third-piece.error"
  both4p "plan: gh failing is unknown, exit 4" \
    "story=XX-40\nbranch=$SB\nXX-41 merged $ns/parent#1 merged into $SB\nXX-42 ready no branch yet: repos.sh cut XX-42\nXX-43 unknown $ns/parent: gh: HTTP 502\nXX-44 blocked by XX-42 XX-43\nXX-40 collecting 1 of 4 features merged\nexit=4" \
    plan XX-40 --role reviewer
  cr repos-plan unknown rpc "$SM" plan XX-40 --role reviewer
  rm "$FGH/prs/${ns}_parent@feature%XX-43-third-piece.error"
  rp $port "$SM" cut XX-42 --role assigner >/dev/null
  pr feature/XX-42-second-after-the-first "2\tOPEN\t$SB\t$ST/pull/2"
  is "plan: an open PR with no verdict is in-review$sfx" "$(rp $port "$SM" plan XX-40 --role reviewer | grep '^XX-42')" "XX-42 in-review $ns/parent#2 open"
  pr feature/XX-42-second-after-the-first "2\tMERGED\t$SB\t$ST/pull/2"; pr feature/XX-43-third-piece "3\tMERGED\t$SB\t$ST/pull/3"
  is "plan: a branch with no PR is in-progress$sfx" "$(rp $port "$SM" cut XX-44 --role assigner >/dev/null; rp $port "$SM" plan XX-40 --role reviewer | grep '^XX-44')" \
    "XX-44 in-progress feature/XX-44-last-piece, no PR yet"
  pr feature/XX-44-last-piece "4\tMERGED\t$SB\t$ST/pull/4"
  both4p "plan: every feature merged — the story's QA" \
    "story=XX-40\nbranch=$SB\nXX-41 merged $ns/parent#1 merged into $SB\nXX-42 merged $ns/parent#2 merged into $SB\nXX-43 merged $ns/parent#3 merged into $SB\nXX-44 merged $ns/parent#4 merged into $SB\nXX-40 qa every feature merged; no PR into its base yet: QA the story in its worktree (repos.sh cut XX-40)\nexit=0" \
    plan XX-40 --role reviewer
  cr repos-plan qa rpc "$SM" plan XX-40 --role reviewer
  both4p "cut: a merged feature is refused" "error=XX-41 is merged into $SB — nothing to cut\nexit=1" cut XX-41 --role assigner
  both4p "cut: the story's worktree, once every feature merged" \
    "cut=XX-40\nbranch=$SB\nbase=development\nworktree=$WTN/worktree-XX-40\nmembers=\nexit=0" cut XX-40 --role assigner
  pr "$SB" "9\tOPEN\tdevelopment\t$ST/pull/9"
  is "plan: the story's PR open — landing$sfx" "$(rp $port "$SM" plan XX-40 --role reviewer | tail -2)" "$(printf 'XX-40 landing %s/parent#9 open\nexit=0' "$ns")"
  cr repos-plan landing rpc "$SM" plan XX-40 --role reviewer
  # JSW-105: plan's git reads (origin's branches, the story's parentbranch: its PRs' base) failing in turn: unknown.
  vsweep plan j_plan "the story's PR open (landing)" "$SM" "-" XX-40 --role reviewer
  pr "$SB" "9\tMERGED\tdevelopment\t$ST/pull/9"
  is "plan: its PR merged — merged$sfx" "$(rp $port "$SM" plan XX-40 --role reviewer | tail -2)" "$(printf 'XX-40 merged %s/parent#9 merged into development\nexit=0' "$ns")"
  cr repos-plan merged rpc "$SM" plan XX-40 --role reviewer
  both4p "cut: a merged story is refused" "error=XX-40 is merged — nothing to cut\nexit=1" cut XX-40 --role assigner
  both4p "plan: a cycle blocks both, and says so" \
    "story=XX-50\nbranch=-\nXX-51 blocked by XX-52 — a cycle: remove one of its links\nXX-52 blocked by XX-51 — a cycle: remove one of its links\nXX-50 collecting no branch on origin yet: repos.sh cut XX-50\nexit=0" \
    plan XX-50 --role reviewer
  cr repos-plan cycle rpc "$SM" plan XX-50 --role reviewer
  both4p "plan: a feature is not a story" "error=XX-41 is a feature of XX-40 — plan the story: repos.sh plan XX-40\nexit=1" plan XX-41 --role reviewer
  cr repos-plan feature rpc "$SM" plan XX-41 --role reviewer
  both4p "plan: Jira can't read the story — unknown, exit 4" \
    "error=Jira can't read XX-404: jira: HTTP 404 — not found (or no permission — Jira masks 403 as 404): [\"Issue does not exist or you do not have permission to see it.\"]\nexit=4" \
    plan XX-404 --role reviewer
  cr repos-plan jira-error rpc "$SM" plan XX-404 --role reviewer
  # JSW-75: an Epic parent is the story's epic, not a story of which it would be a feature.
  both4p "plan: a story under an Epic is a story" \
    "story=XX-70\nbranch=-\nXX-71 ready no branch yet: repos.sh cut XX-71\nXX-70 collecting no branch on origin yet: repos.sh cut XX-70\nexit=0" \
    plan XX-70 --role reviewer
  both4p "plan: its feature is still its feature, not the epic's" "error=XX-71 is a feature of XX-70 — plan the story: repos.sh plan XX-70\nexit=1" \
    plan XX-71 --role reviewer
  both4p "cut: a story under an Epic — its branch from development, not the epic's" \
    "cut=XX-70\nbranch=feature/XX-70-under-an-epic\nbase=development\nworktree=\nmembers=\nexit=0" cut XX-70 --role assigner
  both4p "cut: its feature — from the story's branch" \
    "cut=XX-71\nbranch=feature/XX-71-its-piece\nbase=feature/XX-70-under-an-epic\nworktree=$WTN/worktree-XX-71\nmembers=\nexit=0" cut XX-71 --role assigner
done

# The story base with members: the story's branch in the root and in app, a feature cut with app, its
# member PRs targeting the story's branch, and the story growing into server.
for port in sh ${PORTS:+ps}; do
  ns="sm-$port"; mk7 "$ns" members; SM="$LAB/$ns/main"; WT="$LAB/$ns/wt"; WTN="<LAB>/$ns/wt"; sfx=""; [ "$port" = ps ] && sfx=" (win)"
  SB=feature/XX-60-members-story; F=feature/XX-61-app-piece
  is "cut: a story with --add app — its branch in the root and in app$sfx" "$(rp $port "$SM" cut XX-60 --role assigner --add app)" \
    "$(printf 'cut=XX-60\nbranch=%s\nbase=development\nworktree=\nmembers=app\nexit=0' "$SB")"
  is "  …on app's origin, from app's base, and not on server's$sfx" \
    "$(git ls-remote --heads "$LAB/$ns/remotes/app.git" "$SB" | cut -f1) $(git ls-remote --heads "$LAB/$ns/remotes/server.git" "$SB" | wc -l | tr -d ' ')" \
    "$(git ls-remote --heads "$LAB/$ns/remotes/app.git" development | cut -f1) 0"
  is "  …the main checkout's members didn't move$sfx" "$(git -C "$SM/app" branch --show-current)" development
  is "cut: a feature — provisioned with the story's members$sfx" "$(rp $port "$SM" cut XX-61 --role assigner)" \
    "$(printf 'cut=XX-61\nbranch=%s\nbase=%s\nworktree=%s\nmembers=app\nexit=0' "$F" "$SB" "$WTN/worktree-XX-61")"
  W61="$WT/worktree-XX-61"
  is "  …app is on the feature's branch, cut from its story branch, parentbranch the story's$sfx" \
    "$(git -C "$W61/app" branch --show-current) $(git -C "$W61/app" config "branch.$F.parentbranch")" "$F $SB"
  setprn "$ns" app "$F" "5\tOPEN\t$SB\thttps://github.com/$ns/app/pull/5"
  is "gate: the feature's member PR targets the story's branch — review, not off its base$sfx" "$(rp $port "$W61" gate | sed -n '1,2p')" \
    "$(printf 'phase=review\nreason=member PRs open: app')"
  is "  …and with --base naming the story's branch, the same$sfx" "$(rp $port "$W61" gate --base "$SB" | sed -n 1p)" "phase=review"
  echo w > "$W61/app/w.txt"; git -C "$W61/app" add w.txt; git -C "$W61/app" commit -qm "XX-61 work"
  is "sync: merges the story's branch, not development$sfx" "$(rp $port "$W61" sync)" "$(printf 'synced=app\nexit=0')"
  is "provision --add server: the story grows into server first$sfx" "$(rp $port "$W61" provision --add server)" \
    "$(printf 'provisioned=app server\npinned=\nexit=0')"
  is "  …server's origin has the story's branch (from its base) and the feature's$sfx" \
    "$(git ls-remote --heads "$LAB/$ns/remotes/server.git" "$SB" "$F" | wc -l | tr -d ' ') $(git -C "$W61/server" config "branch.$F.parentbranch")" "2 $SB"
  setprn "$ns" app "$F" "5\tMERGED\t$SB\thttps://github.com/$ns/app/pull/5"
  is "plan: member PRs merged, the landing still ahead — approved$sfx" "$(rp $port "$SM" plan XX-60 --role reviewer)" \
    "$(printf 'story=XX-60\nbranch=%s\nXX-61 approved member PRs merged (%s/app#5); land them into %s (repos.sh land)\nXX-62 blocked by XX-61\nXX-60 collecting 0 of 2 features merged\nexit=0' "$SB" "$ns" "$SB")"
  [ "$port" = sh ] && cr repos-plan members-land rpc "$SM" plan XX-60 --role reviewer
  setprn "$ns" parent "$F" "7\tOPEN\t$SB\thttps://github.com/$ns/parent/pull/7"
  is "plan: …the landing PR open — still approved$sfx" "$(rp $port "$SM" plan XX-60 --role reviewer | grep '^XX-61')" \
    "XX-61 approved member PRs merged ($ns/app#5); the landing PR $ns/parent#7 into $SB is open"
  setprn "$ns" parent "$F" "7\tMERGED\t$SB\thttps://github.com/$ns/parent/pull/7"
  is "plan: …the landing PR merged — merged, and its dependent ready$sfx" "$(rp $port "$SM" plan XX-60 --role reviewer | sed -n '3,4p')" \
    "$(printf 'XX-61 merged %s/app#5, %s/parent#7 merged into %s\nXX-62 ready no branch yet: repos.sh cut XX-62' "$ns" "$ns" "$SB")"
  is "cut: --add is for a story's branch only$sfx" "$(rp $port "$SM" cut XX-62 --role assigner --add server)" "exit=2"
  # JSW-105: with members, plan's repo set is read again for each feature's PRs and the story's (s_list: .gitmodules,
  # each member's checkout, its base). Each of its git calls failing in turn is unknown, never another phase, and cut on
  # a merged feature refuses whatever fails. A feature's PRs don't read the members' bases (the story's branch is it).
  # cut on a feature reads only its own line, never the story's (its parentbranch, its repo set read again, its
  # members' bases), so a failure there is unseen by design: every unseen call is excused (`*`; the plan sweeps see
  # each one), and the judge asks only that it never cuts.
  vsweep plan j_plan "with members, a merged feature (its member PR and its landing PR)" "$SM" "* --get submodule.*.branch *" XX-60 --role reviewer
  vsweep cut j_cut "with members, a merged feature (refused)" "$SM" "*" XX-61 --role assigner
  rp $port "$SM" cut XX-62 --role assigner >/dev/null
  setprn "$ns" parent feature/XX-62-server-piece "8\tMERGED\t$SB\thttps://github.com/$ns/parent/pull/8"
  setprn "$ns" parent "$SB" "9\tOPEN\tdevelopment\thttps://github.com/$ns/parent/pull/9"
  setprn "$ns" app "$SB" "4\tOPEN\tdevelopment\thttps://github.com/$ns/app/pull/4"
  is "plan: with members, the story's PRs open (the root's and app's) — landing$sfx" "$(rp $port "$SM" plan XX-60 --role reviewer | tail -2)" \
    "$(printf 'XX-60 landing %s/parent#9 open; %s/app#4 open\nexit=0' "$ns" "$ns")"
  # The story's own PRs are judged against each member's base: a base that can't be read is unknown too (the reads of it
  # plan's first set and the features' make are unseen: excused; story_prs's changes the answer, so the judge sees it).
  vsweep plan j_plan "with members, the story's PRs open (landing)" "$SM" "* --get submodule.*.branch *" XX-60 --role reviewer
done
fi   # section 7

unset GIT_CONFIG_GLOBAL

# A sweep asked for that didn't run proved nothing, and must not pass (JSW-109, JSW-112): every declared case of each
# verb swept (each named one, or every one) is reached exactly once per port, and nothing undeclared is. A case missed
# sits in no block `runs` takes for its verb (or is gone). Reaching its line counts, whatever SWEEP_SHARD left it (a
# shard may fail none of a sweep's calls).
if [ -n "$VSWEEP" ]; then
  while IFS= read -r c; do
    sw_on "${c%%: *}" || continue
    for port in sh ${PORTS:+ps}; do sfx=""; [ "$port" = ps ] && sfx=" (win)"
      k=$(printf '%s' "$REACHED" | grep -cxF "$port $c")
      case "$k" in
        1) ;;
        0) no "sweep: $c$sfx: declared, never reached (its line sits in no block runs takes for ${c%%: *}, or is gone)" ;;
        *) no "sweep: $c$sfx: reached $k times (a label names one case: give each line its own)" ;;
      esac
    done
  done <<< "$SWEEP_CASES"
  while IFS= read -r r; do
    [ -z "$r" ] || printf '%s\n' "$SWEEP_CASES" | grep -qxF "${r#* }" \
      || no "sweep: ${r#* }$([ "${r%% *}" = ps ] && echo ' (win)'): reached, never declared (add it to SWEEP_CASES)"
  done <<< "$REACHED"
else   # what CI sweeps (JSW-108: one repos-sweep job per verb) is every declared verb, and nothing else
  is "validator.yml: the repos-sweep matrix sweeps the declared verbs ($SWEEP_VERBS)" \
    "$(sed -n 's/^ *- {verb: \([a-z-]*\).*/\1/p' "$ROOT/.github/workflows/validator.yml" | sort -u | paste -sd' ' -)" \
    "$(printf '%s\n' $SWEEP_VERBS | sort | paste -sd' ' -)"
fi

echo
[ -n "$VSWEEP" ] || echo "check-repos: the verdict sweeps ($SWEEP_VERBS) not run: --sweep [<verb>…] runs them"
printf 'check-repos%s: %d passed, %d failed\n' "${VSWEEP:+ --sweep ${VONLY:-(every verb)}${SWEEP_SHARD:+, shard $SWEEP_SHARD}}" "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
