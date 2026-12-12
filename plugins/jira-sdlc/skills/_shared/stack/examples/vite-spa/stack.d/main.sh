# stack.d/main.sh: the main checkout's verbs of the stack contract (version 2): clone, discard and update.
# Sourced by ./stack after lib.sh and read_conf, never run. Generic: git, .gitmodules (a workspace's members) and the
# instance verbs; a project copies it unchanged. What only the project knows, update asks of ./stack:
#
#   SERVICES                         its services, in start order (a restart's order)
#   update_needs <repo> <files>      the services the change needs restarted, space-separated on stdout
#                                    (<repo> is . or a member's path; <files> the changed paths, one per line)
#   update_install <repo> <files>    install what the change brings (dependencies); report on stderr; 1 failed
#   update_migrate                   migrate the main checkout's data; report on stderr; 1 failed (nothing: return 0)
#   update_running <svc>             0 when <svc> runs from the main checkout (./stack's own PID file)
#   update_busy <svc>                what <svc> runs that a restart would kill, on stdout: 0 idle, 3 busy, 4 can't tell
#   update_restart <svc>             restart <svc> in the main checkout; 1 failed
#
# Each verb's progress goes to stderr, with the contract's step markers; its last stdout line is its JSON. ./stack
# calls main_verb <verb> <args…> when the verb is clone, discard or update. Needs HERE (the checkout ./stack is in),
# INSTANCE (set when --instance was given), NAME_PREFIX and PLAYGROUND_RANGE (read_conf), main_worktree and refuse
# (lib.sh).

# js <text>: a JSON string.
js() { local s=${1//\\/\\\\}; s=${s//\"/\\\"}; s=${s//$'\t'/ }; printf '"%s"' "${s//$'\n'/ }"; }
mark() { printf '::step::%s\n' "$1" >&2; }
mark_failed() { printf '::step-failed::%s (exit %s)\n' "$1" "$2" >&2; }

MAIN_STATE="${XDG_STATE_HOME:-$HOME/.local/state}/$NAME_PREFIX"   # the instance homes: i<N>/owner names its checkout
PG_NAME_RE='^[a-z0-9]+(-[a-z0-9]+)*$'

main_members() { git -C "$HERE" config -f "$HERE/.gitmodules" --get-regexp '\.path$' 2>/dev/null | awk '{print $2}'; }
main_checked_out() { [ -e "$HERE/$1/.git" ]; }

main_only() {
  [ -z "${INSTANCE:-}" ] || refuse "$1 is for the main checkout; it takes no --instance"
  [ "$(readlink -f "$(main_worktree "$HERE")")" = "$(readlink -f "$HERE")" ] \
    || refuse "$1 is for the main checkout ($(main_worktree "$HERE")); this is a worktree"
}

pg_name() {
  [ -n "$1" ] || refuse "usage: ./stack $2 <name>"
  [[ $1 =~ $PG_NAME_RE ]] && [ "${#1}" -le 50 ] \
    || refuse "invalid name '$1': lowercase letters, digits and single hyphens, starting and ending with a letter or digit, 50 characters at most"
}

# main_worktrees_dir: CF_WORKTREES_DIR, else WORKTREES_DIR (relative to the main checkout), else <main checkout>-worktrees.
main_worktrees_dir() {
  local d=${CF_WORKTREES_DIR:-${WORKTREES_DIR:-}}
  [ -n "$d" ] || d="$HERE-worktrees"
  case $d in /*) ;; *) d="$HERE/$d" ;; esac
  printf '%s' "$d"
}

# main_instance_of <path>: the N whose home's owner file names it, if any. main_free_n [after]: PLAYGROUND_RANGE's
# lowest N above <after> with no owner file.
main_instance_of() {
  local f real
  real=$(readlink -f "$1" 2>/dev/null || echo "$1")
  for f in "$MAIN_STATE"/i*/owner; do
    [ -f "$f" ] && [ "$(head -1 "$f")" = "$real" ] && { f=${f%/owner}; echo "${f##*/i}"; return 0; }
  done
  return 0
}
main_free_n() {
  local n lo=${PLAYGROUND_RANGE%-*} hi=${PLAYGROUND_RANGE#*-}
  for ((n = lo; n <= hi; n++)); do
    [ "$n" -gt "${1:-0}" ] && [ ! -e "$MAIN_STATE/i$n/owner" ] && { echo "$n"; return 0; }
  done
  return 1
}

# main_remote_has <dir> <branch>: 0 origin has it, 1 not, 2 can't tell.
main_remote_has() {
  local rc=0
  git -C "$1" ls-remote --exit-code --heads origin "refs/heads/$2" >/dev/null 2>&1 || rc=$?
  case $rc in 0) return 0 ;; 2) return 1 ;; *) return 2 ;; esac
}

