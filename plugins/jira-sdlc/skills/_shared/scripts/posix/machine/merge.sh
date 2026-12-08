# machine/merge.sh — the user's merge, Land and relink (stories-spec.md §11, D7, D12, D16; JSW-91): sourced by repos.sh,
# run only through user.sh (contracts/user-commands.txt), which sets JSW_USER_SH for the call: no skill pre-approves
# user.sh, so a merge is always a permission the user grants (a prompt in a terminal; inside an app run user.sh refuses).
#
#   merge <KEY> --role <role> [--land]
#       Merge KEY's PR set (an issue's, or a feature's into its story's branch) in the machine's order, only what a jsw/review
#       success covers: each PR pinned to the head the read saw (gh pr merge --match-head-commit), so a push since is
#       refused by GitHub. Read in full first (next's read: CI included), on a complete read only, under the project's
#       landing lock (a QA hold refuses it as it refuses the lander, item 254's end of a landed story's hold included):
#         approved, merging   the member PRs first, in the project's member order, then (with members) the lander, then
#                             the root's PR (the landing PR) last; read again after each step
#         landing             the lander (machine/land.sh), as advance runs it: a crash after the member merges finished
#         merged              nothing to do: said, exit 0 (a re-run)
#         anything else       refused, nothing merged: a head no jsw/review success covers is named
#       A CI gate (JST_CI_REQUIRED, JST_CI_REQUIRED_FEATURES) pending on a head: stopped there, "merge again once it
#       passes". A story's merge is its Land: --land, never a plain merge.
#       --land (user.sh land <STORY>): the story's Land: R5 first when development moved under its open PRs (land_r5, in
#       every layout: a single repo's Land takes JST_STORY_QA_ON_REFRESH=hold's hold too, item 251), then its QA gate
#       (JST_QA: passed, the override, failed but reported, or off) and its approval, then as merge. A Land that has merged
#       the story ends the story's hold. R5 that refreshed ends the call there when QA is due again (hold, keep-if-clean
#       over a conflict): `state=qa`, exit 0.
#   relink <B> --drop <A> | --add <A> --role <role>
#       B depends on A (Jira's "Blocks" link: A blocks B), removed or added; B's state after (D12: the user takes a feature
#       out of a story, or re-points a dependency).
#
# Output: key= (story= with --land), then landing=<id> <user|policy> through the app's landing, refreshed= and qa= with
# --land, merged=<repo> <slug>#<n> <merge commit, 12 hex> per PR merged by this call, landed=<the lander's commit, 12
# hex> or -, then, once the set has merged, advance's did= and notice= lines (ready for Done, a hold released and
# the next features cut at once, JSW-92), state= after; error=<reason> with exit 1 refused (nothing more merged), 4
# unknown (a read that wasn't complete: nothing done). What merged before a refusal is listed. A CI gate that stopped it
# says ci=pending|red <slug>#<n> <head, 12 hex> before its error= (the app's CI wait reads the field, never the reason).
#
# contract: repos-merge (contracts/repos-merge.txt): the app's landing entry, read by jira-sdlc-web core/landing.py.
# Two entries (JSW-92, D16 holds: every merge traces to the user's decision): user.sh (JSW_USER_SH: a permission the user
# grants), or the app's landing (JSW_LANDING=<landing id>, JSW_LANDING_SECRET its secret): before reading anything it asks
# the app (jsw.sh landing check) that this landing is live for this key and was started by the user's Merge or by policy
# under the user's away box; an id the app doesn't confirm is refused, so neither a run nor a typed id can fake one.
# Inside an app run (JSW_RUN) both are refused (repos.sh's guard).

MG_LINES="" MG_LANDED="-" MG_R5=""

