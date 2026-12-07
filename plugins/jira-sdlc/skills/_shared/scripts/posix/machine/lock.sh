# machine/lock.sh — the story machine's safety (stories-spec.md §12, invariant 7): sourced by repos.sh.
#
# The lock: a ref on the root's origin, refs/jsw/lock/<name> (a story's key, or `landing` for the project-wide
# landing lock), created atomically: `git push --force-with-lease=<ref>:` succeeds only when the ref doesn't
# exist yet, so two callers on two stations can't both hold it. The ref points at a commit (the empty tree)
# whose message names the holder and the time it was taken. A lock older than JST_LOCK_TTL seconds (default
# 600) is stale: it is taken over, again atomically (the lease names the stale commit), and reported on
# stderr. Release deletes the ref only while it is still ours; before that, it keeps the commit statuses this
# process posted in the ledger (refs/jsw/posted/<name>, below).
#
# The worktree lease: a run writes one when it starts working in a worktree and clears it when it ends
# (`repos.sh lease take|clear|show`, run in the worktree); advance never acts in a leased worktree. It is a
# file in the worktree's own git dir (`jsw-lease`), so every checkout of the project on this machine sees
# it; a lost run's lease is cleared by the app's liveness sweep, or by age (JST_LEASE_TTL, default 21600 s).
#
# Requires git and nothing else. bash 3.2-safe.

MLOCK_HELD="" MLOCK_SHA="" MLOCK_MORE=""   # the first lock taken, its commit; MLOCK_MORE: "<name> <sha>" lines after it

mlock_now() { date +%s; }
mlock_holder() { printf '%s' "${JSW_HOLDER:-$(id -un 2>/dev/null || echo someone)@$(hostname 2>/dev/null || echo host) pid $$}"; }
mlock_ttl() { local t; t=$(cfg JST_LOCK_TTL || true); case "$t" in ''|*[!0-9]*) t=600 ;; esac; printf '%s' "$t"; }
lease_ttl() { local t; t=$(cfg JST_LEASE_TTL || true); case "$t" in ''|*[!0-9]*) t=21600 ;; esac; printf '%s' "$t"; }

# mlock_take <name> — take refs/jsw/lock/<name> on the root's origin. 0 when taken (MLOCK_HELD, MLOCK_SHA for the
# first one; a second, the lander's `landing` while advance holds the story's, goes on MLOCK_MORE); 1 when someone else
# holds a fresh lock (MLOCK_ERR says who and since when), or the push failed.
MLOCK_ERR=""
mlock_take() {
  local name="$1" ref="refs/jsw/lock/$1" tree c old since holder age msg
  if [ "$MLOCK_HELD" = "$name" ] || printf '%s' "$MLOCK_MORE" | grep -q "^$name "; then return 0; fi   # ours already
  if [ -n "$MLOCK_HELD" ]; then
    mlock_one "$name" || return 1
    MLOCK_MORE="${MLOCK_MORE}$name $MLOCK_C
"; return 0
  fi
  mlock_one "$name" || return 1
  MLOCK_HELD=$name; MLOCK_SHA=$MLOCK_C
}

# mlock_one <name> — the atomic create (or the stale takeover) of one lock; its commit in MLOCK_C.
MLOCK_C=""
mlock_one() {
  local name="$1" ref="refs/jsw/lock/$1" tree c old since holder age msg hold
  tree=$(git -C "$ROOT" mktree </dev/null) || { MLOCK_ERR="git mktree failed"; return 1; }
  msg="jsw lock $name
holder=$(mlock_holder)
since=$(mlock_now)"
  c=$(printf '%s\n' "$msg" | git -C "$ROOT" commit-tree "$tree") || { MLOCK_ERR="git commit-tree failed"; return 1; }
  if $TMOUT_CMD git -C "$ROOT" push -q --force-with-lease="$ref:" origin "$c:$ref" 2>"$ERRF"; then
    MLOCK_C=$c; return 0
  fi
  # Held already: whose, and since when?
  old=$($TMOUT_CMD git -C "$ROOT" ls-remote origin "$ref" 2>/dev/null | awk '{ print $1; exit }')
  [ -n "$old" ] || { MLOCK_ERR="can't create $ref on origin: $(awk 'NF { print; exit }' "$ERRF")"; return 1; }
  $TMOUT_CMD git -C "$ROOT" fetch -q origin "+$ref:refs/jsw/seen/$name" 2>/dev/null
  # Its message read once, its exit checked (JSW-90): a lock that can't be read is never stale, and never no hold.
  msg=$(git -C "$ROOT" log -1 --format=%B "$old" 2>/dev/null) \
    || { MLOCK_ERR="$name is locked (refs/jsw/lock/$name), and who holds it can't be read: try again"; return 1; }
  since=$(printf '%s\n' "$msg" | sed -n 's/^since=//p')
  holder=$(printf '%s\n' "$msg" | sed -n 's/^holder=//p')
  hold=$(printf '%s\n' "$msg" | sed -n 's/^hold=//p')
  case "$since" in ''|*[!0-9]*) since=0 ;; esac
  age=$(( $(mlock_now) - since ))
  # A hold (below) is the story's own landing's to take over; any other waits for it, or for JST_QA_HOLD_TTL.
  if [ -n "$hold" ] && [ "$name" = landing ] && [ "$hold" = "$MLOCK_HOLD_FOR" ]; then :
  elif [ -n "$hold" ] && [ "$age" -le "$(qa_hold_ttl)" ]; then
    MLOCK_ERR="landing is held for $hold's QA (JST_STORY_QA_ON_REFRESH=hold) since ${age}s ago (refs/jsw/lock/landing): it lands first"
    return 1
  elif [ -z "$hold" ] && [ "$age" -le "$(mlock_ttl)" ]; then
    MLOCK_ERR="$name is locked by ${holder:-someone} since ${age}s ago (refs/jsw/lock/$name): another writer is on it; try again once it's done"
    return 1
  fi
  if $TMOUT_CMD git -C "$ROOT" push -q --force-with-lease="$ref:$old" origin "$c:$ref" 2>"$ERRF"; then
    if [ -n "$hold" ] && [ "$hold" = "$MLOCK_HOLD_FOR" ]; then :   # the story's own hold, now its landing's lock
    else printf 'repos: took over a stale lock on %s (%s, %ss old, JST_LOCK_TTL=%s)\n' "$name" "${holder:-someone}" "$age" "$(mlock_ttl)" >&2; fi
    MLOCK_C=$c; return 0
  fi
  MLOCK_ERR="$name: the stale lock moved while it was being taken over: try again"
  return 1
}

