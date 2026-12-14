#!/usr/bin/env bash
# stack-hooks.sh — a host's per-checkout hook files (jira-sdlc's .jst/bootstrap.sh and .jst/teardown.sh), which the
# host stops calling once the project's ./stack is stack contract 3's: the host names them in STACK_HOST_HOOKS
# (space-separated paths, relative to the project root), the survey records them, the build deletes them.
#
#   stack-hooks.sh line [--hooks "<paths>"] [<dir>]
#       → stack.d/STACK.md's line for them, printed for the survey to write as it is:
#         "Host hooks: delete <path> …" (the STACK_HOST_HOOKS files <dir>'s HEAD tracks), or "Host hooks: keep"
#         (STACK_HOST_HOOKS unset, or none of its files there: the build leaves the project's files as they are)
#   stack-hooks.sh delete [--hooks "<paths>"] [<dir>]
#       → git rm, in <dir>, of the files its stack.d/STACK.md's "Host hooks: delete" line names, and of
#         STACK_HOST_HOOKS's: "deleted=<paths>" (staged for the build's commit; empty: nothing to delete), then
#         "absent=<paths>" (named, not tracked there)
#
# --hooks stands for STACK_HOST_HOOKS (a skill's argument wins over the environment). <dir> defaults to the current
# folder's repository root. Exit 0 done; 1 a git rm failed; 2 refused, nothing touched (not a repository,
# a path that is absolute or climbs out with .., a "Host hooks:" line that is neither form). Bash only; the contract:
# ../contract.md (the stack plugin's skills/_shared/contract.md).

set -uo pipefail

usage() { sed -n '2,18p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
refuse() { printf 'stack-hooks: %s\n' "$*" >&2; exit 2; }

VERB=${1:-}; [ -n "$VERB" ] || usage; shift
HOOKS=${STACK_HOST_HOOKS:-} WHERE=""
while [ $# -gt 0 ]; do
  case $1 in
    --hooks) [ $# -ge 2 ] || usage; HOOKS=$2; shift 2 ;;
    -*) usage ;;
    *) [ -z "$WHERE" ] || usage; WHERE=$1; shift ;;
  esac
done
DIR=$(git -C "${WHERE:-.}" rev-parse --show-toplevel 2>/dev/null) || refuse "${WHERE:-.} is not in a git repository"

# check_paths <path>… — refuse a path a host could use to reach outside the project.
check_paths() {
  local p
  for p in "$@"; do
    case /$p/ in
      //*|*/../*|*/./*) refuse "STACK_HOST_HOOKS: '$p' must be a path relative to the project root, with no . or .." ;;
    esac
  done
}
tracked() { git -C "$DIR" ls-files --error-unmatch -- "$1" >/dev/null 2>&1; }

read -ra HOST <<< "$HOOKS"
check_paths "${HOST[@]}"

case $VERB in
  line)
    present=()
    for p in "${HOST[@]}"; do tracked "$p" && present+=("$p"); done
    if [ ${#present[@]} -gt 0 ]; then printf 'Host hooks: delete %s\n' "${present[*]}"; else echo 'Host hooks: keep'; fi
    ;;
  delete)
    doc=()
    if [ -f "$DIR/stack.d/STACK.md" ]; then
      line=$(sed -n 's/^Host hooks:[[:space:]]*//p' "$DIR/stack.d/STACK.md" | head -1)
      case $line in
        ''|keep) ;;
        delete\ *) read -ra doc <<< "${line#delete }"; check_paths "${doc[@]}" ;;
        *) refuse "stack.d/STACK.md's 'Host hooks:' line is neither 'delete <path> …' nor 'keep' (got '$line')" ;;
      esac
    fi
    deleted=() absent=() seen=" "
    for p in "${doc[@]}" "${HOST[@]}"; do
      [[ $seen == *" $p "* ]] && continue; seen+="$p "
      if tracked "$p"; then
        git -C "$DIR" rm -q -- "$p" || { printf 'stack-hooks: git rm %s failed\n' "$p" >&2; exit 1; }
        deleted+=("$p")
      else
        absent+=("$p")
      fi
    done
    printf 'deleted=%s\nabsent=%s\n' "${deleted[*]}" "${absent[*]}"
    ;;
  *) usage ;;
esac