# Every way out of a Land that took a hold at R5 keeps it only for a landing that really continues: a refresh that pushed
# (QA again on the new heads), or one waiting for its refresh feature. A hold whose refresh wrote nothing (its push refused,
# and the read after it no longer a refresh: the story branch moved, a review gone) is dropped on the way out, and said.
# mg_hold_orphan — this Land's hold, with nothing of its refresh written
mg_hold_orphan() { land_hold_orphan; }
# mg_out <state> [<exit>] — the merge's answer, then exit (refused and unknown print error= first, through mg_fail)
mg_out() {
  printf '%s' "$MG_LINES"
  printf 'landed=%s\n' "$MG_LANDED"
  mlock_release
  [ -z "$MG_ADVANCE" ] || mg_advance
  printf 'state=%s\n' "$1"
  ! mg_hold_orphan || printf 'repos: %s\n' "$(mg_hold_drop)" >&2
  exit "${2:-0}"
}
# mg_advance — the set merged (by this call, or found merged by a re-run): advance at once (the Jira reconcile, ready for Done, the next features cut),
# so nothing waits for the next sync or a hand-run advance (JSW-92). Its did= and notice= lines; a failure is said on
# stderr, never a failed merge (the PRs have merged: advance again).
MG_ADVANCE=""
mg_advance() {
  local out rc
  out=$(bash "$SC_DIR/repos.sh" advance "$OPT_KEY" --role "$OPT_ROLE" 2>"$ERRF"); rc=$?
  printf '%s\n' "$out" | grep -E '^(did|notice)=' || true
  [ "$rc" -eq 0 ] || printf 'repos: merged, but advance %s answered exit %s (%s): repos.sh advance %s\n' "$OPT_KEY" "$rc" \
    "$(printf '%s\n' "$out" | sed -n 's/^error=//p' | head -1)" "$OPT_KEY" >&2
}

# mg_landing <key> — the app's landing entry: the app confirms landing JSW_LANDING is live for <key> and was started by the
# user or by policy under the user's away box (jsw.sh landing check: contracts/jsw-api.txt). Prints landing=<id> <started>;
# refused (exit 1) when the app doesn't confirm it, unknown (exit 4) when the app can't be asked. Nothing is read before.
mg_landing() {
  local out rc started
  printf '%s' "$JSW_LANDING" | grep -Eqx '[0-9]+' || { printf 'error=JSW_LANDING is a landing id (got %s): nothing done\n' "$JSW_LANDING"; exit 1; }
  out=$(bash "$SC_DIR/jsw.sh" landing check "$JSW_LANDING" --key "$1" 2>"$ERRF"); rc=$?
  case "$rc" in
    0) started=$(printf '%s' "$out" | jq -r 'select(.confirmed == true and .key == $k) | .started // empty' --arg k "$1" 2>/dev/null)
       case "$started" in user|policy) printf 'landing=%s %s\n' "$JSW_LANDING" "$started" ;;
         *) printf 'error=the app'"'"'s answer for landing %s doesn'"'"'t confirm it for %s: nothing done\n' "$JSW_LANDING" "$1"; exit 1 ;; esac ;;
    4) printf 'error=landing %s is unknown to the app: nothing done\n' "$JSW_LANDING"; exit 1 ;;
    3|5) printf 'error=the app doesn'"'"'t confirm landing %s for %s (%s): nothing done\n' "$JSW_LANDING" "$1" "$(mc_err)"; exit 1 ;;
    *) printf 'error=the app can'"'"'t confirm landing %s now (%s): nothing done, run it again\n' "$JSW_LANDING" "$(mc_err)"; exit 4 ;;
  esac
}

mg_fail() {   # mg_fail <exit> <reason>
  local why="$2"
  printf '%s' "$MG_LINES"
  mlock_release
  ! mg_hold_orphan || why="$why; $(mg_hold_drop)"
  printf 'error=%s\n' "$why"; exit "$1"
}
# mg_hold_drop — the Land's R5 failed for good: a hold it took is dropped (land_hold_undo); prints what became of it.
MG_R5_TRIES=0
mg_hold_drop() {
  if [ -n "$L_HOLD_NEW" ] && ! land_hold_orphan; then
    printf 'the landing hold it took for %s is kept: an earlier attempt of its refresh pushed (QA again on those heads)' "$OPT_KEY"
  elif [ -n "$L_HOLD_NEW" ]; then
    if mlock_hold_end "$OPT_KEY" 2>/dev/null; then L_HOLD_NEW=""; L_HOLD=""; printf 'the landing hold it took for %s was dropped' "$OPT_KEY"
    else printf 'the landing hold it took for %s could not be dropped (%s): it expires after JST_QA_HOLD_TTL, or user.sh release-hold %s releases it' "$OPT_KEY" "$MLOCK_ERR" "$OPT_KEY"; fi
  elif [ -n "${L_HOLD:-}" ]; then printf 'the landing hold for %s, taken by an earlier Land, is kept' "$OPT_KEY"
  else printf 'no landing hold was taken'; fi
}

