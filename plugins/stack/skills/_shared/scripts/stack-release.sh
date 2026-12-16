#!/usr/bin/env bash
# stack-release.sh — /stack:release's routine steps in its worktree (JSW-143), each one literal call its allowed-tools
# pre-approve: the release workflows copied from the plugin's templates (skills/_shared/release/), never retyped.
#
#   stack-release.sh copy <W>                 the templates into <W>: .github/workflows/cut-release.yml and release.yml,
#                                             .github/release/release.sh (executable), and, when <W>/stack.d/STACK.md's
#                                             Members: line names members, .github/workflows/release-all.yml. First,
#                                             the document must record the branches (JSW-147): a `Branches: . …` line,
#                                             and one per member; refused, nothing copied, naming each one missing
#   stack-release.sh member <W> <member>...   each member's own pair and its own branches: current already at the
#                                             commit <W> records (the pair, and its stack.d/STACK.md's `Branches: .`
#                                             line the same as <W>'s record of it) → left alone; else the member put
#                                             in <W> on stack/release (as stack-build.sh member does for stack/build)
#                                             and cut-release.yml, release.yml and release.sh copied into it, for the
#                                             skill to commit there with its document
#
# <W> is the skill's worktree (stack-worktree.sh release's worktree=): a checkout of the project's root, on
# stack/release, never the main checkout.
#
# Output, key=value lines. copy: copied=<the files, space-separated>, release_all=yes|no and branches=<repo>:<base>:<production>
# per repo, space-separated (`.` first). member: one line per member, in order, member=<path>
# action=current|added|switched|kept (and, unless current, sha=<its HEAD now> and doc=same|absent|unrecorded|differs: its
# own stack.d/STACK.md at that commit, against <W>'s record of its branches; the skill writes or fixes it unless same).
# Exit 0 done; 2 refused (the reason on stderr, and error=<reason>): nothing of that member done, the ones before it are.

set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/_stack.sh"

usage() { sed -n '5,17p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
refuse() { printf 'stack-release: %s\n' "$*" >&2; printf 'error=%s\n' "$*"; exit 2; }

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
TPL="$(cd "$HERE/../release" && pwd -P)"
PAIR="workflows/cut-release.yml workflows/release.yml release/release.sh"

VERB=${1:-}; W=${2:-}
case $VERB in copy) [ $# -eq 2 ] || usage ;; member) [ $# -ge 3 ] || usage ;; *) usage ;; esac
shift 2

[ -d "$W" ] || refuse "no folder $W"
W=$(cd "$W" && pwd -P)
[ "$(git -C "$W" rev-parse --show-toplevel 2>/dev/null)" = "$W" ] || refuse "$W isn't the root of a checkout"
MAIN=$(main_worktree "$W")
[ -n "$MAIN" ] && [ -d "$MAIN" ] || refuse "can't find the main checkout of $W"
MAIN=$(cd "$MAIN" && pwd -P)
[ "$MAIN" != "$W" ] || refuse "$W is the main checkout: give the skill's worktree (stack-worktree.sh release's worktree=)"
[ "$(git -C "$W" branch --show-current)" = stack/release ] || refuse "$W isn't on stack/release"

# put <dir> <files…>: each template file into <dir>/.github/<file>, unchanged
put() {
  local dir=$1 f; shift
  for f in "$@"; do
    mkdir -p "$dir/.github/$(dirname "$f")" || refuse "can't make $dir/.github/$(dirname "$f")"
    cp "$TPL/$(basename "$f")" "$dir/.github/$f" && cmp -s "$TPL/$(basename "$f")" "$dir/.github/$f" \
      || refuse "can't copy $(basename "$f") into $dir/.github/$f"
  done
  [ ! -f "$dir/.github/release/release.sh" ] || chmod +x "$dir/.github/release/release.sh" || refuse "can't chmod +x $dir/.github/release/release.sh"
}

if [ "$VERB" = copy ]; then
  doc="$W/stack.d/STACK.md"
  [ -f "$doc" ] || refuse "no stack.d/STACK.md in $W: run /stack:survey first"
  members=$(sed -n 's/^Members: *//p' "$doc" | head -1)
  [ -n "$members" ] || refuse "stack.d/STACK.md has no Members: line"
  # The branches (JSW-147): the repo's own and each member's, which the copied release.sh reads. Every one missing named.
  branches="" missing=""
  for r in . $([ "$members" = none ] || echo "$members"); do
    if bm=$(stack_branches_of "$r" < "$doc" 2>&1); then branches+=" $r:${bm/ /:}"
    else missing+="; ${bm#stack: }"; fi
  done
  [ -z "$missing" ] || refuse "write the Branches section first: ${missing#; }"
  files=$PAIR all=no
  if [ "$members" != none ]; then files+=" workflows/release-all.yml"; all=yes; fi
  # shellcheck disable=SC2086 # the files, one word each
  put "$W" $files
  printf 'copied=%s\nrelease_all=%s\nbranches=%s\n' "$(printf '.github/%s ' $files | sed 's/ $//')" "$all" "${branches# }"
  exit 0
fi

# current <m> <rec>: the member's commit <rec> holds the templates' pair already
current() {
  local f
  for f in $PAIR; do
    git -C "$MAIN/$1" show "$2:.github/$f" 2>/dev/null | cmp -s - "$TPL/$(basename "$f")" || return 1
  done
}

# own_doc <m> <rec> <base production>: the member's own stack.d/STACK.md at <rec> against <W>'s record of its branches
own_doc() {
  local text got
  text=$(git -C "$MAIN/$1" show "$2:stack.d/STACK.md" 2>/dev/null) || { echo absent; return; }
  got=$(printf '%s\n' "$text" | stack_branches_of . 2>/dev/null) || { echo unrecorded; return; }
  if [ "$got" = "$3" ]; then echo same; else echo differs; fi
}

for m in "$@"; do
  m=${m%/}
  rec=$(git -C "$W" ls-tree HEAD -- "$m" | awk '$1 == "160000" {print $3}')
  [ -n "$rec" ] || refuse "$m: $W's HEAD records no submodule there"
  [ -f "$W/stack.d/STACK.md" ] || refuse "no stack.d/STACK.md in $W: run /stack:survey first"
  want=$(stack_branches_of "$m" < "$W/stack.d/STACK.md" 2>&1) || refuse "${want#stack: }: write it first"
  [ "$(git -C "$MAIN/$m" rev-parse --show-toplevel 2>/dev/null)" = "$MAIN/$m" ] \
    || refuse "$m isn't checked out in the main checkout ($MAIN/$m)"
  git -C "$MAIN/$m" cat-file -e "$rec^{commit}" 2>/dev/null || git -C "$MAIN/$m" fetch -q origin >/dev/null 2>&1
  doc=$(own_doc "$m" "$rec" "$want")
  if [ "$doc" = same ] && current "$m" "$rec"; then printf 'member=%s action=current\n' "$m"; continue; fi
  row=$(STACK_MEMBER_BRANCH=stack/release bash "$HERE/stack-build.sh" member "$W" "$m" 2>/dev/null)
  case $row in
    member=*) ;;
    *) refuse "${row#error=}" ;;
  esac
  # shellcheck disable=SC2086 # the pair, one word each
  put "$W/$m" $PAIR
  printf '%s doc=%s\n' "$row" "$doc"
done
exit 0
