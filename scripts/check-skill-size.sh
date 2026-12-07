#!/usr/bin/env bash
# check-skill-size.sh — how big is each SKILL.md? Reports sizes only.
#
# Usage:
#   bash scripts/check-skill-size.sh [file ...]   # default: every SKILL.md
#
# Exit: 0 whatever the sizes; 2 for a usage error (a named file that does not
# exist, or no SKILL.md found).
#
# NO LIMIT FOR NOW (JSW-110). There used to be a 5,000-word target and a
# 6,500-word ceiling; the user lifted them on 2026-12-04: "I don't want to be
# tied to a specific amount of words. It's better we do it as we want, and
# later we will narrow it after it works as expected." So this script prints
# the numbers and judges nothing. It stays so the sizes remain visible for when
# a limit comes back.
#
# WHY WORDS AND NOT LINES. The old budget was "~500 lines". That number is not
# stable under reformatting: a file written in 400-character paragraphs and the
# same file wrapped at 76 columns differ by ~1.7x in line count while being the
# same text and costing the model the same context. jira-task-reviewer proved
# it — JST-230's rewrap commit alone took it 415 -> 714 lines while the word
# count moved by 5 (5,962 -> 5,967). Measuring by lines flagged a "regression"
# that was a line-break change, and had hidden a real increase for as long as
# the file was written in 758-character lines.
#
# Words are what wrapping does not change, so words are the number to watch.
# The line count is printed as context only.

set -u

if [ $# -gt 0 ]; then
  FILES="$*"
else
  FILES=$(git ls-files '*/SKILL.md' 'SKILL.md' 2>/dev/null)
  [ -n "$FILES" ] || FILES=$(find . -name SKILL.md -not -path './.git/*' | sort)
fi

[ -n "$FILES" ] || { echo "check-skill-size: no SKILL.md found." >&2; exit 2; }

printf '%-52s %7s %7s\n' "skill" "words" "lines"
printf '%-52s %7s %7s\n' "$(printf '%.52s' "----------------------------------------------------")" "-------" "-------"

rc=0
for f in $FILES; do
  [ -f "$f" ] || { echo "check-skill-size: no such file: $f" >&2; rc=2; continue; }
  w=$(wc -w < "$f" | tr -d ' ')
  l=$(wc -l < "$f" | tr -d ' ')
  printf '%-52s %7s %7s\n' "$f" "$w" "$l"
done

exit $rc
