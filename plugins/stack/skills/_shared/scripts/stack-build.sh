#!/usr/bin/env bash
# stack-build.sh — /stack:build's routine steps in its worktree, each one literal call its allowed-tools pre-approve
# (JSW-137): written out by hand they set a variable, loop or substitute a command, which Claude Code never
# pre-approves, so every build stopped on a permission prompt for them.
#
#   stack-build.sh copy <W>                 the example's stack.d/lib.sh and stack.d/main.sh into <W>/stack.d/, unchanged
#   stack-build.sh member <W> <member>...   each member in <W> on stack/build, to change it there
#
# <W> is the build's worktree (stack-worktree.sh build's worktree=): a checkout of the project's root, on stack/build,
# never the main checkout. A member is a path <W>'s HEAD records a submodule commit at.
#
#   member, not checked out in <W> yet   a worktree of the main checkout's member, on stack/build at the commit <W>'s
#                                        root records (git worktree add -B; the empty folder git left is removed first).
#                                        Refused when the member's stack/build holds commits that neither that commit
#                                        nor its origin has (an earlier build's, never delivered: kept, not reset)
#   member, checked out in <W> already   an earlier run's (stack-worktree.sh put it at the recorded commit, or kept its
#                                        stack/build when continuing): on stack/build, kept; detached, stack/build is
#                                        made where it is (git switch -C), refused as above when that would drop its
#                                        commits (a member commit the root never recorded, then the worktree reset).
#                                        On another branch, or a checkout that isn't a worktree of the main
#                                        checkout's member (git submodule update in <W>): refused
#
# STACK_MEMBER_BRANCH names another skill's branch for member (stack-release.sh member: stack/release, JSW-143); <W> is
# then that skill's worktree, on it. Unset: stack/build.
#
# Output, key=value lines. copy: copied=stack.d/lib.sh stack.d/main.sh. member: one line per member, in order,
# member=<path> action=added|switched|kept sha=<its HEAD now>.
# Exit 0 done; 2 refused (the reason on stderr, and error=<reason>): nothing of that member done, the ones before it are.

set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/_stack.sh"
B=${STACK_MEMBER_BRANCH:-stack/build}

usage() { sed -n '6,7p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
refuse() { printf 'stack-build: %s\n' "$*" >&2; printf 'error=%s\n' "$*"; exit 2; }

VERB=${1:-}; W=${2:-}
case $VERB in copy) [ $# -eq 2 ] || usage ;; member) [ $# -ge 3 ] || usage ;; *) usage ;; esac
shift 2

[ -d "$W" ] || refuse "no folder $W"
W=$(cd "$W" && pwd -P)
[ "$(git -C "$W" rev-parse --show-toplevel 2>/dev/null)" = "$W" ] || refuse "$W isn't the root of a checkout"
MAIN=$(main_worktree "$W")
[ -n "$MAIN" ] && [ -d "$MAIN" ] || refuse "can't find the main checkout of $W"
MAIN=$(cd "$MAIN" && pwd -P)
[ "$MAIN" != "$W" ] || refuse "$W is the main checkout: give the build's worktree (stack-worktree.sh build's worktree=)"
[ "$(git -C "$W" branch --show-current)" = "$B" ] || refuse "$W isn't on $B"

if [ "$VERB" = copy ]; then
  EX="$(cd "$(dirname "${BASH_SOURCE[0]}")/../examples/vite-spa/stack.d" && pwd -P)"
  mkdir -p "$W/stack.d" || refuse "can't make $W/stack.d"
  for f in lib.sh main.sh; do
    cp "$EX/$f" "$W/stack.d/$f" && cmp -s "$EX/$f" "$W/stack.d/$f" || refuse "can't copy $f into $W/stack.d"
  done
  printf 'copied=stack.d/lib.sh stack.d/main.sh\n'
  exit 0
fi

# common <dir> — the git common dir of the repo <dir> is a checkout of (its worktrees share it).
common() { git -C "$1" rev-parse --path-format=absolute --git-common-dir 2>/dev/null; }

# keep <m> <dir> <target> — refuse when moving the member's stack/build to <target> would leave commits on no ref:
# its stack/build holds commits neither <target> nor its origin has (an earlier build's, never delivered: kept, not
# reset). <dir> is any checkout of the member's repo (they share its branches).
keep() {
  local old
  old=$(git -C "$2" rev-parse -q --verify "refs/heads/$B^{commit}")
  if [ -n "$old" ] && ! git -C "$2" merge-base --is-ancestor "$old" "$3" 2>/dev/null \
     && [ -z "$(git -C "$2" for-each-ref --contains "$old" refs/remotes/origin 2>/dev/null)" ]; then
    refuse "$1: its $B ($old) holds commits neither $3 nor its origin has: deliver or delete it first (git -C $MAIN/$1 branch -D $B)"
  fi
}

for m in "$@"; do
  m=${m%/}
  rec=$(git -C "$W" ls-tree HEAD -- "$m" | awk '$1 == "160000" {print $3}')
  [ -n "$rec" ] || refuse "$m: $W's HEAD records no submodule there"
  [ "$(git -C "$MAIN/$m" rev-parse --show-toplevel 2>/dev/null)" = "$MAIN/$m" ] \
    || refuse "$m isn't checked out in the main checkout ($MAIN/$m): nothing to make its worktree from"
  mc=$(common "$MAIN/$m") || refuse "$m: can't read $MAIN/$m's git dir"
  if [ -e "$W/$m/.git" ]; then
    [ "$(common "$W/$m")" = "$mc" ] \
      || refuse "$W/$m isn't a worktree of $MAIN/$m's repo (a git submodule update in $W?): remove it, then run again"
    cur=$(git -C "$W/$m" branch --show-current)
    case $cur in
      "$B") action=kept ;;
      "") head=$(git -C "$W/$m" rev-parse -q --verify "HEAD^{commit}") || refuse "$m: can't read $W/$m's HEAD"
          keep "$m" "$W/$m" "$head"
          git -C "$W/$m" switch -q -C "$B" >/dev/null 2>&1 || refuse "$m: can't make $B in $W/$m (checked out elsewhere?)"
          action=switched ;;
      *) refuse "$W/$m is on $cur, not $B: switch it back, or remove it" ;;
    esac
  else
    if [ -d "$W/$m" ]; then
      rmdir "$W/$m" 2>/dev/null || refuse "$W/$m isn't empty and isn't a checkout: move it away"
    fi
    git -C "$MAIN/$m" cat-file -e "$rec^{commit}" 2>/dev/null || git -C "$MAIN/$m" fetch -q origin >/dev/null 2>&1
    git -C "$MAIN/$m" cat-file -e "$rec^{commit}" 2>/dev/null || refuse "$m: $rec, which $W records, isn't in $MAIN/$m's repo or its origin"
    keep "$m" "$MAIN/$m" "$rec"
    git -C "$MAIN/$m" worktree add -q -B "$B" "$W/$m" "$rec" >/dev/null 2>&1 \
      || refuse "$m: can't add its worktree at $W/$m on $B ($B checked out elsewhere?)"
    action=added
  fi
  printf 'member=%s action=%s sha=%s\n' "$m" "$action" "$(git -C "$W/$m" rev-parse HEAD)"
done
exit 0