# --- clone <name> [--base <b>] ----------------------------------------------------------------------------------

# main_make <base> <branch> <worktree>: the worktree on <branch> from origin/<base>, then each member on it from
# origin/<its .gitmodules branch> (else <base>). 1 at the first failure (the caller takes it all back).
main_make() {
  local base=$1 branch=$2 wt=$3 m mb
  git -C "$HERE" fetch -q origin "+refs/heads/$base:refs/remotes/origin/$base" || return 1
  git -C "$HERE" worktree add -q --no-track -b "$branch" "$wt" "refs/remotes/origin/$base" || return 1
  git -C "$wt" submodule update -q --init --recursive || return 1
  for m in $(main_members); do
    mb=$(git -C "$HERE" config -f "$HERE/.gitmodules" "submodule.$m.branch" || echo "$base")
    git -C "$wt/$m" fetch -q origin "+refs/heads/$mb:refs/remotes/origin/$mb" || return 1
    git -C "$wt/$m" switch -q --no-track -c "$branch" "refs/remotes/origin/$mb" || return 1
  done
}

main_clone() {
  local name="" base="" wtdir wt branch m n rc after
  while [ $# -gt 0 ]; do
    case $1 in
      --base) [ $# -ge 2 ] || refuse "--base needs a branch"; base=$2; shift 2 ;;
      -*) refuse "clone: unknown option $1 (./stack clone <name> [--base <b>])" ;;
      *) [ -z "$name" ] || refuse "clone takes one name"; name=$1; shift ;;
    esac
  done
  pg_name "$name" clone
  branch="playground/$name"
  [ -n "$base" ] || base=$(git -C "$HERE" branch --show-current)
  [ -n "$base" ] || refuse "the main checkout is on a detached HEAD: pass --base <b>"
  wtdir=$(main_worktrees_dir)
  [ -d "$wtdir" ] || refuse "the worktrees folder $wtdir doesn't exist: create it, or set CF_WORKTREES_DIR (or WORKTREES_DIR in stack.d/resources.conf)"
  wt="$wtdir/worktree-playground-$name"
  [ ! -e "$wt" ] || refuse "$wt already exists: pick another name, or discard that playground"
  for m in . $(main_members); do
    [ "$m" = . ] || main_checked_out "$m" || refuse "$m isn't checked out in the main checkout (git submodule update --init $m)"
    ! git -C "$HERE/$m" show-ref -q --verify "refs/heads/$branch" || refuse "the branch $branch already exists in $m"
    rc=0; main_remote_has "$HERE/$m" "$branch" || rc=$?
    case $rc in 0) refuse "the branch $branch already exists on $m's origin" ;; 2) refuse "can't read $m's origin" ;; esac
  done
  n=$(main_free_n) || refuse "no free instance in PLAYGROUND_RANGE $PLAYGROUND_RANGE: discard a playground first"

  # The worktree, then each member on the branch from origin/<its .gitmodules branch>; a failure takes it all back.
  mark "Make the worktree"
  if ! main_make "$base" "$branch" "$wt" >&2; then
    git -C "$HERE" worktree remove --force "$wt" >/dev/null 2>&1 || { rm -rf "$wt"; git -C "$HERE" worktree prune >/dev/null 2>&1; }
    git -C "$HERE" branch -q -D "$branch" >/dev/null 2>&1 || true
    mark_failed "Make the worktree" 1; return 1
  fi
  # The instance: its bootstrap records N (the owner file); one taken meanwhile (exit 3) moves on to the next free N.
  while :; do
    mark "Bootstrap instance $n"
    rc=0; (cd "$wt" && ./stack bootstrap --instance "$n") >&2 || rc=$?
    [ "$rc" = 3 ] || break
    after=$n; n=$(main_free_n "$after") || { rc=2; log "refused: no free instance in PLAYGROUND_RANGE $PLAYGROUND_RANGE"; break; }
  done
  [ "$rc" = 0 ] || mark_failed "Bootstrap instance $n" "$rc"
  printf '{"playground": {"name": %s, "path": %s, "branch": %s, "instance": %s}}\n' "$(js "$name")" "$(js "$wt")" "$(js "$branch")" "$n"
  [ "$rc" = 0 ] || return 1
}

# --- discard <name> [--confirm] -------------------------------------------------------------------------------

# main_lost <dir> <the root?>: "<uncommitted> <unpushed>" of a repo (the root's member pointers aren't its own work).
main_lost() {
  local u p
  if [ "$2" = 1 ]; then u=$(git -C "$1" status --porcelain --ignore-submodules=all | grep -c . || true)
  else u=$(git -C "$1" status --porcelain | grep -c . || true); fi
  p=$(git -C "$1" rev-list --count HEAD --not --remotes 2>/dev/null || echo 0)
  echo "$u $p"
}

