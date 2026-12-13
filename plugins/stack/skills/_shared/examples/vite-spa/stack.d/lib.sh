# stack.d/lib.sh: the helpers ./stack uses (sourced, never run). Generic: nothing here knows
# the app; its names, ports and commands are in ./stack and stack.d/resources.conf.

# Progress goes to stderr; stdout is kept for what a caller reads (the URLs line, a report).
log() { printf '%s\n' "$*" >&2; }
refuse() { log "refused: $*"; exit 2; }

# step NAME COMMAND...: one named step of a verb (the stack contract, 3): "::step::NAME" before
# it, "::step-failed::NAME (exit CODE)" if it fails, and the verb ends with that code. The
# command runs in a subshell with `set -e`: any failing line fails the step.
step() {
  local name=$1 rc
  shift
  printf '::step::%s\n' "$name" >&2
  set +e
  ( set -e; "$@" )
  rc=$?
  set -e
  if [ "$rc" -ne 0 ]; then
    printf '::step-failed::%s (exit %s)\n' "$name" "$rc" >&2
    exit "$rc"
  fi
}

# read_conf FILE: each KEY=value line as a shell variable; anything else refuses, so ./stack
# and every caller always read the same values.
read_conf() {
  local file=$1 line n=0
  [ -f "$file" ] || refuse "$file is missing"
  while IFS= read -r line || [ -n "$line" ]; do
    n=$((n + 1))
    case $line in '' | '#'*) continue ;; esac
    [[ $line =~ ^([A-Z][A-Z0-9_]*)=([^[:space:]\"\'\$\`\\]*)$ ]] \
      || refuse "$file line $n is not a plain KEY=value: $line"
    printf -v "${BASH_REMATCH[1]}" '%s' "${BASH_REMATCH[2]}"
  done <"$file"
}

# --- the instance ranges (stack contract 3) ---------------------------------------------------------------------
# ISSUE_RANGE, PLAYGROUND_RANGE, JOB_RANGE and TRIAL_RANGE are <first>-<last>, each an aligned power-of-two block
# (its size a power of two, <first> a multiple of it), within 1-1000, not overlapping; the highest N's ports fit the
# block (N x PORTS_PER_INSTANCE <= PORT_COUNT) and, with SUBNET, it is 254 at most (<a.b>.N.0/24).

RANGE_KEYS="ISSUE_RANGE PLAYGROUND_RANGE JOB_RANGE TRIAL_RANGE"

# aligned_near FIRST LAST: the largest aligned block inside a range (a refusal names it).
aligned_near() {
  local lo=$1 hi=$2 size=1 start
  while [ $((size * 2)) -le $((hi - lo + 1)) ]; do size=$((size * 2)); done
  while [ "$size" -ge 1 ]; do
    start=$(((lo + size - 1) / size * size)); [ "$start" -gt 0 ] || start=$size
    [ $((start + size - 1)) -le "$hi" ] && { echo "$start-$((start + size - 1))"; return 0; }
    size=$((size / 2))
  done
}

# check_ranges: refuse a resources.conf whose ranges are missing, malformed, misaligned, overlapping or don't fit.
check_ranges() {
  local k v lo hi size top=0 seen="" other olo ohi
  for k in $RANGE_KEYS; do
    v=${!k:-}
    [[ $v =~ ^([1-9][0-9]{0,3})-([1-9][0-9]{0,3})$ ]] && lo=${BASH_REMATCH[1]} hi=${BASH_REMATCH[2]} \
      && [ "$lo" -le "$hi" ] && [ "$hi" -le 1000 ] \
      || refuse "$k in stack.d/resources.conf must be <first>-<last>, an aligned block within 1-1000 (got '$v')"
    size=$((hi - lo + 1))
    [ $((size & (size - 1))) = 0 ] && [ $((lo % size)) = 0 ] \
      || refuse "$k ($v) in stack.d/resources.conf isn't an aligned power-of-two block: the nearest is $(aligned_near "$lo" "$hi")"
    for other in $seen; do
      olo=${other#*:} ohi=${olo#*-} olo=${olo%-*}
      [ "$hi" -lt "$olo" ] || [ "$lo" -gt "$ohi" ] \
        || refuse "$k ($v) overlaps ${other%%:*} ($olo-$ohi) in stack.d/resources.conf: make the ranges disjoint"
    done
    seen="$seen $k:$lo-$hi"
    [ "$hi" -le "$top" ] || top=$hi
  done
  [ -z "${PORT_BASE:-}" ] || [ $((top * PORTS_PER_INSTANCE)) -le "$PORT_COUNT" ] \
    || refuse "the highest instance, $top, needs $((top * PORTS_PER_INSTANCE)) ports but PORT_COUNT is $PORT_COUNT"
  [ -z "${SUBNET:-}" ] || [ "$top" -le 254 ] || refuse "with SUBNET the highest N is 254 (the ranges reach $top)"
}

# in_ranges N: N is in one of the ranges (check_ranges first).
in_ranges() {
  local k v
  for k in $RANGE_KEYS; do v=${!k}; [ "$1" -ge "${v%-*}" ] && [ "$1" -le "${v#*-}" ] && return 0; done
  return 1
}

# --- the owner record (stack contract 3): N's home's owner file names the checkout whose instance it is ---------

# this_checkout DIR: the checkout a caller runs ./stack from: a workspace's worktree when DIR is a member in one.
this_checkout() {
  local top
  top=$(git -C "$1" rev-parse --show-superproject-working-tree 2>/dev/null || true)
  readlink -f "${top:-$1}"
}

# own_instance HOME N DIR: record N as DIR's checkout's, its owner file created exclusively (set -C: of two checkouts
# racing for one N, one wins). Its own N: go on. Another checkout's: refuse (exit 3), touching nothing.
own_instance() {
  local home=$1 n=$2 me owner
  me=$(this_checkout "$3")
  mkdir -p "$home"
  if ( set -C; printf '%s\n' "$me" >"$home/owner" ) 2>/dev/null; then return 0; fi
  owner=$(head -1 "$home/owner" 2>/dev/null || true)
  [ "$(readlink -f "$owner" 2>/dev/null || echo "$owner")" = "$me" ] && return 0
  if [ -n "$owner" ] && [ -d "$owner" ]; then log "refused: instance $n is held by $owner (its owner file, $home/owner)"
  else log "refused: instance $n is an orphan of ${owner:-an unnamed checkout}, which is gone: ./stack teardown --instance $n from the main checkout removes it"; fi
  exit 3
}

# --- ./stack's own numbers (stack contract 3): --instance auto -------------------------------------------------
# STATE_DIR (~/.local/state/<NAME_PREFIX>, set by ./stack after read_conf) holds every instance's home. A function that
# refuses exits its command substitution: call each as `x=$(f …) || exit $?`.

# owner_at N: the checkout N's owner file names; nothing when it has none. An owner file that exists but is still empty
# is a take in flight (set -C creates it, then writes): read again, briefly.
owner_at() {
  local f="$STATE_DIR/i$1/owner" o="" i
  for i in 1 2 3 4 5 6 7 8 9 10; do
    [ -e "$f" ] || return 0
    o=$(head -1 "$f" 2>/dev/null || true)
    [ -z "$o" ] || { printf '%s' "$o"; return 0; }
    sleep 0.05
  done
}

# held_by CHECKOUT: every N whose owner file names CHECKOUT, ascending, one per line.
held_by() {
  local f n
  for f in "$STATE_DIR"/i*/owner; do
    [ -f "$f" ] && [ "$(head -1 "$f" 2>/dev/null)" = "$1" ] || continue
    n=${f%/owner}; n=${n##*/i}
    [[ $n =~ ^[0-9]+$ ]] && printf '%s\n' "$n"
  done | sort -n
}

# held_instance DIR: the one N DIR's checkout holds (stdout; nothing when none). Several refuse: which one is its
# instance is a human's call.
held_instance() {
  local h
  h=$(held_by "$(this_checkout "$1")")
  case $(grep -c . <<<"$h") in
    0 | 1) printf '%s' "$h" ;;
    *) refuse "this checkout holds several instances ($(paste -sd' ' - <<<"$h")): tear down the one it doesn't use (./stack teardown --instance N)" ;;
  esac
}

# auto_instance KIND DIR: DIR's checkout's N, the one it holds, else the lowest free N of KIND's range (issue:
# ISSUE_RANGE, job: JOB_RANGE), recorded by its owner file created exclusively (set -C: of two checkouts racing for one
# N, one wins and the other tries the next). Two runs of one checkout at once end on one N, with no lock: both walk the
# range upwards, so after a take the lowest N the checkout owns is its N, and the one taken, when it isn't that one, is
# released. A full range refuses (exit 2), recording nothing.
auto_instance() {
  local kind=$1 me n c lo hi range
  me=$(this_checkout "$2")
  n=$(held_instance "$2") || exit $?
  [ -z "$n" ] || { printf '%s' "$n"; return 0; }
  case $kind in
    issue) range=$ISSUE_RANGE ;;
    job) range=$JOB_RANGE ;;
    '') refuse "--instance auto needs --kind issue|job: this checkout holds no instance yet" ;;
    *) refuse "--kind must be issue or job (got '$kind')" ;;
  esac
  lo=${range%-*} hi=${range#*-}
  for ((n = lo; n <= hi; n++)); do
    mkdir -p "$STATE_DIR/i$n" && chmod 700 "$STATE_DIR/i$n" 2>/dev/null || refuse "can't make $STATE_DIR/i$n"
    if ( set -C; printf '%s\n' "$me" >"$STATE_DIR/i$n/owner" ) 2>/dev/null; then
      for ((c = lo; c < n; c++)); do
        [ "$(owner_at "$c")" = "$me" ] && { rm -f "$STATE_DIR/i$n/owner"; n=$c; break; }
      done
      log "instance $n: this checkout's ($kind)"
      printf '%s' "$n"; return 0
    fi
    [ "$(owner_at "$n")" != "$me" ] || { printf '%s' "$n"; return 0; }   # a run of this checkout took it meanwhile
  done
  refuse "full: no free instance in the ${kind} range $range: tear down one that is done (./stack teardown --instance N)"
}

