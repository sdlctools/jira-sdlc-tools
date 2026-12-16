#!/usr/bin/env bash
# stack-survey.sh — /stack:survey's routine step in its worktree (stack contract 4, JSW-151), one literal call its
# allowed-tools pre-approve: one survey moves a repo whole.
#
#   stack-survey.sh move <W>   in the survey's worktree <W> (on stack/survey, never the main checkout), once the skill has
#                              written stack.d/stack.conf: refused unless it is valid (the stack plugin's reader). Then
#                              the files that read it, copied again unchanged from the plugin, so none is left reading
#                              STACK.md's old lines: a ./stack whose line 2 is `# stack-contract: 3` gets line 2
#                              `# stack-contract: 4`; a stack.d/main.sh present, the example's (the members' reader and
#                              the main checkout's verbs); a .github/release/release.sh present, the release templates
#                              (release.sh, cut-release.yml, release.yml, and release-all.yml when MEMBERS names any).
#                              An older marker (2 and before) is /stack:build's to regenerate: left alone, said so.
#
# Output, key=value lines: moved=<the files changed, space-separated, or nothing>, stack=4|3-moved|older|none|own (what
# ./stack's line 2 was: 4 already, 3 moved to 4, an older contract's left for /stack:build, no ./stack, or one without
# the marker), members=<MEMBERS, space-separated>. The skill commits the moved files with the document.
# Exit 0 done; 2 refused (the reason on stderr, and error=<reason>), nothing changed.

set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/_stack.sh"

usage() { sed -n '5,13p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
refuse() { printf 'stack-survey: %s\n' "$*" >&2; printf 'error=%s\n' "$*"; exit 2; }

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
EX="$(cd "$HERE/../examples/vite-spa/stack.d" && pwd -P)"
TPL="$(cd "$HERE/../release" && pwd -P)"

[ "${1:-}" = move ] && [ $# -eq 2 ] || usage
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

moved=()
# copy <from> <to (relative to W)>: the plugin's file, unchanged, only when it differs
copy() {
  cmp -s "$1" "$W/$2" && return 0
  mkdir -p "$W/$(dirname "$2")" && cp "$1" "$W/$2" && cmp -s "$1" "$W/$2" || refuse "can't copy $(basename "$1") into $2"
  moved+=("$2")
}

line2=""; [ -f "$W/stack" ] && line2=$(sed -n 2p "$W/stack")
case $line2 in
  "# stack-contract: 4") state=4 ;;
  "# stack-contract: 3")
    sed -i '2s/^# stack-contract: 3$/# stack-contract: 4/' "$W/stack" && [ "$(sed -n 2p "$W/stack")" = "# stack-contract: 4" ] \
      || refuse "can't set ./stack's marker to 4"
    moved+=(stack); state=3-moved ;;
  *) if [ ! -f "$W/stack" ]; then state=none
     elif [[ $line2 =~ ^\#\ ([a-z]+-)?stack-contract:\ [0-9]+$ ]]; then state=older
     else state=own; fi ;;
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
