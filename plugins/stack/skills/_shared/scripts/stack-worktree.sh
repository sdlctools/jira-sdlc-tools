#!/usr/bin/env bash
# stack-worktree.sh — the local branch and worktree a stack skill writes in: stack/survey, stack/build or stack/release
# (JSW-143), cut from the base, in its own worktree, so the main checkout's files are never touched. Nothing is pushed:
# the branch is local, and the host (or the person) delivers it.
#
#   stack-worktree.sh <survey|build|release> [--base <branch>] [--dir <worktrees folder>] [--create-dir]
#
# Run from the project: its main checkout or any checkout of it (with member repos, the workspace, never a member).
#
#   the base      --base, else STACK_BASE, else the branch the main checkout is on. Read where it is newest: origin's
#                 copy when the local branch is behind it or missing, the local branch when it is ahead (its commits
#                 come along: ahead= counts them) or there is no origin; the two diverged → refused
#   the folder    --dir, else STACK_WORKTREES_DIR, else <main checkout>-worktrees (relative: to the main checkout).
#                 Missing → exit 3 with missing=<dir>, unless --create-dir
#   the branch    stack/<kind>. Missing → cut from the base (state=new). Delivered, by any kind of merge (in the base's
#                 history; or squashed or rebased: every file it changed holds its content at a commit of the base,
#                 and every member pointer it moved is contained in the pointer the base records) →
#                 cut again from the base (state=reset). Otherwise its work is kept and a run continues on it
#                 (state=continue); when the base moved on since, the base is merged in first (merged=yes), so the
#                 worktree is always the base plus the branch's own work. A conflict there is refused, the merge undone
#   the worktree  <folder>/worktree-stack-<kind>, on the branch. One already there must be that branch's, with no
#                 uncommitted work (its own files, and each member checked out in it); a member checked out in it
#                 follows the pointer the root records (reset: at that commit; continue: fast-forwarded)
#
# Output, key=value lines: main=, base=, base_ref= (what the branch was cut from), base_sha=, ahead=, branch=,
# worktree=, state=, merged=yes|no, commits= (the branch's commits the base lacks), doc=present|absent
# (stack.d/STACK.md at the base), stack= (line 2 of ./stack at the base, or none).
#
# Exit 0 ready; 2 refused (the reason on stderr, and error=<reason>), the branch as it was; 3 the folder is missing.

set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/_stack.sh"

usage() { sed -n '2,7p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
refuse() { printf 'stack-worktree: %s\n' "$*" >&2; printf 'error=%s\n' "$*"; exit 2; }

KIND=${1:-}; shift || true
case $KIND in survey | build | release) ;; *) usage ;; esac
BASE=${STACK_BASE:-} DIR=${STACK_WORKTREES_DIR:-} CREATE=0
while [ $# -gt 0 ]; do
  case $1 in
    --base) [ $# -ge 2 ] || usage; BASE=$2; shift 2 ;;
    --dir) [ $# -ge 2 ] || usage; DIR=$2; shift 2 ;;
    --create-dir) CREATE=1; shift ;;
    *) usage ;;
  esac
done

TOP=$(git rev-parse --show-toplevel 2>/dev/null) || refuse "not in a git repository"
SUPER=$(git -C "$TOP" rev-parse --show-superproject-working-tree 2>/dev/null)
[ -z "$SUPER" ] || refuse "$TOP is a member of the workspace $SUPER: run from the workspace's root"
MAIN=$(main_worktree "$TOP")
[ -n "$MAIN" ] && [ -d "$MAIN" ] || refuse "can't find the main checkout of $TOP"
g() { git -C "$MAIN" "$@"; }

[ -n "$BASE" ] || BASE=$(g branch --show-current)
[ -n "$BASE" ] || refuse "the main checkout is on a detached HEAD: name the base (STACK_BASE=<branch>)"
g check-ref-format --branch "$BASE" >/dev/null 2>&1 || refuse "not a branch name: $BASE"

# The base, where it is newest.
if g remote get-url origin >/dev/null 2>&1; then
  g fetch -q origin "+refs/heads/$BASE:refs/remotes/origin/$BASE" 2>/dev/null \
    || printf 'stack-worktree: could not fetch %s from origin: using what is here\n' "$BASE" >&2
fi
L=""; R=""
g show-ref -q --verify "refs/heads/$BASE" && L="refs/heads/$BASE"
g show-ref -q --verify "refs/remotes/origin/$BASE" && R="refs/remotes/origin/$BASE"
AHEAD=0
if [ -n "$L" ] && [ -n "$R" ]; then
  if g merge-base --is-ancestor "$L" "$R"; then REF=$R
  elif g merge-base --is-ancestor "$R" "$L"; then REF=$L; AHEAD=$(g rev-list --count "$R..$L")
  else refuse "the local $BASE and origin's have diverged: bring them together first"; fi
