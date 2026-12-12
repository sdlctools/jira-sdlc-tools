#!/usr/bin/env bash
# instance.sh — a checkout's instance number N, by the stack contract's rules (version 2, item 410).
#
#   instance.sh assign <KEY> [--checkout <dir>]  this checkout's N, recorded → "instance=<N>" "home=<dir>"
#   instance.sh lookup [--checkout <dir>]        the N this checkout holds → "instance=<N|none>" ("home=<dir>")
#   instance.sh number <KEY>                     the N assign would pick now → "instance=<N>"
#   (<KEY>: an issue key; playground-<name> (repos.sh playground); job-<id> (the web app's job environments))
#   instance.sh owner <N>                        → "owner=<dir|none>" "home=<dir>"
#   instance.sh release <N>                      remove N's owner file (after teardown)
#   instance.sh list                             every N in use: "<N> <live|stale> <owner>"
#
# Run from the checkout (an issue worktree, or the main checkout for list/owner);
# the values come from its stack.d/resources.conf (--conf <file> overrides).
#
# The rules, every caller's (skills/_shared/stack/contract.md, "Instance numbers"): an issue's N is
# ISSUE_RANGE's first + (the key's number mod the range's size), or, when another checkout holds that
# N (an instance nobody tore down, its key a multiple of the size apart), the next free N after it,
# wrapping round; a playground's (PLAYGROUND_RANGE) and a job's (JOB_RANGE) the lowest free N. A
# checkout that holds an N keeps it, whatever the rules say now (an N from before the ranges too).
#
# In use means N's home, ~/.local/state/<NAME_PREFIX>/i<N>, holds an owner file naming the checkout:
# the one record, the same one the stack's bootstrap writes. assign creates it exclusively (bash's
# set -C: of two checkouts racing for one N, one wins, the other takes the next), so no lock and no
# registry; the stack's teardown removes it (release does, for a stack that didn't). A home with logs
# but no owner file is free. Two assigns of one checkout at once end on one N: each walks the same
# candidates, takes an N this checkout already owns as its own, and after its take keeps the first
# candidate the checkout owns, releasing the one it took if that isn't it.
#
# assign refuses with full=<first>-<last> when every N of the kind's range is in use, and lookup and
# assign with claims=<N>,<M> when the checkout holds more than one (release the one it doesn't use):
# which of them is its instance is a human's call.
#
# Exit 0 done; 1 usage; 2 refused (above, or a bad resources.conf). Docs:
# https://kantorv.github.io/jira-sdlc-tools/docs/running-multiple-copies
#
# contract: instance (contracts/instance.txt): read by jira-sdlc-web core/instances.py (instance_sh, read_instance, stale_claims), core/instance_ops.py (execute, claim_refusal, wipe).
# A change to a contract's output is a change to both members (this plugin and jira-sdlc-web), made in one issue, with its file.

set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/_stack.sh"

usage() { sed -n '2,10p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 1; }

VERB=${1:-}; [ -n "$VERB" ] || usage; shift
ARG=""; CHECKOUT=""; CONF_FILE=""
while [ $# -gt 0 ]; do
  case $1 in
    --checkout) [ $# -ge 2 ] || usage; CHECKOUT=$2; shift 2 ;;
    --conf) [ $# -ge 2 ] || usage; CONF_FILE=$2; shift 2 ;;
    -*) usage ;;
    *) [ -z "$ARG" ] || usage; ARG=$1; shift ;;
  esac
done

top=$(git rev-parse --show-toplevel 2>/dev/null || pwd)
CHECKOUT=$(readlink -f "${CHECKOUT:-$top}")
stack_conf "${CONF_FILE:-$top/stack.d/resources.conf}" || exit 2
stack_need NAME_PREFIX || exit 2
stack_ranges || exit 2
BASE="$HOME/.local/state/${CONF[NAME_PREFIX]}"

valid_n() {   # any N a home may hold: in a range, or one from before the ranges
  [[ $1 =~ ^[1-9][0-9]{0,3}$ ]] && [ "$1" -le 1000 ] \
    || { printf 'instance: N must be an integer 1-1000 (got %s)\n' "$1" >&2; exit 2; }
}

# kind_of <KEY> — ISSUE, PLAYGROUND or JOB; exit 1 for anything else.
kind_of() {
  if [[ $1 =~ ^playground-[a-z0-9]+(-[a-z0-9]+)*$ ]]; then echo PLAYGROUND
  elif [[ $1 =~ ^job-[0-9]+$ ]]; then echo JOB
  elif [[ $1 =~ ^[A-Z][A-Z0-9]*-[0-9]+$ ]]; then echo ISSUE
  else printf 'instance: not an issue key, playground-<name> or job-<id>: %s\n' "$1" >&2; exit 1; fi
}

