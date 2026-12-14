#!/usr/bin/env bash
# gen-machine-tables.sh — stories-spec.md's state tables, generated from the machine's rules (JSW-103: one source).
#
# Between each pair of markers in skills/_shared/stories-spec.md
#   <!-- machine-table: <declaration> states|rules -->  …  <!-- /machine-table -->
# it writes the table of machine/rules/<declaration>.json: `states` (each state, what it means, the actions and who
# the rules that decide it give, its exit code) or `rules` (every list in order, each rule's condition and outcome).
# Never edit between the markers: change the rules, then run this.
#
# Usage:  bash scripts/gen-machine-tables.sh [--check]
# Exit 0 — written (or, with --check, already current). Exit 1 — --check found a stale table, or a marker names no
# declaration.

set -u
cd "$(dirname "$0")/.." || exit 1
SPEC=plugins/jira-sdlc/skills/_shared/stories-spec.md
RULES=plugins/jira-sdlc/skills/_shared/scripts/posix/machine/rules
CHECK=""; [ "${1:-}" = --check ] && CHECK=1

# table <declaration> <states|rules> — the markdown table, from the declaration
table() {
  jq -r --arg what "$2" '
    def code: "`\(.)`";
    def c: if type == "boolean" then (if . then "always" else "never" end)
           elif type == "string" then code
           elif has("all") then [.all[] | c] | join(" and ")
           elif has("any") then "(" + ([.any[] | c] | join(" or ")) + ")"
           elif has("not") then "not \(.not | c)"
           elif has("is") then "\(.layer | code) is \(.is | code)"
           elif has("action") then "\(.layer | code) acts \(.action | code)"
           else "\(.layer | code) passed to \(.via | code)" end;
    . as $d
    | if $what == "states" then
        "| State | Means | Next action, by whom | Exit |", "| -- | -- | -- | -- |",
        # each (action, who) pair once, in rule order: no action reads as another one, by whom
        ($d.states[] | .id as $s
         | ([$d.lists[].rules[] | select(.target == $s and (.action // "-") != "-")
             | .action as $a | ([$d.actions[] | select(.id == $a) | .also // empty] | first) as $also
            | "\(.action | code)" + (if (.who // "-") != "-" then " by \(.who)" else "" end) + (if $also then " (\($also))" else "" end)]
            | reduce .[] as $p ([]; if any(.[]; . == $p) then . else . + [$p] end)) as $acts
         | "| \($s | code) | \(.means) | \($acts | join(", ")) | \(.exit_code) |")
      else
        "| List | Rule | When | Then |", "| -- | -- | -- | -- |",
        ($d.lists[] as $l | $l.rules | to_entries[] | .key as $i | .value
         | "| \(if $i == 0 then "\($l.id | code)\(if $l.each then " (each of \($l.each))" else "" end)" else "" end) | \($i + 1). \(.id | code) | \(.when | c) | "
           + ([ (if .target then "→ \(.target | code)" else "as \(.use | code)" end),
                (if .action then "\(.action | code)" + (if (.who // "-") != "-" then " by \(.who)" else "" end) else empty end),
                (if .code then "code \(.code | code)" else empty end),
                (if .notice then "notice \(.notice | code)" else empty end)] | join(", ")) + " |"),
        (if ($d.annotations | length) > 0 then
           ($d.annotations[] | "| annotation | \(.id | code) | \(.when | c), unless \(.unless_state | map(code) | join(" or ")) | its reason adds `\(.append)` |")
         else empty end)
      end' "$RULES/$1.json"
}

out=$(mktemp); trap 'rm -f "$out"' EXIT
bad=""
{
  skip=""
  while IFS= read -r line; do
    case "$line" in
      '<!-- machine-table: '*' -->')
        printf '%s\n' "$line"
        set -- $(printf '%s' "$line" | sed 's/<!-- machine-table: \(.*\) -->/\1/')
        if [ -f "$RULES/$1.json" ] && { [ "${2:-}" = states ] || [ "${2:-}" = rules ]; }; then
          printf '\n'; table "$1" "$2"; printf '\n'
        else bad="$bad $line"; fi
        skip=1 ;;
      '<!-- /machine-table -->') printf '%s\n' "$line"; skip="" ;;
      *) [ -n "$skip" ] || printf '%s\n' "$line" ;;
    esac
  done < "$SPEC"
} > "$out"
[ -z "$bad" ] || { echo "gen-machine-tables: no such declaration or table:$bad" >&2; exit 1; }

if [ -n "$CHECK" ]; then
  if cmp -s "$out" "$SPEC"; then echo "gen-machine-tables: $SPEC is current"; exit 0; fi
  echo "gen-machine-tables: $SPEC's tables differ from the rules (run bash scripts/gen-machine-tables.sh):" >&2
  diff "$SPEC" "$out" | head -20 >&2; exit 1
fi
cp "$out" "$SPEC" && echo "gen-machine-tables: wrote $SPEC"
