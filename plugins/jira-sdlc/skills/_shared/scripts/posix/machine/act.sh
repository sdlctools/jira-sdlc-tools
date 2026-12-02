# machine/act.sh — the story machine's verbs (stories-spec.md §5, §12): sourced by repos.sh.
#
#   next <KEY>     collect, decide, print one issue's state and next action (contracts/repos-next.txt)
#   story <KEY>    the same for a story, its features, its waits and findings (contracts/repos-story.txt)
#   advance <KEY>  collect, decide, then, under the story's lock, perform every due who=script action whose
#                  command exists at this step of the build (§17 step 2): cut the story's branch, cut a ready
#                  feature (its branch from the current story branch, its worktree, its members), cut the
#                  story's worktree for QA (from origin's story branch, never a stale local one), and correct
#                  a feature's parentbranch cache from Jira. It reads again after acting, up to three rounds,
#                  so a feature that became ready is cut in the same run. Refresh, records, the lander and the
#                  Jira reconcile are added by the steps that build them: until then advance names them in
#                  `remains=`. An unknown read changes nothing (exit 4); a held lock changes nothing (exit 1).
#
# advance prints `did=<what> <KEY> <detail>` per action taken, then `remains=<KEY> <state> <action> <who>`
# per action left for someone else (who=model, user, or a script step not built yet), then
# `state=<the issue's state after it>`; error=<reason> and exit 1 when refused. It acts only through
# git and origin; nothing here writes to Jira.

MACHINE_JQ="$SC_DIR/machine/decide.jq"

mc_requires() {
  command -v jq >/dev/null 2>&1 || die_usage "jq is required (the machine's decide is jq): install it"
  merge_tree_ok || die_usage "git $(git_version) is too old: the machine needs 2.38 or later (merge-tree --write-tree)"
}

mc_scratch() { MC_DIR=$(mktemp -d "${TMPDIR:-/tmp}/repos-machine.XXXXXX"); }

# mc_read <KEY> <verb> — collect into $MC_DIR/facts.json; refusals end the run with error=, exit 1.
mc_read() {
  mc_collect "$1" "$2"
  [ -z "$MC_REFUSE" ] || { printf 'error=%s\n' "$MC_REFUSE"; exit 1; }
  # JSW_MACHINE_FACTS=<file>: a copy of the facts, for a fixture or a bug report.
  [ -z "${JSW_MACHINE_FACTS:-}" ] || cp "$MC_DIR/facts.json" "$JSW_MACHINE_FACTS"
}

# mc_render <view> — decide's answer as the contract's text; the exit= line becomes the exit code.
mc_render() {
  local out rc
  out=$(jq -r -f "$MACHINE_JQ" --arg view "$1" "$MC_DIR/facts.json") || { echo "repos: decide failed (a bug: JSW_MACHINE_FACTS=<file> keeps the facts)" >&2; exit 7; }
  rc=$(printf '%s\n' "$out" | tail -n 1 | sed -n 's/^exit=//p')
  printf '%s\n' "$out" | sed '$d'
  exit "${rc:-7}"
}

v_next()  { mc_requires; mc_scratch; mc_read "$OPT_KEY" next;  mc_render next; }
v_story() { mc_requires; mc_scratch; mc_read "$OPT_KEY" story; mc_render story; }

# --- advance's acts: each idempotent, each run only when decide said so ------------------------------------

