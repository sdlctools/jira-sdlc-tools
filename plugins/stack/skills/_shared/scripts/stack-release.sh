#!/usr/bin/env bash
# stack-release.sh — /stack:release's routine steps in its worktree (JSW-143), each one literal call its allowed-tools
# pre-approve: the release workflows copied from the plugin's templates (skills/_shared/release/), never retyped.
#
#   stack-release.sh copy <W>                 the templates into <W>: .github/workflows/cut-release.yml and release.yml,
#                                             .github/release/release.sh (executable), and, when <W>/stack.d/STACK.md's
#                                             Members: line names members, .github/workflows/release-all.yml. First,
#                                             the document must record its own branches (JSW-147: its `Branches: .`
#                                             line; each repo's document records only its own): refused, nothing copied
#   stack-release.sh member <W> <member>...   each member's own pair and its own branches: current already at the
#                                             commit <W> records (the pair, and a `Branches: .` line in the member's
#                                             own stack.d/STACK.md) → left alone; else the member put in <W> on
#                                             stack/release (as stack-build.sh member does for stack/build) and
#                                             cut-release.yml, release.yml and release.sh copied into it, for the skill
#                                             to commit there with its document (written when it records no branches)
#
# <W> is the skill's worktree (stack-worktree.sh release's worktree=): a checkout of the project's root, on
# stack/release, never the main checkout.
#
# Output, key=value lines. copy: copied=<the files, space-separated>, release_all=yes|no, base=<branch> and
# production=<branch> (as the copied release.sh reads them). member: one line per member, in order, member=<path>
# action=current|added|switched|kept (and sha=<its HEAD now> unless current).
# Exit 0 done; 2 refused (the reason on stderr, and error=<reason>): nothing of that member done, the ones before it are.

set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/_stack.sh"

usage() { sed -n '5,15p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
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
  # The branches (JSW-147): the repo's own, which the copied release.sh reads. A member's are its own document's.
  bm=$(stack_branches_of < "$doc" 2>&1) || refuse "write the Branches section first: ${bm#stack: }"
  files=$PAIR all=no
  if [ "$members" != none ]; then files+=" workflows/release-all.yml"; all=yes; fi
  # shellcheck disable=SC2086 # the files, one word each
  put "$W" $files
  printf 'copied=%s\nrelease_all=%s\nbase=%s\nproduction=%s\n' "$(printf '.github/%s ' $files | sed 's/ $//')" "$all" "${bm% *}" "${bm#* }"
  exit 0
fi

# current <m> <rec>: the member's commit <rec> holds the templates' pair already
current() {
  local f
  for f in $PAIR; do
    git -C "$MAIN/$1" show "$2:.github/$f" 2>/dev/null | cmp -s - "$TPL/$(basename "$f")" || return 1
  done
}

# own_branches <m> <rec>: the member's own stack.d/STACK.md at <rec> records its branches
own_branches() { git -C "$MAIN/$1" show "$2:stack.d/STACK.md" 2>/dev/null | stack_branches_of >/dev/null 2>&1; }

for m in "$@"; do
  m=${m%/}
  rec=$(git -C "$W" ls-tree HEAD -- "$m" | awk '$1 == "160000" {print $3}')
  [ -n "$rec" ] || refuse "$m: $W's HEAD records no submodule there"
  [ "$(git -C "$MAIN/$m" rev-parse --show-toplevel 2>/dev/null)" = "$MAIN/$m" ] \
    || refuse "$m isn't checked out in the main checkout ($MAIN/$m)"
  git -C "$MAIN/$m" cat-file -e "$rec^{commit}" 2>/dev/null || git -C "$MAIN/$m" fetch -q origin >/dev/null 2>&1
  if current "$m" "$rec" && own_branches "$m" "$rec"; then printf 'member=%s action=current\n' "$m"; continue; fi
  row=$(STACK_MEMBER_BRANCH=stack/release bash "$HERE/stack-build.sh" member "$W" "$m" 2>/dev/null)
  case $row in
    member=*) ;;
    *) refuse "${row#error=}" ;;
  esac
  # shellcheck disable=SC2086 # the pair, one word each
  put "$W/$m" $PAIR
  printf '%s\n' "$row"
done
exit 0