# --- the members (stack contract 3): stack.d/STACK.md's "Members:" line, the survey's decision -----------------
# members: the member repos' paths, one per line; nothing for a single repo ("Members: none"). No document, or no line
# in it, refuses: the members are decided once, by the survey, and read from there by every reader.
members() {
  local doc="$HERE/stack.d/STACK.md" line
  [ -f "$doc" ] || refuse "no stack.d/STACK.md: the members are the survey's (/stack:survey)"
  line=$(sed -n 's/^Members:[[:space:]]*//p' "$doc" | head -1)
  [ -n "$line" ] || refuse "stack.d/STACK.md has no 'Members:' line"
  [ "$line" = none ] || tr ' ' '\n' <<<"$line" | grep .
  return 0
}

# a directory that exists and is not a symlink
real_dir() { [ -n "$1" ] && [ -d "$1" ] && [ ! -L "$1" ]; }

# the repository's main worktree (where the originals are), from any checkout of it
# The main checkout of the repo <dir> belongs to, from any of its worktrees. A plain repo's
# git common dir is <main>/.git. A submodule's is <superproject>/.git/modules/<member>,
# whose parent is not a checkout (and `git worktree list` names that gitdir, not the
# checkout): its checkout is core.worktree, relative to the gitdir.
main_worktree() {
  local common wt
  common=$(git -C "$1" rev-parse --path-format=absolute --git-common-dir 2>/dev/null) || return 0
  wt=$(git config --file "$common/config" core.worktree 2>/dev/null || true)
  if [ -n "$wt" ]; then (cd "$common" && cd "$wt" && pwd); else dirname "$common"; fi
}