main_discard() {
  local name="" confirm="" wt n m dir u p rc any="" sep="" out branch expect
  while [ $# -gt 0 ]; do
    case $1 in
      --confirm) confirm=1; shift ;;
      -*) refuse "discard: unknown option $1 (./stack discard <name> [--confirm])" ;;
      *) [ -z "$name" ] || refuse "discard takes one name"; name=$1; shift ;;
    esac
  done
  pg_name "$name" discard
  branch="playground/$name"
  wt=$(git -C "$HERE" worktree list --porcelain | awk -v b="branch refs/heads/$branch" '/^worktree /{w=substr($0,10)} $0==b{print w; exit}')
  expect="$(main_worktrees_dir)/worktree-playground-$name"
  [ -n "$wt" ] || [ ! -d "$expect" ] \
    || refuse "$expect is on $(git -C "$expect" branch --show-current 2>/dev/null || echo '?'), not $branch: no longer only a playground"
  for m in $(main_members); do
    [ -n "$wt" ] && [ -e "$wt/$m/.git" ] || continue
    [ "$(git -C "$wt/$m" branch --show-current)" = "$branch" ] \
      || refuse "$m in $wt is on $(git -C "$wt/$m" branch --show-current || echo '?'), not $branch: no longer only a playground"
  done
  n=$(main_instance_of "${wt:-$expect}")

  # What would be lost: per repo of the worktree; with none, the branch left in the main checkout.
  out='{"would_lose": {'
  if [ -n "$wt" ]; then
    for m in . $(main_members); do
      dir="$wt/$m"; [ "$m" = . ] && dir=$wt
      [ "$m" = . ] || [ -e "$dir/.git" ] || continue
      read -r u p <<<"$(main_lost "$dir" "$([ "$m" = . ] && echo 1 || echo 0)")"
      [ "$u" = 0 ] && [ "$p" = 0 ] && continue
      any=1; out+="$sep$(js "$m"): {\"uncommitted\": $u, \"unpushed\": $p}"; sep=", "
      [ "$p" = 0 ] || log "would lose, in $m: $p commit(s) on no remote"
      [ "$u" = 0 ] || log "would lose, in $m: $u uncommitted path(s)"
    done
  elif git -C "$HERE" show-ref -q --verify "refs/heads/$branch"; then
    p=$(git -C "$HERE" rev-list --count "$branch" --not --remotes)
    [ "$p" = 0 ] || { any=1; out+="\".\": {\"uncommitted\": 0, \"unpushed\": $p}"; log "would lose, in .: $p commit(s) on no remote"; }
  fi
  if [ -n "$any" ] && [ -z "$confirm" ]; then
    log "refused: discarding $name loses the work above; ./stack discard $name --confirm discards it anyway"
    printf '%s}}\n' "$out"; return 3
  fi

  if [ -n "$n" ]; then
    # The worktree's own ./stack (its code made the instance); with the worktree gone, the main checkout's tears the
    # orphan down. The owner file goes with the teardown; one an older stack left behind goes here.
    dir=${wt:-$HERE}
    mark "Stop instance $n"
    (cd "$dir" && ./stack stop --instance "$n") >&2 || { rc=$?; mark_failed "Stop instance $n" "$rc"; return 1; }
    mark "Tear down instance $n"
    (cd "$dir" && ./stack teardown --instance "$n") >&2 || { rc=$?; mark_failed "Tear down instance $n" "$rc"; return 1; }
    [ "$(head -1 "$MAIN_STATE/i$n/owner" 2>/dev/null)" != "$(readlink -f "${wt:-$expect}" 2>/dev/null || echo "${wt:-$expect}")" ] \
      || rm -f "$MAIN_STATE/i$n/owner"
  fi
  if [ -n "$wt" ]; then
    mark "Remove the worktree"
    git -C "$HERE" worktree remove --force "$wt" >&2 || { mark_failed "Remove the worktree" 1; return 1; }
  fi
  mark "Delete the branches"
  for m in . $(main_members); do
    [ "$m" = . ] || main_checked_out "$m" || continue
    ! git -C "$HERE/$m" show-ref -q --verify "refs/heads/$branch" \
      || git -C "$HERE/$m" branch -q -D "$branch" >&2 || { mark_failed "Delete the branches" 1; return 1; }
  done
  printf '{"discarded": {"name": %s, "path": %s, "instance": %s}}\n' "$(js "$name")" \
    "$([ -n "$wt" ] && js "$wt" || echo null)" "${n:-null}"
}

