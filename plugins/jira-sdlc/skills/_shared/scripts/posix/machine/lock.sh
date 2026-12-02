# machine/lock.sh — the story machine's safety (stories-spec.md §12, invariant 7): sourced by repos.sh.
#
# The lock: a ref on the root's origin, refs/jsw/lock/<name> (a story's key, or `landing` for the project-wide
# landing lock), created atomically: `git push --force-with-lease=<ref>:` succeeds only when the ref doesn't
# exist yet, so two callers on two stations can't both hold it. The ref points at a commit (the empty tree)
# whose message names the holder and the time it was taken. A lock older than JST_LOCK_TTL seconds (default
# 600) is stale: it is taken over, again atomically (the lease names the stale commit), and reported on
# stderr. Release deletes the ref only while it is still ours.
#
# The worktree lease: a run writes one when it starts working in a worktree and clears it when it ends
# (`repos.sh lease take|clear|show`, run in the worktree); advance never acts in a leased worktree. It is a
# file in the worktree's own git dir (`jsw-lease`), so every checkout of the project on this machine sees
# it; a lost run's lease is cleared by the app's liveness sweep, or by age (JST_LEASE_TTL, default 21600 s).
#
# Requires git and nothing else. bash 3.2-safe.

MLOCK_HELD="" MLOCK_SHA=""

mlock_now() { date +%s; }
mlock_holder() { printf '%s' "${JSW_HOLDER:-$(id -un 2>/dev/null || echo someone)@$(hostname 2>/dev/null || echo host) pid $$}"; }
mlock_ttl() { local t; t=$(cfg JST_LOCK_TTL || true); case "$t" in ''|*[!0-9]*) t=600 ;; esac; printf '%s' "$t"; }
lease_ttl() { local t; t=$(cfg JST_LEASE_TTL || true); case "$t" in ''|*[!0-9]*) t=21600 ;; esac; printf '%s' "$t"; }

# mlock_take <name> — take refs/jsw/lock/<name> on the root's origin. 0 when taken (MLOCK_HELD, MLOCK_SHA);
# 1 when someone else holds a fresh lock (MLOCK_ERR says who and since when), or the push failed.
MLOCK_ERR=""
mlock_take() {
  local name="$1" ref="refs/jsw/lock/$1" tree c old since holder age msg
  tree=$(git -C "$ROOT" mktree </dev/null) || { MLOCK_ERR="git mktree failed"; return 1; }
  msg="jsw lock $name
holder=$(mlock_holder)
since=$(mlock_now)"
  c=$(printf '%s\n' "$msg" | git -C "$ROOT" commit-tree "$tree") || { MLOCK_ERR="git commit-tree failed"; return 1; }
  if $TMOUT_CMD git -C "$ROOT" push -q --force-with-lease="$ref:" origin "$c:$ref" 2>"$ERRF"; then
    MLOCK_HELD=$name; MLOCK_SHA=$c; return 0
  fi
  # Held already: whose, and since when?
  old=$($TMOUT_CMD git -C "$ROOT" ls-remote origin "$ref" 2>/dev/null | awk '{ print $1; exit }')
  [ -n "$old" ] || { MLOCK_ERR="can't create $ref on origin: $(awk 'NF { print; exit }' "$ERRF")"; return 1; }
  $TMOUT_CMD git -C "$ROOT" fetch -q origin "+$ref:refs/jsw/seen/$name" 2>/dev/null
  since=$(git -C "$ROOT" log -1 --format=%B "$old" 2>/dev/null | sed -n 's/^since=//p')
  holder=$(git -C "$ROOT" log -1 --format=%B "$old" 2>/dev/null | sed -n 's/^holder=//p')
  case "$since" in ''|*[!0-9]*) since=0 ;; esac
  age=$(( $(mlock_now) - since ))
  if [ "$age" -le "$(mlock_ttl)" ]; then
    MLOCK_ERR="$name is locked by ${holder:-someone} since ${age}s ago (refs/jsw/lock/$name): another writer is on it; try again once it's done"
    return 1
  fi
  if $TMOUT_CMD git -C "$ROOT" push -q --force-with-lease="$ref:$old" origin "$c:$ref" 2>"$ERRF"; then
    printf 'repos: took over a stale lock on %s (%s, %ss old, JST_LOCK_TTL=%s)\n' "$name" "${holder:-someone}" "$age" "$(mlock_ttl)" >&2
    MLOCK_HELD=$name; MLOCK_SHA=$c; return 0
  fi
  MLOCK_ERR="$name: the stale lock moved while it was being taken over: try again"
  return 1
}