# The hold (JST_STORY_QA_ON_REFRESH=hold, stories-spec.md §10, JSW-90): at a story's Land, when development moved since its
# QA, the Land refreshes it and holds the project's landing lock for that story until it lands, so nothing else lands into
# development while QA runs again on the refreshed heads. The lock's message adds `hold=<STORY>`; it is never released by
# the process that took it, but by the story's own landing (MLOCK_HOLD_FOR=<STORY>: the lander takes it over as its own,
# and releases it as any lock), or once it is older than JST_QA_HOLD_TTL (default 86400 s): every other landing is
# refused meanwhile, naming the story.
MLOCK_HOLD_FOR=""
qa_hold_ttl() { local t; t=$(cfg JST_QA_HOLD_TTL || true); case "$t" in ''|*[!0-9]*) t=86400 ;; esac; printf '%s' "$t"; }

# mlock_hold <STORY> — take refs/jsw/lock/landing as a hold for <STORY>: 0 held (taken now, or already this story's), 1
# not (MLOCK_ERR: another landing or hold holds it, or the push failed).
mlock_hold() {
  local s="$1" ref="refs/jsw/lock/landing" tree c old msg since holder hold age
  tree=$(git -C "$ROOT" mktree </dev/null 2>"$ERRF") || { MLOCK_ERR="git mktree failed"; return 1; }
  msg="jsw lock landing
holder=$(mlock_holder)
since=$(mlock_now)
hold=$s"
  c=$(printf '%s\n' "$msg" | git -C "$ROOT" commit-tree "$tree" 2>"$ERRF") || { MLOCK_ERR="git commit-tree failed"; return 1; }
  $TMOUT_CMD git -C "$ROOT" push -q --force-with-lease="$ref:" origin "$c:$ref" 2>"$ERRF" && return 0
  old=$($TMOUT_CMD git -C "$ROOT" ls-remote origin "$ref" 2>/dev/null | awk '{ print $1; exit }')
  [ -n "$old" ] || { MLOCK_ERR="can't create $ref on origin: $(awk 'NF { print; exit }' "$ERRF")"; return 1; }
  $TMOUT_CMD git -C "$ROOT" fetch -q origin "+$ref:refs/jsw/seen/landing" 2>/dev/null \
    || { MLOCK_ERR="the landing lock can't be read: try again"; return 1; }
  msg=$(git -C "$ROOT" log -1 --format=%B "$old" 2>/dev/null) || { MLOCK_ERR="the landing lock can't be read: try again"; return 1; }
  hold=$(printf '%s\n' "$msg" | sed -n 's/^hold=//p')
  [ "$hold" != "$s" ] || return 0   # already held for this story
  since=$(printf '%s\n' "$msg" | sed -n 's/^since=//p')
  holder=$(printf '%s\n' "$msg" | sed -n 's/^holder=//p')
  case "$since" in ''|*[!0-9]*) since=0 ;; esac
  age=$(( $(mlock_now) - since ))
  if [ -n "$hold" ] && [ "$age" -le "$(qa_hold_ttl)" ]; then
    MLOCK_ERR="landing is held for $hold's QA (JST_STORY_QA_ON_REFRESH=hold) since ${age}s ago: it lands first"; return 1
  fi
  if [ -z "$hold" ] && [ "$age" -le "$(mlock_ttl)" ]; then
    MLOCK_ERR="landing is locked by ${holder:-someone} since ${age}s ago: try again once it's done"; return 1
  fi
  $TMOUT_CMD git -C "$ROOT" push -q --force-with-lease="$ref:$old" origin "$c:$ref" 2>"$ERRF" && return 0
  MLOCK_ERR="the landing lock moved while it was being taken: try again"; return 1
}