# mg_qa — the Land's QA gate as read (contracts/user-commands.txt qa=): off, override, passed, failed-reported, or -.
mg_qa() {
  jq -r -L "$SC_DIR/machine" 'include "facts";
    . as $F | [.repos[] | select(.ok and .story_tip != null) | . as $r | {s: qa_of($F; $r), d: (($r.story_qa // $r.story_qa_carry // {}).description // "")}] as $q
    | if .config.qa == "off" then "off"
      elif ($q | length) > 0 and ($q | all(.s == "success")) and ($q | any(.d | test("override by the user"))) then "override"
      elif ($q | length) > 0 and ($q | all(.s == "success")) then "passed"
      elif ($q | any(.s == "failure")) and .config.qa == "reported" then "failed-reported"
      else "-" end' "$MC_DIR/facts.json"
}

# mg_merge_one <repo> <slug> <n> <head> — merge one PR pinned to <head>: 0 merged (or found merged: GitHub answered a
# retry), 1 refused (MG_ERR).
MG_ERR=""
mg_merge_one() {
  local pr
  if JSW_LANDING="${MG_ENTRY:-user.sh}" $TMOUT_CMD bash "$GH_SH" pr merge "$3" -R "$2" --merge --match-head-commit "$4" >/dev/null 2>"$ERRF"; then return 0; fi
  MG_ERR="$2#$3: GitHub refused the merge ($(mc_err))"
  # a merge that went through and answered an error (a timeout): GitHub's own record says
  pr=$(land_pr_read "$2" "$3") || return 1
  [ "$(printf '%s' "$pr" | cut -f3)" = true ] && [ "$(printf '%s' "$pr" | cut -f4)" != "" ]
}

v_merge() {
  local key="$OPT_KEY" round u st ac who code kind reason rows r repo slug n head rv ci done_any="" qa="-" lander rc why
  [ -n "${JSW_USER_SH:-}" ] || [ -n "${JSW_LANDING:-}" ] || die_usage "$( [ -n "$OPT_LANDFLAG" ] && echo "a story's Land is the user's: user.sh land $key" || echo "merge is the user's: user.sh merge $key")"
  mc_requires; mc_scratch
  if [ -n "$OPT_LANDFLAG" ]; then printf 'story=%s\n' "$key"; else printf 'key=%s\n' "$key"; fi
  MG_ENTRY=""
  if [ -z "${JSW_USER_SH:-}" ]; then mg_landing "$key"; MG_ENTRY=$JSW_LANDING; fi
  for round in 1 2 3 4 5 6 7 8; do
    mc_read "$key" next
    u=$(land_unit "$key")
    st=$(printf '%s' "$u" | jq -r .state); reason=$(printf '%s' "$u" | jq -r .reason)
    if [ "$st" = unknown ] || ! jq -e '.jira.ok and ([.repos[] | select(.ok | not)] | length == 0)' "$MC_DIR/facts.json" >/dev/null; then
      mg_fail 4 "$reason: nothing done, run it again"
    fi
    ac=$(printf '%s' "$u" | jq -r .action); who=$(printf '%s' "$u" | jq -r .who); code=$(printf '%s' "$u" | jq -r '.code // "-"')
    kind=$(jq -r .kind "$MC_DIR/facts.json")
    MLOCK_HOLD_FOR=$(jq -r '.story // .key' "$MC_DIR/facts.json")
    # A verdict or a story's QA record carried over a verified clean refresh, not posted on it yet (a re-post GitHub
    # refused): posted first, then read again, so what merges is covered by what is on GitHub (as the lander does).
    if jq -e '[.repos[] | select(.ok) | (.prs[] | select(.state == "OPEN" and .carry != null)), select(.story_qa_carry != null)] | length > 0' "$MC_DIR/facts.json" >/dev/null; then
      mlock_take "$(jq -r '.story // .key' "$MC_DIR/facts.json")" || mg_fail 1 "$MLOCK_ERR"
      RF_OUT="" RF_REASON=""
      for r in $(jq -r '[.repos[] | select(.ok) | .prs[] | select(.state == "OPEN" and .carry != null) | .key] | unique | .[]' "$MC_DIR/facts.json"); do
        rf_carry "$r" || mg_fail 1 "$RF_REASON"
      done
      rf_carry_qa || mg_fail 1 "$RF_REASON"
      mlock_release
      continue
    fi
    if [ -n "$OPT_LANDFLAG" ]; then
      [ "$kind" = story ] || mg_fail 1 "$key isn't a story: user.sh merge $key merges an issue's (or a feature's) PRs"
      if [ -z "$MG_R5" ]; then   # once, before anything: R5 refreshes first, if development moved under its open PRs
        MG_R5=1
        if [ "$st $ac $who" = "refresh refresh user" ]; then
          land_r5; rc=$?
          case "$rc" in
            0)  printf 'refreshed=yes\n'; continue ;;
            # a refused push: read again and refresh again, as the lander does; refused every time, the hold this Land
            # took is dropped (its refresh didn't happen), and the error says both
            75) MG_R5_TRIES=$((MG_R5_TRIES + 1))
                if [ "$MG_R5_TRIES" -lt "$LAND_ROUNDS" ]; then MG_R5=""; continue; fi
                printf 'refreshed=no\n'
                mg_fail 1 "the R5 refresh's push was refused $LAND_ROUNDS times (${RF_REASON%: read again}): $(mg_hold_drop); run it again" ;;
            20) printf 'refreshed=no\n'; mg_fail 1 "$L_REASON" ;;
            4)  mg_fail 4 "$L_REASON" ;;
            *)  mg_fail 1 "$L_REASON" ;;
          esac
        fi
        printf 'refreshed=no\n'
      fi
      if [ -z "$done_any" ] && [ "$qa" = - ]; then
        qa=$(mg_qa); printf 'qa=%s\n' "$qa"
      fi
      # QA due again (a refresh the hold or a conflict asked QA again for): the Land stops here, the refresh done
      if [ "$st" = qa ] && [ -n "$L_REFRESHED" ]; then printf '%s' "$MG_LINES"; printf 'landed=-\nstate=qa\nreason=%s\n' "$L_PRE$reason"; mlock_release; exit 0; fi
    elif [ "$kind" = story ] && [ "$st" != merged ]; then
      mg_fail 1 "$key is a story: its merge is its Land (user.sh land $key)"
    fi
    case "$st" in
      merged)
        # the held story has landed: its hold ends with it, whoever merged it (items 251, 254)
        if [ "$key" = "$MLOCK_HOLD_FOR" ]; then
          if [ -n "$MLOCK_HELD$MLOCK_MORE" ]; then MLOCK_HOLD_END=$key
          else mlock_hold_end "$key" 2>/dev/null && printf 'repos: released the landing hold for %s: it has landed\n' "$key" >&2; fi
        fi
        MG_ADVANCE=1   # a re-run that finds it merged advances too: what a stop after the last merge left is done
        mg_out merged ;;
      landing)
        mlock_take landing || mg_fail 1 "$MLOCK_ERR"
        land_act "$key" "$u"; rc=$?
        case "$rc" in
          0)  MG_LANDED=${L_COMMIT:0:12}; continue ;;
          75|10) continue ;;
          4)  mg_fail 4 "$L_REASON: nothing more done, run it again" ;;
          *)  mg_fail 1 "$L_REASON" ;;
        esac ;;
      approved|merging)
        [ "$ac $who" = "merge user" ] || mg_fail 1 "$key is $st, its next step the $who's ($ac): $reason"
        # the PRs to merge now: every open member PR, in the project's member order; the root's once none is open
        rows=$(jq -r --arg k "$key" '[.repos[] | select(.ok) | . as $r | .prs[] | select(.key == $k and .state == "OPEN" and (.cross | not))
                 | {repo: $r.repo, role: $r.role, slug: $r.slug, n: .number, head: .head_oid}]
               | (map(select(.role == "member")) | if length > 0 then . else empty end) // map(select(.role == "root"))
               | .[] | [.repo, .slug, (.n | tostring), .head] | @tsv' "$MC_DIR/facts.json")
        [ -n "$rows" ] || mg_fail 1 "$key is $st, and no PR of it is open: $reason"
        mlock_take landing || mg_fail 1 "$MLOCK_ERR"
        while IFS=$'\t' read -r repo slug n head; do
          [ -n "$repo" ] || continue
          # the decision's own row for it: its review covers this head, its CI isn't pending
          r=$(printf '%s' "$u" | jq -r --arg r "$repo" '[.rows[] | select(.repo == $r)] | first // {} | "\(.review // "-") \(.ci // "-") \(.head // "-")"')
          rv=${r%% *}; ci=$(printf '%s' "$r" | cut -d' ' -f2)
          [ "$rv" = success ] || mg_fail 1 "$key: no jsw/review success covers $slug#$n's head ${head:0:12}: review it first"
          case "$ci" in
            pending) MG_LINES="${MG_LINES}ci=pending $slug#$n ${head:0:12}
