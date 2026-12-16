# _stack.sh — helpers for the stack contract's files (version 4), shared by stack-resources.sh, stack-build.sh,
# stack-trial.sh and stack-worktree.sh. Sourced, never run:
#   . "$(dirname "${BASH_SOURCE[0]}")/_stack.sh"
#
# Bash only: the stack contract is bash; Windows runs it through WSL. The contract:
# ../contract.md (in the stack plugin, skills/_shared/contract.md).

# stack_conf <file> — read stack.d/resources.conf into the associative array CONF (stack.d/stack.conf, the repo's
# members, branches and release, is stackconf_read's, at the end).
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

# The instance ranges (stack contract 3, unchanged in 4): one per kind, each an aligned power-of-two block (a power of two of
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
STACK_MARKER="# stack-contract: 4"

# stack_values_at <git dir> <commit> <label>: SC_* (stackconf_read, below) from the commit's stack.d/stack.conf (a ref's
# file, read through a scratch copy); return 1 with SC_ERR as stackconf_read does.
stack_values_at() {
  local tmp rc=0
  tmp=$(mktemp)
  if git -C "$1" show "$2:stack.d/stack.conf" > "$tmp" 2>/dev/null; then stackconf_read "$tmp" "$3" || rc=1
  else rm -f "$tmp"; stackconf_read "$tmp" "$3" || rc=1; fi
  rm -f "$tmp"
  return $rc
}

# stack_resources_at <main checkout> <commit> <out file> [<member>…]: the commit's stack.d/resources.conf into <out
# file>, and its path on stdout (`stack.d/resources.conf`, or `<member>/stack.d/resources.conf`). A workspace whose
# ./stack hands its instances to a member's (stack contract 4: no copy at the root) has none of its own: the one member,
# of the ones named, whose pinned commit has one. None, or several: return 2, saying so.
stack_resources_at() {
  local main=$1 sha=$2 out=$3 m pin found=""
  shift 3
  if git -C "$main" show "$sha:stack.d/resources.conf" > "$out" 2>/dev/null; then echo stack.d/resources.conf; return 0; fi
  for m in "$@"; do
    pin=$(git -C "$main" ls-tree "$sha" -- "$m" 2>/dev/null | awk '$2 == "commit" {print $3}')
    [ -n "$pin" ] && git -C "$main/$m" cat-file -e "$pin:stack.d/resources.conf" 2>/dev/null || continue
    [ -z "$found" ] || { printf 'stack: no stack.d/resources.conf at the root, and members %s and %s both have one\n' "$found" "$m" >&2; return 2; }
    found=$m
    git -C "$main/$m" show "$pin:stack.d/resources.conf" > "$out" || return 2
  done
  [ -n "$found" ] || { printf 'stack: no stack.d/resources.conf at the root or in a member\n' >&2; return 2; }
  echo "$found/stack.d/resources.conf"
}

