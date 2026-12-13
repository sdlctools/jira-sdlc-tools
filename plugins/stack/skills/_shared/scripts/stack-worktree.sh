#!/usr/bin/env bash
# stack-worktree.sh — the local branch and worktree a stack skill writes in: stack/survey or stack/build, cut from the
# base, in its own worktree, so the main checkout's files are never touched. Nothing is pushed: the branch is local,
# and the host (or the person) delivers it.
#
#   stack-worktree.sh <survey|build> [--base <branch>] [--dir <worktrees folder>] [--create-dir]
#
# Run from the project: its main checkout or any checkout of it (with member repos, the workspace, never a member).
#
#   the base      --base, else STACK_BASE, else the branch the main checkout is on. Read where it is newest: origin's
#                 copy when the local branch is behind it or missing, the local branch when it is ahead (its commits
#                 come along: ahead= counts them) or there is no origin; the two diverged → refused
#   the folder    --dir, else STACK_WORKTREES_DIR, else <main checkout>-worktrees (relative: to the main checkout).
#                 Missing → exit 3 with missing=<dir>, unless --create-dir
#   the branch    stack/<kind>. Missing → cut from the base (state=new). Present with commits the base lacks → kept, a
#                 run continues on it (state=continue). Present and already in the base (it was delivered) → cut again
#                 from the base (state=reset)
#   the worktree  <folder>/worktree-stack-<kind>, on the branch. One already there must be that branch's and clean
#
# Output, key=value lines: main=, base=, base_ref= (what the branch was cut from), base_sha=, ahead=, branch=,
# worktree=, state=, commits= (the branch's commits the base lacks), doc=present|absent (stack.d/STACK.md at the
# base), stack= (line 2 of ./stack at the base, or none).
#
# Exit 0 ready; 2 refused, touching nothing (the reason on stderr, and error=<reason>); 3 the folder is missing.

set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/_stack.sh"

usage() { sed -n '2,7p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
refuse() { printf 'stack-worktree: %s\n' "$*" >&2; printf 'error=%s\n' "$*"; exit 2; }

KIND=${1:-}; shift || true
case $KIND in survey | build) ;; *) usage ;; esac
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

# The branch.
if g show-ref -q --verify "refs/heads/$BRANCH"; then
  if g merge-base --is-ancestor "$BRANCH" "$BASE_SHA"; then STATE=reset; else STATE=continue; fi
else
  STATE=new
fi

# The worktree: where git has the branch checked out, and what is at the path.
LIST=$(g worktree list --porcelain) || refuse "can't read git's worktree list"
AT=$(awk -v b="branch refs/heads/$BRANCH" '/^worktree /{w=substr($0,10)} $0==b{print w; exit}' <<<"$LIST")
LISTED=$(awk -v p="$WT" '/^worktree /{ if (substr($0,10) == p) { print "yes"; exit } }' <<<"$LIST")
[ -z "$AT" ] || [ "$AT" = "$WT" ] || refuse "$BRANCH is checked out at $AT: work there, or remove that worktree"
if [ -e "$WT" ]; then
  [ "$LISTED" = yes ] || refuse "$WT exists and isn't one of this repo's worktrees: move it away"
  [ -z "$(git -C "$WT" status --porcelain 2>/dev/null)" ] || refuse "$WT holds uncommitted work: commit or remove it first"
  if [ "$STATE" = continue ]; then git -C "$WT" checkout -q "$BRANCH" || refuse "can't check out $BRANCH in $WT"
  else git -C "$WT" checkout -q -B "$BRANCH" "$BASE_SHA" || refuse "can't cut $BRANCH in $WT"; fi
else
  [ "$LISTED" != yes ] || refuse "git still lists a worktree at $WT, its folder gone: git worktree prune, then run again"
  if [ "$STATE" = continue ]; then g worktree add -q "$WT" "$BRANCH" >/dev/null 2>&1 || refuse "can't add the worktree $WT on $BRANCH"
  else g worktree add -q -B "$BRANCH" "$WT" "$BASE_SHA" >/dev/null 2>&1 || refuse "can't add the worktree $WT"; fi
fi

DOC=absent; g cat-file -e "$BASE_SHA:stack.d/STACK.md" 2>/dev/null && DOC=present
STACK=$(g show "$BASE_SHA:stack" 2>/dev/null | sed -n 2p); [ -n "$STACK" ] || STACK=none
printf 'main=%s\nbase=%s\nbase_ref=%s\nbase_sha=%s\nahead=%s\nbranch=%s\nworktree=%s\nstate=%s\ncommits=%s\ndoc=%s\nstack=%s\n' \
  "$MAIN" "$BASE" "$(sed 's#^refs/heads/##; s#^refs/remotes/##' <<<"$REF")" "$(g rev-parse --short "$BASE_SHA")" "$AHEAD" "$BRANCH" "$WT" "$STATE" \
  "$(git -C "$WT" rev-list --count "$BASE_SHA..HEAD")" "$DOC" "$STACK"