# mlock_release — delete the lock, only while it is still the one this process took.
mlock_release() {
  [ -n "$MLOCK_HELD" ] || return 0
  $TMOUT_CMD git -C "$ROOT" push -q --force-with-lease="refs/jsw/lock/$MLOCK_HELD:$MLOCK_SHA" origin ":refs/jsw/lock/$MLOCK_HELD" 2>/dev/null \
    || printf 'repos: the lock on %s was no longer ours to release\n' "$MLOCK_HELD" >&2
  MLOCK_HELD="" MLOCK_SHA=""
}

# lease_file <worktree> — its jsw-lease, in the worktree's own git dir.
lease_file() { local g; g=$(git -C "$1" rev-parse --absolute-git-dir 2>/dev/null) || return 1; printf '%s/jsw-lease' "$g"; }

# lease_read <worktree> — "holder\tsince\tage\tstale" of its lease, nothing when it has none.
lease_read() {
  local f h s a
  f=$(lease_file "$1") || return 0
  [ -f "$f" ] || return 0
  h=$(sed -n 's/^holder=//p' "$f"); s=$(sed -n 's/^since=//p' "$f")
  case "$s" in ''|*[!0-9]*) s=0 ;; esac
  a=$(( $(mlock_now) - s ))
  if [ "$a" -gt "$(lease_ttl)" ]; then printf '%s\t%s\t%s\tyes\n' "$h" "$s" "$a"; else printf '%s\t%s\t%s\tno\n' "$h" "$s" "$a"; fi
}

# lease_held <worktree> — 0 when a run holds a fresh lease on it (its holder on stdout).
lease_held() {
  local l
  l=$(lease_read "$1"); [ -n "$l" ] || return 1
  [ "$(printf '%s' "$l" | cut -f4)" = no ] || return 1
  printf '%s' "$l" | cut -f1
}

# v_lease — repos.sh lease take|clear|show [--holder <h>], in the worktree a run works in.
v_lease() {
  local wt f l h
  wt=$(git rev-parse --show-toplevel 2>/dev/null) || die_usage "lease runs inside a worktree of the project"
  [ "$(cd "$wt" && jst_root)" = "$wt" ] || wt=$(cd "$wt" && jst_root)
  f=$(lease_file "$wt") || die_usage "no git dir for $wt"
  h=${OPT_HOLDER:-$(mlock_holder)}
  case "$OPT_KEY" in
    take)
      l=$(lease_read "$wt")
      if [ -n "$l" ] && [ "$(printf '%s' "$l" | cut -f4)" = no ] && [ "$(printf '%s' "$l" | cut -f1)" != "$h" ]; then
        printf 'error=%s is leased by %s since %ss ago: a run is working in it\n' "$wt" "$(printf '%s' "$l" | cut -f1)" "$(printf '%s' "$l" | cut -f3)"; exit 1
      fi
      printf 'holder=%s\nsince=%s\n' "$h" "$(mlock_now)" > "$f"
      printf 'lease=%s\nholder=%s\n' "$wt" "$h" ;;
    clear)
      rm -f "$f"; printf 'cleared=%s\n' "$wt" ;;
    show)
      l=$(lease_read "$wt")
      if [ -z "$l" ]; then printf 'lease=none\n'
      else printf 'lease=%s\nholder=%s\nage=%s\nstale=%s\n' "$wt" "$(printf '%s' "$l" | cut -f1)" "$(printf '%s' "$l" | cut -f3)" "$(printf '%s' "$l" | cut -f4)"; fi ;;
  esac
  exit 0
}