# --- services by PID file: each detached in its own process group (setsid), $RUN/<name>.pid,
# $LOGS/<name>.log, so stopping it reaches every child. ./stack sets RUN and LOGS.

pid_of() { if [ -f "$RUN/$1.pid" ]; then cat "$RUN/$1.pid"; fi; }
alive() { local p; p=$(pid_of "$1"); [[ $p =~ ^[0-9]+$ ]] && kill -0 "$p" 2>/dev/null; }
listening() { ss -ltnH "sport = :$1" 2>/dev/null | grep -q .; }

# launch NAME DIR COMMAND...: start COMMAND detached in DIR (already running: nothing to do)
launch() {
  local name=$1 dir=$2
  shift 2
  if alive "$name"; then log "$name: already running (pid $(pid_of "$name"))"; return 0; fi
  ( cd "$dir" && exec setsid "$@" >>"$LOGS/$name.log" 2>&1 </dev/null ) &
  echo $! >"$RUN/$name.pid"
  log "$name: started (pid $!)"
}

# stop_svc NAME: TERM its process group, up to 30 s, then KILL
stop_svc() {
  local name=$1 pid
  if ! alive "$name"; then rm -f "$RUN/$name.pid"; log "$name: not running"; return 0; fi
  pid=$(pid_of "$name")
  kill -TERM -- "-$pid" 2>/dev/null || kill -TERM "$pid" 2>/dev/null || true
  for _ in $(seq 60); do kill -0 "$pid" 2>/dev/null || break; sleep 0.5; done
  if kill -0 "$pid" 2>/dev/null; then
    kill -KILL -- "-$pid" 2>/dev/null || kill -KILL "$pid" 2>/dev/null || true
    log "$name: killed (didn't stop in 30 s)"
  else
    log "$name: stopped"
  fi
  rm -f "$RUN/$name.pid"
}

# wait_http NAME URL CODE: up to 60 s for URL to answer CODE; fails if the service exits
wait_http() {
  local name=$1 url=$2 want=$3 code
  for _ in $(seq 120); do
    code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 2 "$url" 2>/dev/null || true)
    if [ "$code" = "$want" ]; then log "$name: answers ($code) $url"; return 0; fi
    alive "$name" || { log "$name: exited; see $LOGS/$name.log"; return 1; }
    sleep 0.5
  done
  log "$name: no answer on $url within 60 s; see $LOGS/$name.log"
  return 1
}
