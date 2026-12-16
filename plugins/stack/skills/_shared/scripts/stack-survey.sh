#!/usr/bin/env bash
# stack-survey.sh — /stack:survey's routine steps in its worktree (stack contract 4, JSW-151), each one literal call its
# allowed-tools pre-approve: one survey moves a repo whole, and a workspace's gives each member its own record (JSW-152).
#
#   stack-survey.sh move <W>     in the survey's worktree <W> (on stack/survey, never the main checkout), once the skill
#                                has written stack.d/stack.conf: refused unless it is valid (the stack plugin's reader).
#                                Then the files that read it, copied again unchanged from the plugin, so none is left
#                                reading STACK.md's old lines: a ./stack whose line 2 is `# stack-contract: 3` gets line 2
#                                `# stack-contract: 4`; a stack.d/main.sh present, the example's (the members' reader and
#                                the main checkout's verbs); a .github/release/release.sh present, the release templates
#                                (release.sh, cut-release.yml, release.yml, and release-all.yml when MEMBERS names any).
#                                An older marker (2 and before) is /stack:build's to regenerate: left alone, said so.
#                                <W> may be a member's checkout in the survey's worktree (<W>/<member>, on stack/survey).
#   stack-survey.sh member <W>   each member of <W>/stack.d/stack.conf's MEMBERS (refused unless valid), in order: a valid
#                                stack.d/stack.conf of its own at the commit <W> records → left alone (current); else the
#                                member put in <W> on stack/survey (as stack-build.sh member does for stack/build), for
#                                the skill to write its stack.conf there and commit it, then `git -C <W> add <member>`.
#
# Output, key=value lines. move: moved=<the files changed, space-separated, or nothing>, stack=4|3-moved|older|none|own
# (what ./stack's line 2 was: 4 already, 3 moved to 4, an older contract's left for /stack:build, no ./stack, or one
# without the marker), members=<MEMBERS, space-separated>; the skill commits the moved files with the document. member:
# one line per member, member=<path> action=current, or member=<path> action=added|switched|kept sha=<its HEAD now>
# doc=present|absent (its stack.d/STACK.md) stack=4|3|older|none|own (its own ./stack's line 2, as move reads it).
# Exit 0 done; 2 refused (the reason on stderr, and error=<reason>): nothing changed (member: nothing of that member done,
# the ones before it are).

set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/_stack.sh"

usage() { sed -n '5,18p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
refuse() { printf 'stack-survey: %s\n' "$*" >&2; printf 'error=%s\n' "$*"; exit 2; }

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
EX="$(cd "$HERE/../examples/vite-spa/stack.d" && pwd -P)"
TPL="$(cd "$HERE/../release" && pwd -P)"

VERB=${1:-}
case $VERB in move|member) [ $# -eq 2 ] || usage ;; *) usage ;; esac
W=$2
[ -d "$W" ] || refuse "no folder $W"
W=$(cd "$W" && pwd -P)
[ "$(git -C "$W" rev-parse --show-toplevel 2>/dev/null)" = "$W" ] || refuse "$W isn't the root of a checkout"
MAIN=$(main_worktree "$W")
[ -n "$MAIN" ] && [ -d "$MAIN" ] && MAIN=$(cd "$MAIN" && pwd -P)
[ "$MAIN" != "$W" ] || refuse "$W is the main checkout: give the survey's worktree (stack-worktree.sh survey's worktree=)"
[ "$(git -C "$W" branch --show-current)" = stack/survey ] || refuse "$W isn't on stack/survey"
stackconf_read "$W/stack.d/stack.conf" stack.d/stack.conf || refuse "write stack.d/stack.conf first: $SC_ERR"
MEMBERS=$SC_MEMBERS

# stack_state <dir>: what <dir>/stack's line 2 says (4, 3, an older contract's, no ./stack, one without the marker)
stack_state() {
  local l2=""
  [ -f "$1/stack" ] || { echo none; return; }
  l2=$(sed -n 2p "$1/stack")
  case $l2 in
    "# stack-contract: 4") echo 4 ;;
    "# stack-contract: 3") echo 3 ;;
    *) if [[ $l2 =~ ^\#\ ([a-z]+-)?stack-contract:\ [0-9]+$ ]]; then echo older; else echo own; fi ;;
  esac
}

if [ "$VERB" = member ]; then
  [ -d "$MAIN" ] || refuse "can't find the main checkout of $W"
  for m in $MEMBERS; do
    m=${m%/}
    rec=$(git -C "$W" ls-tree HEAD -- "$m" | awk '$1 == "160000" {print $3}')
    [ -n "$rec" ] || refuse "$m: $W's HEAD records no submodule there (stack.d/stack.conf's MEMBERS names it)"
    [ "$(git -C "$MAIN/$m" rev-parse --show-toplevel 2>/dev/null)" = "$MAIN/$m" ] \
      || refuse "$m isn't checked out in the main checkout ($MAIN/$m)"
    git -C "$MAIN/$m" cat-file -e "$rec^{commit}" 2>/dev/null || git -C "$MAIN/$m" fetch -q origin >/dev/null 2>&1
    if stack_values_at "$MAIN/$m" "$rec" "$m/stack.d/stack.conf"; then printf 'member=%s action=current\n' "$m"; continue; fi
    row=$(STACK_MEMBER_BRANCH=stack/survey bash "$HERE/stack-build.sh" member "$W" "$m" 2>/dev/null)
    case $row in
      member=*) ;;
      *) refuse "${row#error=}" ;;
    esac
    doc=absent; [ ! -f "$W/$m/stack.d/STACK.md" ] || doc=present
    printf '%s doc=%s stack=%s\n' "$row" "$doc" "$(stack_state "$W/$m")"
  done
  exit 0
fi

moved=()
# copy <from> <to (relative to W)>: the plugin's file, unchanged, only when it differs
copy() {
  cmp -s "$1" "$W/$2" && return 0
  mkdir -p "$W/$(dirname "$2")" && cp "$1" "$W/$2" && cmp -s "$1" "$W/$2" || refuse "can't copy $(basename "$1") into $2"
  moved+=("$2")
}

case $(stack_state "$W") in
  4) state=4 ;;
  3)
    sed -i '2s/^# stack-contract: 3$/# stack-contract: 4/' "$W/stack" && [ "$(sed -n 2p "$W/stack")" = "# stack-contract: 4" ] \
      || refuse "can't set ./stack's marker to 4"
    moved+=(stack); state=3-moved ;;
  *) state=$(stack_state "$W") ;;
esac
[ ! -f "$W/stack.d/main.sh" ] || copy "$EX/main.sh" stack.d/main.sh
if [ -f "$W/.github/release/release.sh" ]; then
  copy "$TPL/release.sh" .github/release/release.sh
  chmod +x "$W/.github/release/release.sh" || refuse "can't chmod +x .github/release/release.sh"
  copy "$TPL/cut-release.yml" .github/workflows/cut-release.yml
  copy "$TPL/release.yml" .github/workflows/release.yml
  [ -z "$MEMBERS" ] || copy "$TPL/release-all.yml" .github/workflows/release-all.yml
fi
printf 'moved=%s\nstack=%s\nmembers=%s\n' "${moved[*]:-}" "$state" "$MEMBERS"
exit 0