# --- update ----------------------------------------------------------------------------------------------------

# Fetch, decide, then pull: a busy service stops it before anything moves. Exit 0 updated; 1 a step failed; 3 busy;
# 4 can't tell.
main_update() {
  local r dir branch before after files errs=0 said rc s
  local -a pull=() need=() moved=() restarted=()
  local -A from=() to=() changed=() skipped=()
  for r in . $(main_members); do
    dir="$HERE/$r"
    [ "$r" = . ] || main_checked_out "$r" || continue
    if [ -n "$(git -C "$dir" status --porcelain --untracked-files=no --ignore-submodules=all)" ]; then
      skipped[$r]="uncommitted changes"; log "  $r: skipped, uncommitted changes"; continue
    fi
    branch=$(git -C "$dir" branch --show-current)
    [ -n "$branch" ] || { skipped[$r]="detached HEAD"; log "  $r: skipped, detached HEAD"; continue; }
    git -C "$dir" rev-parse -q --verify '@{u}' >/dev/null 2>&1 \
      || { skipped[$r]="no upstream branch"; log "  $r ($branch): skipped, no upstream branch"; continue; }
    if ! git -C "$dir" fetch -q --no-recurse-submodules 2>/dev/null; then
      skipped[$r]="fetch failed"; errs=$((errs + 1)); log "  $r: fetch failed"; continue
    fi
    before=$(git -C "$dir" rev-parse HEAD) after=$(git -C "$dir" rev-parse '@{u}')
    [ "$before" != "$after" ] || { log "  $r ($branch): up to date"; continue; }
    git -C "$dir" merge-base --is-ancestor "$before" "$after" \
      || { skipped[$r]="diverged from its upstream"; log "  $r ($branch): skipped, diverged"; continue; }
    files=$(git -C "$dir" diff --name-only "$before" "$after")
    from[$r]=$before to[$r]=$after changed[$r]=$files; pull+=("$r")
    log "  $r ($branch): $(git -C "$dir" rev-list --count "$before..$after") new commit(s)"
    # shellcheck disable=SC2207
    need+=($(update_needs "$r" "$files"))
  done

  # Decide before anything moves: a restart the new code needs, of a service running work it would kill.
  for s in $SERVICES; do
    [[ " ${need[*]} " == *" $s "* ]] && update_running "$s" || continue
    rc=0; said=$(update_busy "$s") || rc=$?
    case $rc in
      0) ;;
      3) log "$s runs work a restart would kill: $said; nothing pulled"; printf '{"busy": {%s: %s}}\n' "$(js "$s")" "$(js "$said")"; return 3 ;;
      *) log "what $s runs can't be read: $said; nothing pulled"; printf '{"busy": {%s: null}}\n' "$(js "$s")"; return 4 ;;
    esac
  done

  for r in "${pull[@]}"; do
    mark "Pull $r"
    if git -C "$HERE/$r" -c submodule.recurse=false merge -q --ff-only "${to[$r]}" >&2; then moved+=("$r")
    else mark_failed "Pull $r" 1; errs=$((errs + 1)); fi
  done
  for r in "${moved[@]}"; do
    mark "Install $r"
    update_install "$r" "${changed[$r]}" >&2 || { mark_failed "Install $r" 1; errs=$((errs + 1)); }
  done
  mark "Migrate"
  if ! update_migrate >&2; then
    mark_failed "Migrate" 1; errs=$((errs + 1))
  else
    for s in $SERVICES; do
      [[ " ${need[*]} " == *" $s "* ]] && update_running "$s" || continue
      mark "Restart $s"
      if update_restart "$s" >&2; then restarted+=("$s"); else mark_failed "Restart $s" 1; errs=$((errs + 1)); fi
    done
  fi

  local sep="" o='{"updated": {"repos": {'
  for r in "${moved[@]}"; do o+="$sep$(js "$r"): {\"from\": $(js "${from[$r]:0:7}"), \"to\": $(js "${to[$r]:0:7}")}"; sep=", "; done
  o+='}, "skipped": {'; sep=""
  for r in "${!skipped[@]}"; do o+="$sep$(js "$r"): $(js "${skipped[$r]}")"; sep=", "; done
  o+='}, "restarted": ['; sep=""
  for s in "${restarted[@]}"; do o+="$sep$(js "$s")"; sep=", "; done
  printf '%s]}}\n' "$o"
  [ "$errs" = 0 ]
}

# main_verb <clone|discard|update> <args…>: the verb, in the main checkout only.
main_verb() {
  local verb=$1; shift
  main_only "$verb"
  set +e
  case $verb in
    clone) main_clone "$@" ;;
    discard) main_discard "$@" ;;
    update) main_update "$@" ;;
  esac
}