ACT_DID=""
act_did() { ACT_DID="${ACT_DID}did=$*
"; }

# act_local_branch <branch> — the local branch at origin's tip: created when missing, moved when it is
# behind (never when it has commits origin lacks: refused). The audit's bug was a worktree started on a
# stale local story branch (§2): this is the fix, for every cut advance makes.
act_local_branch() {
  local b="$1" o
  o=$(git -C "$ROOT" rev-parse -q --verify "refs/remotes/origin/$b") || fail "origin has no $b"
  if ! git -C "$ROOT" rev-parse -q --verify "refs/heads/$b" >/dev/null; then
    git -C "$ROOT" branch -q --track "$b" "refs/remotes/origin/$b" 2>"$ERRF" || fail "can't create $b: $(awk 'NF{print; exit}' "$ERRF")"
    return 0
  fi
  [ "$(git -C "$ROOT" rev-parse "refs/heads/$b")" != "$o" ] || return 0
  git -C "$ROOT" merge-base --is-ancestor "refs/heads/$b" "$o" \
    || fail "the local $b has commits origin/$b lacks: push or drop them, then advance again"
  if git -C "$ROOT" worktree list --porcelain | grep -qxF "branch refs/heads/$b"; then
    fail "the local $b is behind origin/$b and checked out in a worktree: pull it there, then advance again"
  fi
  git -C "$ROOT" branch -q -f "$b" "$o" 2>"$ERRF" || fail "can't move $b to origin's: $(awk 'NF{print; exit}' "$ERRF")"
}

# act_cut_story <STORY> — the story's branch in the root, from origin/<base> (R1 is step 3c's).
act_cut_story() {
  local s="$1" summary b
  summary=$(jq -r --arg k "$s" '.jira.issues[] | select(.key == $k) | .summary' "$MC_DIR/facts.json")
  b="feature/$s-$(slugify "$summary")"
  mc_tip "$ROOT" "$BASE_BRANCH" >/dev/null || fail "origin has no $BASE_BRANCH"
  git -C "$ROOT" rev-parse -q --verify "refs/heads/$b" >/dev/null || git -C "$ROOT" branch -q --no-track "$b" "refs/remotes/origin/$BASE_BRANCH" 2>"$ERRF" \
    || fail "can't create $b: $(awk 'NF{print; exit}' "$ERRF")"
  git -C "$ROOT" push -q -u origin "$b" 2>"$ERRF" || fail "created $b, but the push failed: $(awk 'NF{print; exit}' "$ERRF")"
  git -C "$ROOT" config "branch.$b.parentbranch" "$BASE_BRANCH"
  act_did "cut $s $b"
}

# act_cut_feature <FEATURE> <story-branch> — its branch from origin's story branch (pushed), its worktree,
# the story's members provisioned in it.
act_cut_feature() {
  local f="$1" sb="$2" summary b wt members="" m
  summary=$(jq -r --arg k "$f" '.jira.issues[] | select(.key == $k) | .summary' "$MC_DIR/facts.json")
  b=$(jq -r --arg k "$f" '[.repos[] | select(.role == "root") | .branches[] | select(.key == $k and .tip != null) | .name] | first // ""' "$MC_DIR/facts.json")
  if [ -z "$b" ]; then
    b="${sb%%/*}/$f-$(slugify "$summary")"
    git -C "$ROOT" rev-parse -q --verify "refs/heads/$b" >/dev/null || git -C "$ROOT" branch -q --no-track "$b" "refs/remotes/origin/$sb" 2>"$ERRF" \
      || fail "can't create $b: $(awk 'NF{print; exit}' "$ERRF")"
    git -C "$ROOT" push -q -u origin "$b" 2>"$ERRF" || fail "created $b, but the push failed: $(awk 'NF{print; exit}' "$ERRF")"
  else
    act_local_branch "$b"
  fi
  git -C "$ROOT" config "branch.$b.parentbranch" "$sb"
  members=$(jq -r '[.repos[] | select(.role == "member" and .ok and .story_branch != null) | .repo] | join(" ")' "$MC_DIR/facts.json")
  wt=$(cut_worktree "$b" "$f")
  if [ -n "$(jq -r '[.repos[] | select(.role == "member")] | length' "$MC_DIR/facts.json" | grep -v '^0$')" ]; then
    m=$(cut_provision "$wt" "$members")
  fi
  act_did "cut $f $b worktree=$wt${m:+ members=$m}"
}

# act_story_worktree <STORY> <story-branch> — the story's worktree for QA, on origin's story branch.
act_story_worktree() {
  local s="$1" sb="$2" wt m=""
  act_local_branch "$sb"
  git -C "$ROOT" config "branch.$sb.parentbranch" "$BASE_BRANCH"
  wt=$(cut_worktree "$sb" "$s")
  if [ "$(jq -r '[.repos[] | select(.role == "member")] | length' "$MC_DIR/facts.json")" != 0 ]; then m=$(cut_provision "$wt" ""); fi
  act_did "cut $s $sb worktree=$wt${m:+ members=$m}"
}

# act_round — one pass: decide, then every due script action this step has. Prints how many it took.
act_round() {
  local d sk sb st ac f n=0 b pb
  d=$(jq -c -f "$MACHINE_JQ" --arg view decision "$MC_DIR/facts.json") || fail "decide failed (a bug: JSW_MACHINE_FACTS=<file> keeps the facts)"
  ACT_DECISION=$d
  case "$(printf '%s' "$d" | jq -r .state)" in unknown) return 4 ;; esac
  [ "$(printf '%s' "$d" | jq -r '.kind')" = single ] && { ACT_N=0; return 0; }
  sk=$(printf '%s' "$d" | jq -r '.story_read.story'); sb=$(printf '%s' "$d" | jq -r '.story_read.branch // ""')
  st=$(printf '%s' "$d" | jq -r '.story_read.state'); ac=$(printf '%s' "$d" | jq -r '.story_read.action // ""')
  [ "$(printf '%s' "$d" | jq -r '.story_read.state')" != unknown ] || return 4
  if [ "$st" = planned ] && [ "$ac" = cut ]; then act_cut_story "$sk"; n=$((n + 1)); ACT_N=$n; return 0; fi
  # A feature's parentbranch is a cache of its Jira parent's branch (gap 9): corrected, never trusted.
  while IFS=$'\t' read -r f b; do
    [ -n "$b" ] && [ -n "$sb" ] || continue
    pb=$(git -C "$ROOT" config "branch.$b.parentbranch" 2>/dev/null || true)
    if git -C "$ROOT" rev-parse -q --verify "refs/heads/$b" >/dev/null && [ "$pb" != "$sb" ]; then
      git -C "$ROOT" config "branch.$b.parentbranch" "$sb"; act_did "parentbranch $f $b ${pb:-unset} -> $sb"
    fi
  done <<EOF
$(printf '%s' "$d" | jq -r '.story_read.features[] | select(.branch != null) | [.key, .branch] | @tsv')
EOF
  for f in $(printf '%s' "$d" | jq -r '.story_read.features[] | select(.state == "ready" and .action == "cut") | .key'); do
    act_cut_feature "$f" "$sb"; n=$((n + 1))
  done
  if [ "$st" = qa ] && [ "$ac" = cut ]; then act_story_worktree "$sk" "$sb"; n=$((n + 1)); fi
  ACT_N=$n
}