"; mg_fail 1 "$key: $slug#$n's CI is still running on ${head:0:12}: merge again once it passes (user.sh merge $key)" ;;
            red)     MG_LINES="${MG_LINES}ci=red $slug#$n ${head:0:12}
"; mg_fail 1 "$key: $slug#$n's CI failed on ${head:0:12}: fix it first" ;;
          esac
          mg_merge_one "$repo" "$slug" "$n" "$head" || mg_fail 1 "$MG_ERR"
          MG_LINES="${MG_LINES}merged=$repo $slug#$n "
          why=$(land_pr_read "$slug" "$n" | cut -f4)
          MG_LINES="${MG_LINES}${why:0:12}
"
          done_any=1
        done <<EOF
$rows
EOF
        continue ;;
      in-review)
        why=$(printf '%s' "$u" | jq -r '[.rows[] | select(.state == "OPEN" and .review != "success")] | first // {} | "\(.slug)#\(.pr | ltrimstr("#")) \(.head)"')
        [ "$why" = "null#null null" ] || [ "$why" = "#null null" ] || [ -z "$why" ] || mg_fail 1 "$key: no jsw/review success covers ${why% *}'s head ${why##* }: review it first"
        mg_fail 1 "$key is in review: $reason" ;;
      failed|stopped)
        if [ -n "$OPT_LANDFLAG" ] && { [ "$st" = failed ] || [ "$code" = qa-rounds ] || [ "$code" = qa-incomplete ]; }; then
          mg_fail 1 "$key: JST_QA=required and jsw/qa reads $( [ "$code" = qa-incomplete ] && echo incomplete || echo failed) on $(jq -r '[.repos[] | select(.role == "root") | .story_tip // "-"] | first | .[0:12]' "$MC_DIR/facts.json"): user.sh override $key --reason … to land anyway"
        fi
        mg_fail 1 "$key is $st${code:+ ($code)}: $reason" ;;
      *)
        mg_fail 1 "$key is $st: $reason" ;;
    esac
  done
  mg_fail 1 "$key kept moving under every read: run it again"
}

