#!/usr/bin/env bash
# stack-conf-cases.sh — the stack plugin's stack.conf cases (plugins/stack/skills/_shared/contracts/stack-conf.txt,
# stack contract 4) through one copy of the bash reader, the `stackconf_read` block, as a check prints them.
#
#   bash scripts/lib/stack-conf-cases.sh <file holding the block>      the cases through that file's block
#   bash scripts/lib/stack-conf-cases.sh --same <file> <file>…          each file's block byte-identical to the first's
#   bash scripts/lib/stack-conf-cases.sh --cases                        the cases' names, one per line
#   bash scripts/lib/stack-conf-cases.sh --body <case>                  a case's body (its stack.conf)
#   bash scripts/lib/stack-conf-cases.sh --want <case>                  what every reader reads from it (the === line)
#
# Output (the cases, --same): one line per check, `ok <what>` or `FAIL <what>: <why>`. The block alone is sourced (cut
# out of the file between its first line and its end line), under set -eu, so a copy that needs anything else fails.
# Exit 0 every check passed; 1 one failed; 2 usage.
set -u
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
CASES="$HERE/plugins/stack/skills/_shared/contracts/stack-conf.txt"
FIRST='# --- stack.d/stack.conf (stack contract 4) '
LAST='# --- end of the stack.conf block '

block_of() { awk -v f="$FIRST" -v l="$LAST" 'index($0, f) == 1 {on = 1} on {print} on && index($0, l) == 1 {exit}' "$1"; }
cases() { sed -n 's/^=== \([^ ]*\).*/\1/p' "$CASES"; }
body() {   # the case's lines, without its trailing blank ones
  awk -v c="$1" '/^=== /{on = ($2 == c); next} on' "$CASES" \
    | awk '{a[NR] = $0} END {n = NR; while (n > 0 && a[n] ~ /^[[:space:]]*$/) n--; for (i = 1; i <= n; i++) print a[i]}'
}
want() { sed -n "s/^=== $1 \(.*\)$/\1/p" "$CASES"; }

case ${1:-} in
  --cases) cases; exit 0 ;;
  --body) [ $# -eq 2 ] || exit 2; body "$2"; exit 0 ;;
  --want) [ $# -eq 2 ] || exit 2; want "$2"; exit 0 ;;
  --same)
    shift; [ $# -ge 2 ] || exit 2
    ref=$(block_of "$1"); fails=0
    [ -n "$ref" ] || { echo "FAIL stack.conf block: none in $1"; exit 1; }
    for f in "${@:2}"; do
      if [ "$(block_of "$f")" = "$ref" ]; then echo "ok stack.conf block: $f's is byte-identical to $1's"
      else echo "FAIL stack.conf block: $f's differs from $1's (copy it again: one block, every copy)"; fails=1; fi
    done
    exit $fails ;;
  ''|-*) sed -n '2,13p' "$0" >&2; exit 2 ;;
esac

FILE=$1
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
block_of "$FILE" > "$T/block.sh"
[ -s "$T/block.sh" ] || { echo "FAIL stack-conf: no stackconf_read block in $FILE"; exit 1; }
# shellcheck disable=SC2016 # the runner's own variables
run() {   # run <stack.conf> → the canonical line every reader prints, or reads=invalid; SC_ERR on stderr
  bash -c 'set -eu; . "$1"; canon() { local s=${1// /,}; printf "%s" "${s:-none}"; }
    if stackconf_read "$2" stack.d/stack.conf; then
      printf "members=%s base=%s production=%s bump=%s release=%s\n" "$(canon "$SC_MEMBERS")" "$SC_BASE" "$SC_PROD" "$SC_BUMP" "$(canon "$SC_RELEASE")"
    else printf "reads=invalid\n"; printf "%s\n" "$SC_ERR" >&2; fi' _ "$T/block.sh" "$1"
}
fails=0
for c in $(cases); do
  body "$c" > "$T/stack.conf"
  got=$(run "$T/stack.conf" 2>"$T/err"); w=$(want "$c")
  if [ "$got" = "$w" ]; then echo "ok stack-conf/$c: $w"
  else echo "FAIL stack-conf/$c: read as '$got', not '$w' ($(cat "$T/err"))"; fails=1; fi
done
rm -f "$T/stack.conf"
run "$T/stack.conf" >/dev/null 2>"$T/err"
if grep -q '/stack:survey' "$T/err"; then echo "ok stack-conf: no stack.d/stack.conf is refused, naming /stack:survey"
else echo "FAIL stack-conf: no stack.d/stack.conf read as '$(cat "$T/err")'"; fails=1; fi
exit $fails
