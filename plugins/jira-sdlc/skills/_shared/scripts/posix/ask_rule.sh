#!/usr/bin/env bash
# ask_rule.sh — the "always ask" rule for the user's commands in a project's Claude Code settings (stories-spec.md §11,
# D16; JSW-91).
#
# Usage: bash ask_rule.sh write [<dir>]   add Bash(*user.sh*) to <dir>/.claude/settings.json's permissions.ask, once
#        bash ask_rule.sh check [<dir>]   is it there? One line: `<OK|WARN>\t<detail>` (statuscheck's user_ask row)
#   <dir> defaults to the project root (the outermost repository with a .jst/, as every script finds it).
#
# Why: user.sh (merge, land, relink, confirm-fixes, dismiss, override, release-hold) is the user's. No skill's
# allowed-tools pre-approves it, and this rule makes every call a permission request whatever else allows Bash: Claude
# Code documents ask rules as prompting in every mode, auto included (a prompt in a terminal, a card in the app, denied
# with nobody to ask). No hook (D16). The rule goes into the committed settings (.claude/settings.json), so every
# checkout of the project, and every worktree, has it.
#
# write: creates the file when there is none ({"permissions": {"ask": [rule]}}); adds the rule to permissions.ask when
# it isn't there, every other key kept as it is; does nothing when it is. A file that isn't a JSON object is never
# overwritten: exit 1, said. Prints `ask_rule=written|present <path>`.
# check: the rule in .claude/settings.json or .claude/settings.local.json → OK; missing, or a file that can't be read
# → WARN, saying why it matters; never FAIL (no skill needs it to run: it is the user's gate, see above).
#
# Exit 0 done (check: whatever it found); 1 write refused; 2 usage. Needs jq. win/ask_rule.ps1 is the twin.

set -u
RULE='Bash(*user.sh*)'
. "$(dirname "${BASH_SOURCE[0]}")/_jst_root.sh"

verb="${1:-}"
case "$verb" in write|check) ;; *) echo "ask_rule: usage: ask_rule.sh write|check [<dir>]" >&2; exit 2 ;; esac
dir="${2:-}"
[ -n "$dir" ] || dir=$(jst_root 2>/dev/null) || dir=""
[ -n "$dir" ] || { echo "ask_rule: not inside a project (no .jst/ found): name the directory" >&2; exit 2; }
command -v jq >/dev/null 2>&1 || {
  [ "$verb" = check ] && { printf 'WARN\tjq is missing, so .claude/settings.json can'"'"'t be read for the %s ask rule\n' "$RULE"; exit 0; }
  echo "ask_rule: jq is required: install it" >&2; exit 1; }

# has <file> — 0 the rule is in its permissions.ask, 1 not, 2 the file isn't a JSON object
has() {
  jq -e 'type == "object"' "$1" >/dev/null 2>&1 || return 2
  jq -e --arg r "$RULE" '(.permissions.ask // []) | (type == "array") and (index($r) != null)' "$1" >/dev/null 2>&1
}

if [ "$verb" = check ]; then
  bad=""
  for f in .claude/settings.json .claude/settings.local.json; do
    [ -f "$dir/$f" ] || continue
    has "$dir/$f"; rc=$?
    [ "$rc" -ne 0 ] || { printf 'OK\t%s in %s'"'"'s permissions.ask: every user.sh call (merge, land, the user'"'"'s story decisions) asks you first\n' "$RULE" "$f"; exit 0; }
    [ "$rc" -ne 2 ] || bad="$bad $f"
  done
  if [ -n "$bad" ]; then
    printf 'WARN\t%s isn'"'"'t a JSON object, so the %s ask rule can'"'"'t be read: fix it, then rerun jst-install\n' "${bad# }" "$RULE"
  else
    printf 'WARN\tno %s rule in .claude/settings.json'"'"'s permissions.ask: no skill pre-approves user.sh, but a broad Bash allow in your own settings would let a session run the user'"'"'s merge and land unasked; rerun jst-install to write it\n' "$RULE"
  fi
  exit 0
fi

f="$dir/.claude/settings.json"
if [ ! -f "$f" ]; then
  mkdir -p "$dir/.claude" || { echo "ask_rule: can't create $dir/.claude" >&2; exit 1; }
  jq -n --arg r "$RULE" '{permissions: {ask: [$r]}}' > "$f" || { echo "ask_rule: can't write $f" >&2; exit 1; }
  printf 'ask_rule=written %s\n' "$f"; exit 0
fi
has "$f"; rc=$?
case "$rc" in
  0) printf 'ask_rule=present %s\n' "$f"; exit 0 ;;
  2) echo "ask_rule: $f isn't a JSON object: left as it is (fix it, then run this again)" >&2; exit 1 ;;
esac
jq -e '(.permissions // {} | type == "object") and ((.permissions.ask // []) | type == "array")' "$f" >/dev/null 2>&1 \
  || { echo "ask_rule: $f's permissions.ask isn't a list: left as it is (fix it, then run this again)" >&2; exit 1; }
tmp="$f.ask_rule.$$"
jq --arg r "$RULE" '.permissions.ask = ((.permissions.ask // []) + [$r])' "$f" > "$tmp" && mv "$tmp" "$f" \
  || { rm -f "$tmp"; echo "ask_rule: can't write $f" >&2; exit 1; }
printf 'ask_rule=written %s\n' "$f"