# candidates <KEY> — the Ns the rules try, in order: an issue's from its number, wrapping; the others' from the first.
candidates() {
  local kind lo hi size start i
  kind=$(kind_of "$1") || exit 1
  lo=${RANGE_LO[$kind]} hi=${RANGE_HI[$kind]} size=$((hi - lo + 1)) start=0
  [ "$kind" != ISSUE ] || start=$(( 10#${1##*-} % size ))
  for ((i = 0; i < size; i++)); do printf '%s\n' $((lo + (start + i) % size)); done
}

claims_of() {  # <dir> → every N whose owner is <dir>, ascending, one per line
  local f n
  for f in "$BASE"/i*/owner; do
    [ -f "$f" ] || continue
    [ "$(cat "$f" 2>/dev/null)" = "$1" ] || continue
    n=${f%/owner}; n=${n##*/i}
    [[ $n =~ ^[0-9]+$ ]] && printf '%s\n' "$n"
  done | sort -n
}

# take <N> — create N's owner file for this checkout, exclusively; false when another holds N.
take() {
  local home; home=$(stack_home "$1")
  mkdir -p "$home" && chmod 700 "$home" 2>/dev/null || { printf 'instance: could not make %s\n' "$home" >&2; exit 2; }
  ( set -C; printf '%s\n' "$CHECKOUT" > "$home/owner" ) 2>/dev/null
}

# owner_of <N> — the checkout N's owner file names; nothing when it has none. An owner file that exists but is still
# empty is a take in flight (set -C creates it, then writes): read again, briefly.
owner_of() {
  local f i o=""; f="$(stack_home "$1")/owner"
  for i in 1 2 3 4 5 6 7 8 9 10; do
    [ -e "$f" ] || return 0
    o=$(head -n 1 "$f" 2>/dev/null || true)
    [ -z "$o" ] || { printf '%s' "$o"; return 0; }
    sleep 0.05
  done
}

# settle <N> — after taking N: two assigns of one checkout at once must leave it one N, with no lock. Both walk the
# same candidates in the same order, so the first of them this checkout holds is the one both keep; the N this run
# took, when it isn't that one, is released (sets n to the kept N).
settle() {
  local c
  for c in $(candidates "$ARG"); do
    [ "$c" = "$1" ] && return 0
    if [ "$(owner_of "$c")" = "$CHECKOUT" ]; then
      rm -f "$(stack_home "$1")/owner"; n=$c; return 0
    fi
  done
}

several() {  # <claims, one per line> — refuse: the checkout holds more than one N
  local list; list=$(printf '%s\n' "$1" | tr '\n' ',' | sed 's/,$//')
  printf 'claims=%s\n' "$list"
  printf 'instance: %s holds N=%s: release the one it does not use (instance.sh release <N>)\n' "$CHECKOUT" "$list" >&2
  exit 2
}

# held — this checkout's N, when it holds exactly one (HELD; return 0); none: return 1; several: refuse (claims=).
HELD=""
held() {
  local h; h=$(claims_of "$CHECKOUT")
  case $(printf '%s' "$h" | grep -c .) in
    0) return 1 ;;
    1) HELD=$h ;;
    *) several "$h" ;;
  esac
}

case $VERB in
  number)
    kind_of "$ARG" >/dev/null || exit 1
    for n in $(candidates "$ARG"); do [ -e "$(stack_home "$n")/owner" ] || { printf 'instance=%s\n' "$n"; exit 0; }; done
    printf 'instance=%s\n' "$(candidates "$ARG" | head -n 1)"
    ;;
  lookup)
    [ -z "$ARG" ] || usage
    if held; then printf 'instance=%s\nhome=%s\n' "$HELD" "$(stack_home "$HELD")"; else printf 'instance=none\n'; fi
    ;;
  assign)
    kind=$(kind_of "$ARG") || exit 1
    if held; then printf 'instance=%s\nhome=%s\n' "$HELD" "$(stack_home "$HELD")"; exit 0; fi
    first=""
    for n in $(candidates "$ARG"); do
      [ -n "$first" ] || first=$n
      if take "$n"; then
        settle "$n"
        [ "$kind" != ISSUE ] || [ "$n" = "$first" ] || printf 'instance: %s would be N=%s, held by %s: assigned N=%s\n' \
          "$ARG" "$first" "$(cat "$(stack_home "$first")/owner" 2>/dev/null)" "$n" >&2
        printf 'instance=%s\nhome=%s\n' "$n" "$(stack_home "$n")"
        exit 0
      fi
      # A concurrent assign of this same checkout took it: that is this checkout's N.
      if [ "$(owner_of "$n")" = "$CHECKOUT" ]; then printf 'instance=%s\nhome=%s\n' "$n" "$(stack_home "$n")"; exit 0; fi
    done
    printf 'full=%s-%s\n' "${RANGE_LO[$kind]}" "${RANGE_HI[$kind]}"
    printf 'instance: no free N in %s_RANGE %s-%s: tear down what is done (instance.sh list)\n' \
      "$kind" "${RANGE_LO[$kind]}" "${RANGE_HI[$kind]}" >&2
    exit 2
    ;;
  owner)
    valid_n "$ARG"; home=$(stack_home "$ARG")
    owner=$(cat "$home/owner" 2>/dev/null || true)
    printf 'owner=%s\nhome=%s\n' "${owner:-none}" "$home"
    ;;
  release)
    valid_n "$ARG"; rm -f "$(stack_home "$ARG")/owner"; printf 'released=%s\n' "$ARG"
    ;;
  list)
    for f in "$BASE"/i*/owner; do
      [ -f "$f" ] || continue
      n=${f%/owner}; n=${n##*/i}; owner=$(cat "$f")
      if [ -d "$owner" ]; then state=live; else state=stale; fi
      printf '%s %s %s\n' "$n" "$state" "$owner"
    done
    ;;
  *) usage ;;
esac