v_relink() {
  local b="$OPT_KEY" a rc out how
  [ -n "${JSW_USER_SH:-}" ] || die_usage "relink is the user's: user.sh relink $b"
  if [ -n "$OPT_DROP" ]; then a=$OPT_DROP; how=dropped; else a=$OPT_ADD; how=added; fi
  printf 'key=%s\n' "$b"
  if [ "$how" = dropped ]; then
    bash "$JIRA_SH" --role "$OPT_ROLE" issue link remove "$b" --blocked-by "$a" >/dev/null 2>"$ERRF"; rc=$?
    case "$rc" in 0|4) ;; *) printf 'error=Jira refused to remove the link (%s): nothing changed, run it again\n' "$(mc_err)"; exit 1 ;; esac
  else
    bash "$JIRA_SH" --role "$OPT_ROLE" issue link add "$b" --blocked-by "$a" >/dev/null 2>"$ERRF" \
      || { printf 'error=Jira refused the link (%s): nothing changed, run it again\n' "$(mc_err)"; exit 1; }
  fi
  printf 'link=%s %s\n' "$how" "$a"
  out=$(bash "$SC_DIR/repos.sh" next "$b" --role "$OPT_ROLE" 2>/dev/null)
  printf 'state=%s\n' "$(printf '%s\n' "$out" | sed -n 's/^state=//p' | grep . || echo unknown)"
  exit 0
}
