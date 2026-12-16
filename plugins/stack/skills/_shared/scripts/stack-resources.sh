#!/usr/bin/env bash
# stack-resources.sh — propose or check a stack's host resources, against the host
# and every other project's stack.d/resources.conf.
#
#   stack-resources.sh propose --prefix <name> [--services K] [--range <KIND>=<first>-<last>]... [--subnet]
#                              [--current <conf> [--keep-base]] [--other <conf>]...
#       → KEY=value lines for a new resources.conf: NAME_PREFIX, the four instance ranges
#         (stack contract 4: aligned power-of-two blocks; the defaults TRIAL_RANGE=2-3, JOB_RANGE=4-7,
#         PLAYGROUND_RANGE=8-15, ISSUE_RANGE=16-31, 0 the main checkout and 1 spare; --range ISSUE=32-63 sets one),
#         PORT_BASE, PORT_COUNT, PORTS_PER_INSTANCE, and SUBNET with --subnet.
#         --services: the long-running services an instance runs (reached by address); PORTS_PER_INSTANCE is K
#         rounded up to a power of two (default 1), PORT_COUNT that times the next power of two above the
#         highest N (32 with the default ranges).
#         --current: the project's own resources.conf: never another project's, and what listens in its port
#         block is its own instances (not a clash); --keep-base tries its PORT_BASE (and SUBNET) first.
#   stack-resources.sh check [<conf>] [--other <conf>]...
#       → a markdown table (check | status | detail); exit 1 on any FAIL (keys: the ranges too, as the stack
#         reads them; port_block: PORTS_PER_INSTANCE a power of two, the highest N's ports fit the block;
#         other_conf: another project's file whose PORT_BASE or PORT_COUNT isn't a number, one row each, naming it)
#
# Other projects: each --other <conf>, plus every path in $STACK_CONFS
# (colon-separated; a host sets it from what it knows, e.g. the jira-sdlc web app from its
# registry; without one, /stack:build finds them by path). A port
# block is free when it overlaps no other project's block, stays below the
# host's ephemeral range, and nothing but the project's own instances listens in it (another listener, an
# editor's, moves it on to the next block); a subnet is free when no other project and no Docker network uses it.
#
# Exit 0 done / all OK; 1 a FAIL (check) or nothing free (propose); 2 usage or a
# bad resources.conf. The contract: ../contract.md (the stack plugin's skills/_shared/contract.md).
#
# check's table is read by hosts (the jira-sdlc web app): its rows and their names are kept as they are (other_conf
# added, JSW-136).
# contract: stack-resources (contracts/stack-resources.txt): in the jira-sdlc plugin; read by its web app's Resources page.

set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/_stack.sh"

usage() { sed -n '2,25p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }

# The default layout (stack contract 4): 0 is the main checkout, 1 spare.
declare -A DEFAULT_RANGE=([ISSUE]=16-31 [PLAYGROUND]=8-15 [JOB]=4-7 [TRIAL]=2-3)
declare -A WANT_RANGE=()

VERB=${1:-}; [ -n "$VERB" ] || usage; shift
PREFIX="" SERVICES=1 WANT_SUBNET=0 TARGET="" CURRENT="" KEEP_BASE=0 OTHERS=()
while [ $# -gt 0 ]; do
  case $1 in
    --prefix) [ $# -ge 2 ] || usage; PREFIX=$2; shift 2 ;;
    --services) [ $# -ge 2 ] || usage; SERVICES=$2; shift 2 ;;
    --range) [ $# -ge 2 ] || usage
      [[ $2 =~ ^(ISSUE|PLAYGROUND|JOB|TRIAL)=([0-9]+-[0-9]+)$ ]] \
        || { echo "stack-resources: --range takes <ISSUE|PLAYGROUND|JOB|TRIAL>=<first>-<last> (got '$2')" >&2; exit 2; }
      WANT_RANGE[${BASH_REMATCH[1]}]=${BASH_REMATCH[2]}; shift 2 ;;
    --subnet) WANT_SUBNET=1; shift ;;
    --current) [ $# -ge 2 ] || usage; CURRENT=$2; shift 2 ;;
    --keep-base) KEEP_BASE=1; shift ;;
    --other) [ $# -ge 2 ] || usage; OTHERS+=("$2"); shift 2 ;;
    -*) usage ;;
    *) TARGET=$1; shift ;;
  esac