# --- stack.d/stack.conf (stack contract 4) -------------------------------------------------------------------------
# One block, byte-identical in every copy (the stack plugin's _stack.sh, its example's stack.d/main.sh, its release.sh,
# jira-sdlc's _jst_config.sh); its cases: the stack plugin's skills/_shared/contracts/stack-conf.txt. bash 3.2 and
# set -eu safe.
# stackconf_read <file> <label>: SC_MEMBERS, SC_BASE, SC_PROD, SC_BUMP and SC_RELEASE (lists space-separated, empty for
# none) from a repo's stack.d/stack.conf; return 1, SC_ERR naming <label> and the fix, when the file is missing or isn't
# the contract's: KEY=value lines and # comments, the five keys each once and no other.
stackconf_read() {
  local file=$1 label=$2 line n=0 k v w seen=" " list IFS=' '
  SC_MEMBERS="" SC_BASE="" SC_PROD="" SC_BUMP="" SC_RELEASE="" SC_ERR=""
  if [ ! -f "$file" ]; then
    SC_ERR="no $label: it records the repo's members, branches and release (stack contract 4); run /stack:survey"
    return 1
  fi
  if [ ! -r "$file" ]; then SC_ERR="$label can't be read"; return 1; fi
  while IFS= read -r line || [ -n "$line" ]; do
    n=$((n + 1))
    case $line in *[![:space:]]*) ;; *) continue ;; esac
    w=${line#"${line%%[![:space:]]*}"}
    case $w in '#'*) continue ;; esac
    k=${line%%=*} v=${line#*=}
    case $line in *=*) ;; *) k="" ;; esac
    case $k in ''|[![:upper:]]*|*[![:upper:][:digit:]_]*) SC_ERR="$label:$n is not KEY=value: $line"; return 1 ;; esac
    case $v in
      ''|' '*|*' '|*'  '*|*[\"\'\$\`\\]*|*$'\t'*|*$'\r'*)
        SC_ERR="$label:$n: $k's value is empty or has quotes, \$, backquotes, backslashes or stray spaces (a list: single spaces; empty: none)"
        return 1 ;;
    esac
    case $seen in *" $k "*) SC_ERR="$label:$n: $k is set twice"; return 1 ;; esac
    seen="$seen$k "
    case $k in
      MEMBERS|RELEASE_MEMBERS)
        list=""
        case $v in *[![:alnum:]._/\ -]*) SC_ERR="$label:$n: $k: '$v' isn't a list of members' relative paths"; return 1 ;; esac
        if [ "$v" != none ]; then
          for w in $v; do
            case $w in
              none) SC_ERR="$label:$n: $k is 'none' or a list, not both"; return 1 ;;
              /*|*/|*//*|.|..|./*|../*|*/.|*/..|*/./*|*/../*)
                SC_ERR="$label:$n: $k: '$w' isn't a member's relative path"; return 1 ;;
            esac
            case " $list " in *" $w "*) SC_ERR="$label:$n: $k names $w twice"; return 1 ;; esac
            list="${list:+$list }$w"
          done
        fi
        if [ "$k" = MEMBERS ]; then SC_MEMBERS=$list; else SC_RELEASE=$list; fi ;;
      BASE_BRANCH|PRODUCTION_BRANCH)
        case $v in
          *[![:alnum:]._/-]*|[![:alnum:]]*|*/|*.|*..*|*//*|*.lock|*/.*)
            SC_ERR="$label:$n: $k: '$v' isn't a branch name"; return 1 ;;
        esac
        if [ "$k" = BASE_BRANCH ]; then SC_BASE=$v; else SC_PROD=$v; fi ;;
      RELEASE_BUMP)
        case $v in patch|minor|major) SC_BUMP=$v ;; *) SC_ERR="$label:$n: RELEASE_BUMP is patch, minor or major, not '$v'"; return 1 ;; esac ;;
      *) SC_ERR="$label:$n: $k isn't a stack.conf key (MEMBERS, BASE_BRANCH, PRODUCTION_BRANCH, RELEASE_BUMP, RELEASE_MEMBERS)"; return 1 ;;
    esac
  done < "$file"
  for k in MEMBERS BASE_BRANCH PRODUCTION_BRANCH RELEASE_BUMP RELEASE_MEMBERS; do
    case $seen in *" $k "*) ;; *) SC_ERR="$label sets no $k (stack contract 4: all five keys; /stack:survey writes them)"; return 1 ;; esac
  done
  if [ "$SC_BASE" = "$SC_PROD" ]; then
    SC_ERR="$label: BASE_BRANCH and PRODUCTION_BRANCH are both '$SC_BASE': they are two branches"; return 1
  fi
  for w in $SC_RELEASE; do
    case " $SC_MEMBERS " in *" $w "*) ;; *) SC_ERR="$label: RELEASE_MEMBERS names $w, which MEMBERS doesn't"; return 1 ;; esac
  done
  return 0
}
# --- end of the stack.conf block ------------------------------------------------------------------------------------