# mlock_drop <name> <sha> — delete one lock, only while it is still the one this process took.
mlock_drop() {
  $TMOUT_CMD git -C "$ROOT" push -q --force-with-lease="refs/jsw/lock/$1:$2" origin ":refs/jsw/lock/$1" 2>/dev/null \
    || printf 'repos: the lock on %s was no longer ours to release\n' "$1" >&2
}

# mlock_release_one <name> — release a lock taken after the first (the lander's `landing`), the first kept.
mlock_release_one() {
  local line
  line=$(printf '%s' "$MLOCK_MORE" | grep "^$1 " | head -1)
  [ -n "$line" ] || return 0
  mlock_drop "$1" "${line#* }"
  MLOCK_MORE=$(printf '%s' "$MLOCK_MORE" | grep -v "^$1 "; true)
  [ -z "$MLOCK_MORE" ] || MLOCK_MORE="$MLOCK_MORE
"
}

# mlock_release — keep what this process posted (the ledger, below, under the first lock's name), then delete every
# lock this process took, each only while it is still ours.
mlock_release() {
  local n s
  [ -n "$MLOCK_HELD" ] || return 0
  [ -z "$MLOCK_POSTED" ] || mledger_write "$MLOCK_HELD"
  while read -r n s; do [ -n "$n" ] && mlock_drop "$n" "$s"; done <<EOF
$MLOCK_MORE
EOF
  mlock_drop "$MLOCK_HELD" "$MLOCK_SHA"
  MLOCK_HELD="" MLOCK_SHA="" MLOCK_POSTED="" MLOCK_MORE=""
}

# The ledger (stories-spec.md §10, reads after writes): refs/jsw/posted/<name> on the root's origin, a commit (the
# empty tree, no parent) whose message lists the commit statuses posted under that lock, the last MLEDGER_KEEP of
# them, one `posted=<sha> <context> <id> <createdAt>` line each. GitHub can answer the old status right after a write;
# collect fetches the ledger with the root's one fetch, and decide reads a head whose posted status isn't visible yet
# (none, or an older createdAt) as unknown: read again, never acted on.
MLOCK_POSTED="" MLEDGER_KEEP=50
mlock_posted() { MLOCK_POSTED="${MLOCK_POSTED}posted=$*
"; }

# mledger_write <name> — the old ledger's lines and this process's, pushed over the old ledger (or none). A failure
# is said on stderr and changes nothing else: the statuses are posted; only a stale read can't be told from none.
mledger_write() {
  local ref="refs/jsw/posted/$1" old lines c
  old=$($TMOUT_CMD git -C "$ROOT" ls-remote origin "$ref" 2>/dev/null | awk '{ print $1; exit }')
  lines=""
  if [ -n "$old" ] && $TMOUT_CMD git -C "$ROOT" fetch -q origin "+$ref:$ref" 2>/dev/null; then
    lines=$(git -C "$ROOT" log -1 --format=%B "$old" 2>/dev/null | grep '^posted=')
  fi
  lines=$(printf '%s\n%s' "$lines" "$MLOCK_POSTED" | grep '^posted=' | tail -n "$MLEDGER_KEEP")
  c=$(printf 'jsw posted %s\n\n%s\n' "$1" "$lines" | git -C "$ROOT" commit-tree "$(git -C "$ROOT" mktree </dev/null)" 2>/dev/null) \
    && $TMOUT_CMD git -C "$ROOT" push -q --force-with-lease="$ref:$old" origin "$c:$ref" 2>/dev/null \
    || printf 'repos: what this run posted could not be kept in %s: a read right after it may not tell a stale answer from none\n' "$ref" >&2
}

# lease_file <worktree> — its jsw-lease, in the worktree's own git dir.
lease_file() { local g; g=$(git -C "$1" rev-parse --absolute-git-dir 2>/dev/null) || return 1; printf '%s/jsw-lease' "$g"; }

# lease_read <worktree> — "holder\tsince\tage\tstale" of its lease, nothing when it has none; 2 when its git dir can't
# be read (a failed read is never "no lease": JSW-89).
lease_read() {
  local f h s a
  f=$(lease_file "$1") || return 2
  [ -f "$f" ] || return 0
  h=$(sed -n 's/^holder=//p' "$f"); s=$(sed -n 's/^since=//p' "$f")
  case "$s" in ''|*[!0-9]*) s=0 ;; esac
  a=$(( $(mlock_now) - s ))
  if [ "$a" -gt "$(lease_ttl)" ]; then printf '%s\t%s\t%s\tyes\n' "$h" "$s" "$a"; else printf '%s\t%s\t%s\tno\n' "$h" "$s" "$a"; fi
}

# lease_held <worktree> — 0 when a run holds a fresh lease on it (its holder on stdout).
lease_held() {   # 0 held (its holder on stdout), 1 not, 2 can't tell
  local l
  l=$(lease_read "$1") || return 2
  [ -n "$l" ] || return 1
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