done
IFS=: read -ra env_others <<< "${STACK_CONFS:-}"
for o in "${env_others[@]}"; do [ -n "$o" ] && OTHERS+=("$o"); done

ephemeral_low=$(awk '{print $1}' /proc/sys/net/ipv4/ip_local_port_range 2>/dev/null || echo 32768)

# pow2_up <n> — the smallest power of two >= n (1 for n <= 1).
pow2_up() { local p=1; while [ "$p" -lt "$1" ]; do p=$((p * 2)); done; printf '%s\n' "$p"; }

# A port number as the contract writes it: a positive decimal integer (bash reads 'abc' as a variable and 08 as bad
# octal, and an arithmetic expansion of either ends the script).
DEC='^[1-9][0-9]{0,8}$'

# Other projects' blocks ("first last prefix") and subnets ("a.b prefix"). The target (check) and the project's
# current file (propose --current) are the project's own, never another's. Another file whose PORT_BASE or PORT_COUNT
# isn't a number has a block nobody can compare: bad_others names it (check's other_conf FAIL row, propose's refusal).
other_blocks=() other_subnets=() other_prefixes=() bad_others=()
for o in "${OTHERS[@]}"; do
  [ "$(readlink -f "$o")" = "$(readlink -f "${TARGET:-/nonexistent}")" ] && continue
  [ "$(readlink -f "$o")" = "$(readlink -f "${CURRENT:-/nonexistent}")" ] && continue
  stack_conf "$o" 2>/dev/null || continue
  other_prefixes+=("${CONF[NAME_PREFIX]:-?}")
  if [ -n "${CONF[PORT_BASE]:-}" ] && [ -n "${CONF[PORT_COUNT]:-}" ]; then
    if ! [[ ${CONF[PORT_BASE]} =~ $DEC ]]; then
      bad_others+=("$o: PORT_BASE (${CONF[PORT_BASE]}) is not a positive decimal integer")
    elif ! [[ ${CONF[PORT_COUNT]} =~ $DEC ]]; then
      bad_others+=("$o: PORT_COUNT (${CONF[PORT_COUNT]}) is not a positive decimal integer")
    else
      other_blocks+=("${CONF[PORT_BASE]} $((CONF[PORT_BASE] + CONF[PORT_COUNT] - 1)) ${CONF[NAME_PREFIX]:-?}")
    fi
  fi
  [ -n "${CONF[SUBNET]:-}" ] && other_subnets+=("$(cut -d. -f1-2 <<< "${CONF[SUBNET]}") ${CONF[NAME_PREFIX]:-?}")
done
docker_subnets=$(command -v docker >/dev/null 2>&1 && docker network ls -q 2>/dev/null \
  | xargs -r docker network inspect --format '{{range .IPAM.Config}}{{.Subnet}} {{end}}' 2>/dev/null \
  | tr ' ' '\n' | grep -E '^[0-9]' | cut -d. -f1-2 | sort -u)

block_clash() {  # <first> <last> [own prefix] → what it overlaps, or nothing
  local a=$1 b=$2 own=${3:-} x
  for x in "${other_blocks[@]}"; do
    read -r f l p <<< "$x"
    [ "$p" = "$own" ] && continue
    [ "$a" -le "$l" ] && [ "$b" -ge "$f" ] && { printf '%s (%s-%s)' "$p" "$f" "$l"; return; }
  done
}
subnet_clash() {  # <a.b> [own prefix] → what uses it, or nothing
  local ab=$1 own=${2:-} x
  for x in "${other_subnets[@]}"; do read -r s p <<< "$x"; [ "$s" = "$ab" ] && [ "$p" != "$own" ] && { printf '%s' "$p"; return; }; done
}