elif [ -n "$L" ]; then REF=$L
elif [ -n "$R" ]; then REF=$R
else refuse "no branch $BASE, here or on origin"; fi
BASE_SHA=$(g rev-parse --verify "$REF^{commit}") || refuse "can't read $REF"

# The folder.
[ -n "$DIR" ] || DIR="$MAIN-worktrees"
case $DIR in /*) ;; *) DIR="$MAIN/$DIR" ;; esac
if [ ! -d "$DIR" ]; then
  if [ "$CREATE" = 1 ]; then mkdir -p "$DIR" || refuse "can't make $DIR"
  else printf 'missing=%s\n' "$DIR"; printf 'stack-worktree: the worktrees folder %s does not exist (--create-dir makes it)\n' "$DIR" >&2; exit 3; fi
fi
DIR=$(cd "$DIR" && pwd -P)
BRANCH="stack/$KIND" WT="$DIR/worktree-stack-$KIND"

# delivered: the branch's own changes are in the base already, by any kind of merge (a merge commit, a squash, a
# rebase). Since its merge base with the base:
#   - every file it changed holds exactly the branch's content at the base or at one of the base's commits since;
#   - every member pointer it moved is delivered only when the pointer the base records contains the branch's member
#     commit (in the member's repo, the main checkout's), so a member change the base lacks is never thrown away; one
#     it removed, only when the base has no pointer there either. A member that can't be read counts as not delivered.
# A branch that changed nothing counts as delivered. 1 not delivered, or can't tell.
delivered() {
  local mb c src dst old new st path rec
  local -a paths
  mb=$(g merge-base "$BRANCH" "$BASE_SHA") || return 1
  while IFS=$'\t' read -r st path; do
    read -r src dst old new _ <<<"${st#:}"
    if [ "$dst" = 160000 ]; then
      rec=$(g ls-tree "$BASE_SHA" -- "$path" | awk '$1 == "160000" {print $3}')
      [ -n "$rec" ] && [ -e "$MAIN/$path/.git" ] || return 1
      [ "$rec" = "$new" ] || git -C "$MAIN/$path" merge-base --is-ancestor "$new" "$rec" 2>/dev/null || return 1
    elif [ "$src" = 160000 ]; then
      [ -z "$(g ls-tree "$BASE_SHA" -- "$path")" ] || return 1
    fi
  done < <(g diff --raw --no-abbrev --no-renames --ignore-submodules=none "$mb" "$BRANCH")
  mapfile -t paths < <(g diff --name-only --no-renames --ignore-submodules=all "$mb" "$BRANCH")
  [ ${#paths[@]} -gt 0 ] || return 0
  for c in $(g rev-list "$mb..$BASE_SHA"); do
    g diff --quiet --ignore-submodules=all "$c" "$BRANCH" -- "${paths[@]}" && return 0
  done
  return 1
}

# The branch: new; reset (delivered: cut again from the base); continue (its own work kept, and the base brought in
# when it moved: MERGE).
MERGE=no
if ! g show-ref -q --verify "refs/heads/$BRANCH"; then STATE=new
elif g merge-base --is-ancestor "$BRANCH" "$BASE_SHA"; then STATE=reset
elif g merge-base --is-ancestor "$BASE_SHA" "$BRANCH"; then STATE=continue
elif delivered; then STATE=reset
else STATE=continue MERGE=yes; fi

# subs DIR: the submodule paths DIR's .gitmodules lists, one per line.
subs() { [ -f "$1/.gitmodules" ] && git -C "$1" config -f .gitmodules --get-regexp '\.path$' 2>/dev/null | awk '{print $2}'; return 0; }

# The worktree: where git has the branch checked out, and what is at the path.
LIST=$(g worktree list --porcelain) || refuse "can't read git's worktree list"
AT=$(awk -v b="branch refs/heads/$BRANCH" '/^worktree /{w=substr($0,10)} $0==b{print w; exit}' <<<"$LIST")
LISTED=$(awk -v p="$WT" '/^worktree /{ if (substr($0,10) == p) { print "yes"; exit } }' <<<"$LIST")
[ -z "$AT" ] || [ "$AT" = "$WT" ] || refuse "$BRANCH is checked out at $AT: work there, or remove that worktree"
if [ -e "$WT" ]; then
  [ "$LISTED" = yes ] || refuse "$WT exists and isn't one of this repo's worktrees: move it away"
  # Uncommitted work: the root's files (a member's pointer at another commit isn't work: it is synced below), and each
  # member checked out in it (an earlier build's change inside a member), its own files.
  st=$(git -C "$WT" status --porcelain --ignore-submodules=all) || refuse "can't read $WT's status"
  [ -z "$st" ] || refuse "$WT holds uncommitted work: commit or remove it first"
  for m in $(subs "$WT"); do
    [ -e "$WT/$m/.git" ] || continue
    st=$(git -C "$WT/$m" status --porcelain) || refuse "can't read $WT/$m's status"
    [ -z "$st" ] || refuse "$WT/$m holds uncommitted work: commit or remove it first"
  done
  if [ "$STATE" = continue ]; then git -C "$WT" checkout -q "$BRANCH" || refuse "can't check out $BRANCH in $WT"
  else git -C "$WT" checkout -q -B "$BRANCH" "$BASE_SHA" || refuse "can't cut $BRANCH in $WT"; fi
else
  [ "$LISTED" != yes ] || refuse "git still lists a worktree at $WT, its folder gone: git worktree remove --force '$WT' (that entry only: a plain git worktree prune would drop other deleted worktrees' commits too), then run again"
  if [ "$STATE" = continue ]; then g worktree add -q "$WT" "$BRANCH" >/dev/null 2>&1 || refuse "can't add the worktree $WT on $BRANCH"
  else g worktree add -q -B "$BRANCH" "$WT" "$BASE_SHA" >/dev/null 2>&1 || refuse "can't add the worktree $WT"; fi
fi

# The base moved since the branch was cut, and the branch isn't delivered: bring the base in, so the worktree is the
# base plus the branch's own work. A conflict is left to a person: the merge is undone, the branch as it was.
if [ "$MERGE" = yes ]; then
  if ! git -C "$WT" -c submodule.recurse=false merge -q --no-edit -m "$BRANCH: bring $BASE in" "$BASE_SHA" >/dev/null 2>&1; then
    files=$(git -C "$WT" diff --name-only --diff-filter=U | paste -sd' ' -)
    git -C "$WT" merge --abort >/dev/null 2>&1
    refuse "$BRANCH conflicts with $BASE (${files:-unreadable}): merge it by hand in $WT (git merge $BASE), or delete the branch (git branch -D $BRANCH) to start again from the base"
  fi
fi

# Each member checked out in the worktree follows the pointer the root now records: new or reset, at that commit
# (detached: its stack/build branch, delivered, stays where it was); continue, fast-forwarded when the pointer moved on
# from it, and otherwise left (the branch's own member change).
for m in $(subs "$WT"); do
  [ -e "$WT/$m/.git" ] || continue
  rec=$(git -C "$WT" ls-tree HEAD -- "$m" | awk '$1 == "160000" {print $3}')
  [ -n "$rec" ] || continue
  head=$(git -C "$WT/$m" rev-parse HEAD 2>/dev/null)
  [ "$head" != "$rec" ] || continue
  git -C "$WT/$m" cat-file -e "$rec^{commit}" 2>/dev/null || git -C "$WT/$m" fetch -q origin >/dev/null 2>&1 || true
  if [ "$STATE" = continue ]; then
    ! git -C "$WT/$m" merge-base --is-ancestor "$head" "$rec" 2>/dev/null \
      || git -C "$WT/$m" merge -q --ff-only "$rec" >/dev/null 2>&1 || refuse "can't bring $m in $WT up to $rec"
  else
    git -C "$WT/$m" checkout -q --detach "$rec" >/dev/null 2>&1 || refuse "can't put $m in $WT at the commit the base records ($rec)"
  fi
done

DOC=absent; g cat-file -e "$BASE_SHA:stack.d/STACK.md" 2>/dev/null && DOC=present
STACK=$(g show "$BASE_SHA:stack" 2>/dev/null | sed -n 2p); [ -n "$STACK" ] || STACK=none
printf 'main=%s\nbase=%s\nbase_ref=%s\nbase_sha=%s\nahead=%s\nbranch=%s\nworktree=%s\nstate=%s\nmerged=%s\ncommits=%s\ndoc=%s\nstack=%s\n' \
  "$MAIN" "$BASE" "$(sed 's#^refs/heads/##; s#^refs/remotes/##' <<<"$REF")" "$(g rev-parse --short "$BASE_SHA")" "$AHEAD" "$BRANCH" "$WT" "$STATE" "$MERGE" \
  "$(git -C "$WT" rev-list --count "$BASE_SHA..HEAD")" "$DOC" "$STACK"
