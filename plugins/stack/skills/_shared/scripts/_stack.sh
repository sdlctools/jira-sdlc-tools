# _stack.sh — helpers for the stack contract's files (version 3), shared by stack-resources.sh, stack-build.sh,
# stack-trial.sh and stack-worktree.sh. Sourced, never run:
#   . "$(dirname "${BASH_SOURCE[0]}")/_stack.sh"
#
# Bash only: the stack contract is bash; Windows runs it through WSL. The contract:
# ../contract.md (in the stack plugin, skills/_shared/contract.md).

# stack_conf <file> — read stack.d/resources.conf into the associative array CONF.
# The contract's grammar: KEY=value lines and # comments only; a value has no
# quotes, spaces, $, backquotes or backslashes. Any other line → return 2 and
# say which, so every reader sees the same values or none.
declare -gA CONF=()
stack_conf() {
  local file=$1 line n=0
  CONF=()
  [ -f "$file" ] || { printf 'stack: no %s\n' "$file" >&2; return 2; }
  while IFS= read -r line || [ -n "$line" ]; do
    n=$((n + 1))
    [[ $line =~ ^[[:space:]]*(#.*)?$ ]] && continue
    if [[ $line =~ ^([A-Z][A-Z0-9_]*)=([^[:space:]\"\'\$\`\\]*)$ ]]; then
      CONF[${BASH_REMATCH[1]}]=${BASH_REMATCH[2]}
    else
      printf 'stack: %s:%s is not KEY=value: %s\n' "$file" "$n" "$line" >&2
      return 2
    fi
  done < "$file"
}

# stack_need <KEY>... — return 2 naming the first key CONF lacks.
stack_need() {
  local k
  for k in "$@"; do
    [ -n "${CONF[$k]:-}" ] || { printf 'stack: resources.conf has no %s\n' "$k" >&2; return 2; }
  done
}

# The instance ranges (stack contract 3): one per kind, each an aligned power-of-two block (a power of two of
# numbers, starting on a multiple of it) within 1-1000, none overlapping.
STACK_KINDS="ISSUE PLAYGROUND JOB TRIAL"

# stack_aligned_near <first> <last> — the largest aligned block inside a range (a refusal names it).
stack_aligned_near() {
  local lo=$1 hi=$2 size=1 start
  while [ $((size * 2)) -le $((hi - lo + 1)) ]; do size=$((size * 2)); done
  while [ "$size" -ge 1 ]; do
    start=$(((lo + size - 1) / size * size)); [ "$start" -gt 0 ] || start=$size
    [ $((start + size - 1)) -le "$hi" ] && { printf '%s-%s\n' "$start" $((start + size - 1)); return 0; }
    size=$((size / 2))
  done
}

# stack_ranges — check CONF's four ranges; return 2 naming the first bad one (missing, malformed, misaligned,
# overlapping). On success RANGE_LO[<kind>] and RANGE_HI[<kind>] hold them, RANGE_TOP the highest N.
declare -gA RANGE_LO=() RANGE_HI=()
RANGE_TOP=0
stack_ranges() {
  local k v lo hi size o
  RANGE_LO=() RANGE_HI=() RANGE_TOP=0
  for k in $STACK_KINDS; do
    v=${CONF[${k}_RANGE]:-}
    if ! [[ $v =~ ^([1-9][0-9]{0,3})-([1-9][0-9]{0,3})$ ]] || [ "${BASH_REMATCH[1]}" -gt "${BASH_REMATCH[2]}" ] \
        || [ "${BASH_REMATCH[2]}" -gt 1000 ]; then
      printf 'stack: resources.conf: %s_RANGE must be <first>-<last>, an aligned block within 1-1000 (got %s)\n' "$k" "${v:-nothing}" >&2
      return 2
    fi
    lo=${BASH_REMATCH[1]} hi=${BASH_REMATCH[2]} size=$((BASH_REMATCH[2] - BASH_REMATCH[1] + 1))
    if [ $((size & (size - 1))) != 0 ] || [ $((lo % size)) != 0 ]; then
      printf 'stack: resources.conf: %s_RANGE (%s) is not an aligned power-of-two block: the nearest is %s\n' \
        "$k" "$v" "$(stack_aligned_near "$lo" "$hi")" >&2
      return 2
    fi
    for o in "${!RANGE_LO[@]}"; do
      if [ "$hi" -ge "${RANGE_LO[$o]}" ] && [ "$lo" -le "${RANGE_HI[$o]}" ]; then
        printf 'stack: resources.conf: %s_RANGE (%s) overlaps %s_RANGE (%s-%s)\n' "$k" "$v" "$o" "${RANGE_LO[$o]}" "${RANGE_HI[$o]}" >&2
        return 2
      fi
    done
    RANGE_LO[$k]=$lo RANGE_HI[$k]=$hi
    [ "$hi" -le "$RANGE_TOP" ] || RANGE_TOP=$hi
  done
}

# stack_ports <N> — "first last" of instance N's port block, or nothing when the
# stack has no port block (PORT_BASE and PORTS_PER_INSTANCE).
stack_ports() {
  local n=$1 base=${CONF[PORT_BASE]:-} per=${CONF[PORTS_PER_INSTANCE]:-}
  [ -n "$base" ] && [ -n "$per" ] || return 0
  local first=$((base + (n - 1) * per))
  printf '%s %s\n' "$first" $((first + per - 1))
}

# stack_home <N> — instance N's home when no caller sets STACK_INSTANCE_HOME.
stack_home() { printf '%s/.local/state/%s/i%s\n' "$HOME" "${CONF[NAME_PREFIX]}" "$1"; }

# listening_ports — every TCP port something listens on, one per line.
listening_ports() {
  ss -ltnH 2>/dev/null | awk '{print $4}' | sed -E 's/.*:([0-9]+)$/\1/' | sort -un
}

# ports_busy <first> <last> — the listening ports in [first, last], space-separated.
ports_busy() {
  listening_ports | awk -v a="$1" -v b="$2" '$1 >= a && $1 <= b' | tr '\n' ' ' | sed 's/ $//'
}

# docker_all — every container, network and volume, one "<kind> <name>" per line;
# nothing without Docker.
docker_all() {
  local kind
  command -v docker >/dev/null 2>&1 || return 0
  for kind in container network volume; do
    case $kind in
      container) docker ps -a --format '{{.Names}}' ;;
      network) docker network ls --format '{{.Name}}' ;;
      volume) docker volume ls --format '{{.Name}}' ;;
    esac 2>/dev/null | awk -v k="$kind" '{print k " " $0}'
  done
}

# docker_match <name> — the lines of docker_all (on stdin) named <name>, <name>-… or <name>_….
docker_match() {
  awk -v n="$1" '{ s = substr($0, index($0, " ") + 1) } s == n || index(s, n "-") == 1 || index(s, n "_") == 1'
}

# docker_named <name> — containers, networks and volumes named <name>, <name>-… or
# <name>_…, one "<kind> <name>" per line; nothing without Docker.
docker_named() { docker_all | docker_match "$1"; }

# main_worktree <dir> — The main checkout of the repo <dir> belongs to, from any of its worktrees. A plain repo's
# git common dir is <main>/.git. A submodule's is <superproject>/.git/modules/<member>,
# whose parent is not a checkout (and `git worktree list` names that gitdir, not the
# checkout): its checkout is core.worktree, relative to the gitdir.
main_worktree() {
  local common wt
  common=$(git -C "$1" rev-parse --path-format=absolute --git-common-dir 2>/dev/null) || return 0
  wt=$(git config --file "$common/config" core.worktree 2>/dev/null || true)
  if [ -n "$wt" ]; then (cd "$common" && cd "$wt" && pwd); else dirname "$common"; fi
}

# subnet_listeners <N> — "addr:port" listeners on instance N's /24 (<a.b>.N.*), when
# the stack has a SUBNET; nothing otherwise.
subnet_listeners() {
  local sub=${CONF[SUBNET]:-}
  [ -n "$sub" ] || return 0
  local net; net="$(cut -d. -f1-2 <<< "$sub").$1."
  ss -ltnH 2>/dev/null | awk '{print $4}' | grep -F "$net" | tr '\n' ' ' | sed 's/ $//'
}

# The contract's marker: line 2 of ./stack, exactly.
STACK_MARKER="# stack-contract: 3"

# stack_members_of <STACK.md text on stdin> — the members, space-separated (nothing for "none"); return 2 when the
# document has no "Members:" line. The survey decides them once; every reader takes them from there.
stack_members_of() {
  local line
  line=$(sed -n 's/^Members:[[:space:]]*//p' | head -1)
  [ -n "$line" ] || { printf 'stack: stack.d/STACK.md has no "Members:" line\n' >&2; return 2; }
  [ "$line" = none ] || printf '%s\n' "$line"
}

# stack_branches_of <repo> <STACK.md text on stdin> — "<base> <production>", <repo>'s `Branches:` line (`.`: the
# document's own repo; a member's path in a workspace's; JSW-147). Return 2, the reason on stderr, when the line is
# missing, repeated or malformed. The release workflows' release.sh reads the same line (`release.sh branches`).
stack_branches_of() {
  local lines n
  lines=$(awk -v r="$1" '$1 == "Branches:" && $2 == r')
  n=$(printf '%s' "$lines" | grep -c . || true)
  [ "$n" = 1 ] || {
    if [ "$n" = 0 ]; then printf 'stack: stack.d/STACK.md records no branches for %s (a "Branches: %s base=<branch> production=<branch>" line)\n' "$1" "$1" >&2
    else printf 'stack: stack.d/STACK.md records the branches of %s %s times\n' "$1" "$n" >&2; fi
    return 2
  }
  if [[ $lines =~ ^Branches:[[:space:]]+[^[:space:]]+[[:space:]]+base=([^[:space:]]+)[[:space:]]+production=([^[:space:]]+)[[:space:]]*$ ]] \
     && [ "${BASH_REMATCH[1]}" != "${BASH_REMATCH[2]}" ]; then
    printf '%s %s\n' "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}"
  else
    printf 'stack: stack.d/STACK.md: "%s" isn'"'"'t "Branches: %s base=<branch> production=<branch>" (two branches)\n' "$lines" "$1" >&2
    return 2
  fi
}