case $VERB in
  propose)
    [[ $PREFIX =~ ^[a-z][a-z0-9-]*$ ]] || { echo "stack-resources: --prefix must be lower case (got '$PREFIX')" >&2; exit 2; }
    for x in "${other_prefixes[@]}"; do
      [ "$x" = "$PREFIX" ] && { echo "stack-resources: NAME_PREFIX $PREFIX is another project's" >&2; exit 1; }
    done
    [[ $SERVICES =~ ^[1-9][0-9]{0,2}$ ]] || { echo "stack-resources: --services must be 1-999 (got '$SERVICES')" >&2; exit 2; }
    [ "$KEEP_BASE" = 0 ] || [ -n "$CURRENT" ] || { echo "stack-resources: --keep-base needs --current <conf>" >&2; exit 2; }
    # Another project's block that can't be read: a block proposed now could overlap it.
    for x in "${bad_others[@]}"; do echo "stack-resources: another project's resources.conf, $x: fix it, or leave it out" >&2; done
    [ ${#bad_others[@]} -eq 0 ] || exit 2
    # The project's current file: its block is where its own instances listen, its base the one --keep-base tries.
    own_first="" own_last="" cur_base="" cur_subnet=""
    if [ -n "$CURRENT" ]; then
      stack_conf "$CURRENT" || exit 2
      if [ -n "${CONF[PORT_BASE]:-}" ] && [ -n "${CONF[PORT_COUNT]:-}" ]; then
        [[ ${CONF[PORT_BASE]} =~ $DEC && ${CONF[PORT_COUNT]} =~ $DEC ]] \
          || { echo "stack-resources: $CURRENT: PORT_BASE (${CONF[PORT_BASE]}) and PORT_COUNT (${CONF[PORT_COUNT]}) must be positive decimal integers" >&2; exit 2; }
        own_first=${CONF[PORT_BASE]} own_last=$((CONF[PORT_BASE] + CONF[PORT_COUNT] - 1)) cur_base=${CONF[PORT_BASE]}
      fi
      cur_subnet=${CONF[SUBNET]:-}
    fi
    # The ranges: the defaults, or --range's; every project may share them (its prefix, ports and subnet keep it apart).
    CONF=()
    for k in $STACK_KINDS; do CONF[${k}_RANGE]=${WANT_RANGE[$k]:-${DEFAULT_RANGE[$k]}}; done
    stack_ranges || exit 2
    # PORTS_PER_INSTANCE: the long-running services rounded up to a power of two (headroom: a service added within it
    # takes the next free offset, no port moves). The block: that times the next power of two above the highest N.
    PER=$(pow2_up "$SERVICES")
    size=$((PER * $(pow2_up $((RANGE_TOP + 1)))))
    foreign_busy() {  # <first> <last> → the listeners in it outside the project's own block
      local p out=""
      for p in $(ports_busy "$1" "$2"); do
        [ -n "$own_first" ] && [ "$p" -ge "$own_first" ] && [ "$p" -le "$own_last" ] && continue
        out+="$p "
      done
      printf '%s' "${out% }"
    }
    free_block() { [ -z "$(block_clash "$1" $(($1 + size - 1)))" ] && [ -z "$(foreign_busy "$1" $(($1 + size - 1)))" ]; }
    base=""
    if [ "$KEEP_BASE" = 1 ] && [ -n "$cur_base" ] && [ $((cur_base + size - 1)) -lt "$ephemeral_low" ] && free_block "$cur_base"; then
      base=$cur_base
    fi
    for ((b = 20000; ${#base} == 0 && b + size - 1 < ephemeral_low; b += size)); do
      free_block "$b" && base=$b
    done
    [ -n "$base" ] || { echo "stack-resources: no free block of $size ports below $ephemeral_low" >&2; exit 1; }
    printf 'NAME_PREFIX=%s\n' "$PREFIX"
    for k in $STACK_KINDS; do printf '%s_RANGE=%s\n' "$k" "${CONF[${k}_RANGE]}"; done
    printf 'PORT_BASE=%s\nPORT_COUNT=%s\nPORTS_PER_INSTANCE=%s\n' "$base" "$size" "$PER"
    if [ "$WANT_SUBNET" = 1 ]; then
      # The current subnet first, with --keep-base: Docker's networks on it are the project's own.
      if [ "$KEEP_BASE" = 1 ] && [ -n "$cur_subnet" ] && [ -z "$(subnet_clash "$(cut -d. -f1-2 <<< "$cur_subnet")")" ]; then
        printf 'SUBNET=%s\n' "$cur_subnet"; exit 0
      fi
      for ((o = 200; o <= 254; o++)); do
        ab="10.$o"
        [ -z "$(subnet_clash "$ab")" ] && ! grep -qx "$ab" <<< "$docker_subnets" && { printf 'SUBNET=%s.0.0/16\n' "$ab"; exit 0; }
      done
      echo "stack-resources: no free 10.x.0.0/16 subnet" >&2; exit 1
    fi
    ;;
  check)
    TARGET=${TARGET:-$(git rev-parse --show-toplevel 2>/dev/null || pwd)/stack.d/resources.conf}
    stack_conf "$TARGET" || exit 2
    fail=0
    row() { printf '| %s | %s | %s |\n' "$1" "$2" "$3"; [ "$2" = FAIL ] && fail=1; }
    printf '| check | status | detail |\n| -- | -- | -- |\n'
    if [ -z "${CONF[NAME_PREFIX]:-}" ]; then row keys FAIL "missing: NAME_PREFIX"
    elif ! why=$(stack_ranges 2>&1); then row keys FAIL "${why#stack: resources.conf: }"
    else
      stack_ranges
      row keys OK "NAME_PREFIX=${CONF[NAME_PREFIX]}, issues ${CONF[ISSUE_RANGE]}, playgrounds ${CONF[PLAYGROUND_RANGE]}, jobs ${CONF[JOB_RANGE]}, trials ${CONF[TRIAL_RANGE]}"
    fi
    own=${CONF[NAME_PREFIX]:-}
    for x in "${other_prefixes[@]}"; do [ "$x" = "$own" ] && row name_prefix FAIL "$own is also another project's"; done
    if [ -n "${CONF[PORT_BASE]:-}" ]; then
      first=${CONF[PORT_BASE]} per=${CONF[PORTS_PER_INSTANCE]:-1} count=${CONF[PORT_COUNT]:-}
      # Each value is checked before any arithmetic (DEC, above).
      dec=$DEC
      if ! [[ $first =~ $dec ]]; then row port_block FAIL "PORT_BASE ($first) is not a positive decimal integer"
      elif ! [[ $per =~ $dec ]] || [ $((per & (per - 1))) != 0 ]; then
        row port_block FAIL "PORTS_PER_INSTANCE ($per) is not a power of two: the long-running services rounded up (1, 2, 4, 8, …)"
      elif [ -n "$count" ] && ! [[ $count =~ $dec ]]; then row port_block FAIL "PORT_COUNT ($count) is not a positive decimal integer"
      else
        need=$(( RANGE_TOP * per ))   # instance N's ports start at PORT_BASE + (N - 1) × per
        last=$((first + ${count:-$need} - 1))
        if [ "$need" -gt $((last - first + 1)) ]; then row port_block FAIL "$need ports needed, PORT_COUNT gives $((last - first + 1))"
        elif [ "$last" -ge "$ephemeral_low" ]; then row port_block FAIL "$first-$last reaches the ephemeral range ($ephemeral_low+)"
        else c=$(block_clash "$first" "$last" "$own"); if [ -n "$c" ]; then row port_block FAIL "$first-$last overlaps $c"; else row port_block OK "$first-$last"; fi; fi
      fi
    else
      row port_block INFO "no port block (instances on a subnet, or none)"
    fi
    if [ -n "${CONF[SUBNET]:-}" ]; then
      ab=$(cut -d. -f1-2 <<< "${CONF[SUBNET]}")
      c=$(subnet_clash "$ab" "$own")
      if [ -n "$c" ]; then row subnet FAIL "${CONF[SUBNET]} is also $c's"; else row subnet OK "${CONF[SUBNET]}"; fi
    fi
    for x in "${bad_others[@]}"; do row other_conf FAIL "$x: its block can't be compared"; done
    row others INFO "${#other_prefixes[@]} other project(s) compared${other_prefixes[*]:+: ${other_prefixes[*]}}"
    exit "$fail"
    ;;
  *) usage ;;
esac