ACT_DECISION="" ACT_N=0
v_advance() {
  local key lock round rc d
  mc_requires; mc_scratch
  mc_read "$OPT_KEY" advance
  lock=$(jq -r '.story // .key' "$MC_DIR/facts.json")
  jq -e '.jira.ok and ([.repos[] | select(.ok | not)] | length == 0)' "$MC_DIR/facts.json" >/dev/null \
    || { printf 'error=%s: read again (an unknown read changes nothing)\n' "$(jq -r -f "$MACHINE_JQ" --arg view decision "$MC_DIR/facts.json" | jq -r .reason)"; exit 4; }
  mlock_take "$lock" || { printf 'error=%s\n' "$MLOCK_ERR"; exit 1; }
  for round in 1 2 3; do
    act_round; rc=$?
    [ "$rc" -eq 0 ] || { mlock_release; printf '%s' "$ACT_DID"; printf 'error=%s: read again (an unknown read changes nothing)\n' "$(printf '%s' "$ACT_DECISION" | jq -r '.story_read.reason // .reason')"; exit 4; }
    [ "$ACT_N" -gt 0 ] || break
    mc_collect "$OPT_KEY" advance
  done
  mlock_release
  d=$ACT_DECISION
  printf '%s' "$ACT_DID"
  printf '%s' "$d" | jq -r '
    (if .story_read then
       ([.story_read | select(.action != "-") | "remains=\(.story) \(.state) \(.action) \(.who)"]
        + [.story_read.features[] | select(.action != "-") | "remains=\(.key) \(.state) \(.action) \(.who)"])
     else [select(.action != "-") | "remains=\(.key) \(.state) \(.action) \(.who)"] end)[]'
  printf 'state=%s\n' "$(printf '%s' "$d" | jq -r .state)"
  exit 0
}
