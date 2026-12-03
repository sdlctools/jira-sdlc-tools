# machine/refresh.sh — refresh (stories-spec.md §7, §8, §13; JSW-89): sourced by repos.sh.
#
#   refresh [<KEY>] --role <role> [--at R1|R2|R3|R4|R5|R6]
#       Merge a branch's parent into it: a feature's from its story's branch, a single issue's and a story's own from
#       development (`DEFAULT_BASE_BRANCH`). <KEY> defaults to the key of the branch the root is on here; --at names
#       the point that asks (R6, by hand, by default; the executor's first step passes R3). What it does is decided,
#       not written here: machine/rules/refresh.json over the facts collect read (the answer's refresh_do), then:
#         clean, pointer  merged in plumbing (git merge-tree, commit-tree: no worktree, no checkout), members first,
#                         each member's branch with the commit its parent's workspace records for it, then the root's,
#                         each member pointer set to that member's refreshed head (the pointer recipe: a pointer only
#                         ever the commit that contains both sides); a root with nothing of its own (a feature's, its
#                         work in members) moves to its parent instead; every push leased on the tip it read. A
#                         `jsw/review` success on an old head is re-posted on the new one, saying it was kept over a
#                         clean refresh of the old head (the read verifies it: rv_check below).
#         conflict        nothing pushed in any repo; the branch reads conflict (files=, sensitive=).
#         refresh-feature the story conflicts with development: its refresh feature, a sub-task "Refresh: development
#                         into the story", created once (keyed on the story and development's tip), with the
#                         assigner's role; advance cuts it from the story's branch.
#         current, waits, skipped, held, unknown   nothing written (held: a run's lease, exit 1; unknown: exit 4).
#       Under the story's lock (the issue's, with none), as every write. Prints result=, then refreshed=<repo> <old12>
#       <new12> per repo pushed (members first), kept=<repo>#<pr> <sha12> per approval re-posted, feature=<KEY>,
#       files= and sensitive= on a conflict, reason=. Exit 0 (refreshed, or nothing to do), 1 held or refused
#       (error=), 4 unknown.
#
# advance (machine/act.sh) runs it at R1 (the story, before it cuts a ready feature), R2 (a feature behind its story's
# branch, once no run holds its worktree), R4 and R5 (the story); land (machine/land.sh) at R5.

RV_WHY=""
# rv_check <dir> <commit> <base-ref> — is <commit> a verified clean refresh? 0 yes: two parents, the second on
# <base-ref>, its tree git's merge of the two, except member pointers each set to the commit that contains both sides
# (one of them, or the member's own verified refresh of the branch's commit with the parent's). 1 no (RV_WHY), 2 can't
# tell (RV_WHY: git failed). Read in <dir>; a pointer is judged in the root's checkout of that member.
rv_check() {
  local d="$1" c="$2" base="$3" p1 p2 out rc mt ct path ptr a b m2 mt2
  RV_WHY=""
  p2=$(git -C "$d" rev-parse -q --verify "$c^2" 2>/dev/null) || { RV_WHY="it isn't a merge"; return 1; }
  p1=$(git -C "$d" rev-parse -q --verify "$c^1" 2>/dev/null)
  ! git -C "$d" rev-parse -q --verify "$c^3" >/dev/null 2>&1 || { RV_WHY="it merges more than two parents"; return 1; }
  git -C "$d" merge-base --is-ancestor "$p2" "$base" 2>/dev/null \
    || { RV_WHY="its second parent ${p2:0:12} isn't on ${base#refs/remotes/}"; return 1; }
  out=$(git -C "$d" merge-tree --write-tree --name-only --no-messages "$p1" "$p2" 2>/dev/null); rc=$?
  [ "$rc" -le 1 ] || { RV_WHY="git merge-tree failed on its parents"; return 2; }
  mt=$(printf '%s\n' "$out" | head -1); ct=$(git -C "$d" rev-parse "$c^{tree}" 2>/dev/null)
  # merge-tree writes "ours" for a conflicted path, so only a clean merge may stop here
  [ "$rc" -eq 0 ] && [ "$mt" = "$ct" ] && return 0
  # Every path where it isn't git's merge, and every conflicted one, must be a member pointer the recipe set.
  for path in $( { git -C "$d" diff-tree -r --name-only --no-renames "$mt" "$ct" 2>/dev/null
                   [ "$rc" -eq 1 ] && printf '%s\n' "$out" | tail -n +2; } | awk 'NF && !s[$0]++'); do
    ptr=$(git -C "$d" ls-tree "$c" -- "$path" 2>/dev/null | awk '$1 == "160000" { print $3 }')
    [ -n "$ptr" ] || { RV_WHY="its tree isn't the merge of its two parents ($path)"; return 1; }
    [ "$(git -C "$d/$path" rev-parse --show-toplevel 2>/dev/null)" = "$d/$path" ] \
      || { RV_WHY="$path isn't checked out here, so its pointer can't be checked"; return 2; }
    a=$(git -C "$d" ls-tree "$p1" -- "$path" | awk '$1 == "160000" { print $3 }')
    b=$(git -C "$d" ls-tree "$p2" -- "$path" | awk '$1 == "160000" { print $3 }')
    if [ "$ptr" = "$a" ] && rv_contains "$d/$path" "$b" "$a"; then continue; fi
    if [ "$ptr" = "$b" ] && rv_contains "$d/$path" "$a" "$b"; then continue; fi
    # the member's own refresh: a merge of <b> (what the parent records) into a commit that contains <a>, its tree
    # git's merge of its two parents
    m2=$(git -C "$d/$path" rev-parse -q --verify "$ptr^2" 2>/dev/null)
    if [ "$m2" = "$b" ] && rv_contains "$d/$path" "$a" "$ptr" \
       && mt2=$(git -C "$d/$path" merge-tree --write-tree --no-messages "$ptr^1" "$ptr^2" 2>/dev/null) \
       && [ "$(printf '%s\n' "$mt2" | head -1)" = "$(git -C "$d/$path" rev-parse "$ptr^{tree}")" ]; then continue; fi
    RV_WHY="its $path pointer ${ptr:0:12} isn't the commit that contains both sides"; return 1
  done
  return 0
}

# rv_contains <member-dir> <a> <b> — <b> contains <a> (fetched once when a commit is missing).
rv_contains() {
  [ "$2" = "$3" ] && return 0
  git -C "$1" merge-base --is-ancestor "$2" "$3" 2>/dev/null && return 0
  { git -C "$1" cat-file -e "$2^{commit}" 2>/dev/null && git -C "$1" cat-file -e "$3^{commit}" 2>/dev/null; } && return 1
  $TMOUT_CMD git -C "$1" fetch -q origin 2>/dev/null
  git -C "$1" merge-base --is-ancestor "$2" "$3" 2>/dev/null
}

# --- the act -------------------------------------------------------------------------------------------------------

RF_RESULT="" RF_OUT="" RF_REASON="" RF_DID=""
rf_say() { RF_OUT="${RF_OUT}$*
"; }

# rf_plan <KEY> — decide's answer for KEY's refresh, from the facts collect read: the issue's own, the story's own
# (asked through a feature's read), or a feature's row in the story's read.
rf_plan() {
  jq -c -f "$MACHINE_JQ" --arg view decision "$MC_DIR/facts.json" | jq -c --arg k "$1" '
    if .key == $k then . elif (.story_read.story // "") == $k then .story_read.own_refresh + {key: $k, rows: .story_read.rows}
    else ([.story_read.features[]? | select(.key == $k)] | first // {key: $k, refresh_do: "unknown", refresh_why: "\($k) isn'"'"'t in this read"}) end'
}

# rf_merge <dir> <ours> <theirs> <subject> — a merge commit of <theirs> into <ours> in plumbing, on stdout; 1 when
# git's merge isn't clean.
rf_merge() {
  local t
  t=$(git -C "$1" merge-tree --write-tree --no-messages "$2" "$3" 2>/dev/null) || return 1
  git -C "$1" commit-tree "$(printf '%s\n' "$t" | head -1)" -p "$2" -p "$3" -m "$4"
}

# rf_push <dir> <branch> <old> <new> — push <new> onto origin's <branch>, leased on <old>. 75 refused.
rf_push() {
  $TMOUT_CMD git -C "$1" -c push.recurseSubmodules=no push -q --force-with-lease="refs/heads/$2:$3" origin "$4:refs/heads/$2" 2>"$ERRF" \
    || { RF_REASON="the push to $2 was refused ($(mc_err)): read again"; return 75; }
  git -C "$1" update-ref "refs/remotes/origin/$2" "$4" 2>/dev/null
}

# rf_keep <slug> <label> <pr> <old> <new> <description> — re-post an approval on the new head (§7, §10).
rf_keep() {
  local desc out
  desc="$(printf '%s' "$6" | sed 's/ · kept over a clean refresh of [0-9a-f]\{12\}$//') · kept over a clean refresh of ${4:0:12}"
  if out=$($TMOUT_CMD bash "$GH_SH" api -X POST "repos/$1/statuses/$5" -f state=success -f context=jsw/review -f description="$desc" 2>"$ERRF"); then
    mlock_posted "$5 jsw/review $(printf '%s' "$out" | jq -r '.id // "-"') $(printf '%s' "$out" | jq -r '.created_at // ""')"
    rf_say "kept=$2#$3 ${5:0:12}"
  else
    printf 'repos: refreshed %s, but GitHub refused the kept jsw/review: %s (review it again)\n' "$2" "$(mc_err)" >&2
  fi
}

# refresh_act <KEY> — one refresh of KEY, from the facts in $MC_DIR (collect's). 0 something written (RF_DID), 10
# nothing to do, 1 held or refused (RF_REASON), 4 unknown, 75 a push refused (read again). RF_RESULT and RF_OUT.
refresh_act() {
  local key="$1" u state sk sb ckey summary desc fk repo role slug dir b tip par res new label n st rdesc rbase
  local mnew="" old p1 p2 out rc idx tree m a ptr t changed=""
  RF_RESULT="" RF_OUT="" RF_REASON="" RF_DID=""
  u=$(rf_plan "$key"); state=$(printf '%s' "$u" | jq -r '.refresh_do // "unknown"')
  RF_RESULT=$state; RF_REASON=$(printf '%s' "$u" | jq -r '.refresh_why // ""')
  case "$state" in
    unknown) return 4 ;;
    held)    return 1 ;;
    current|waits|skipped) return 10 ;;
    conflict)
      rf_say "files=$(printf '%s' "$u" | jq -r '.refresh_files | join("; ")')"
      [ -z "$(printf '%s' "$u" | jq -r '.refresh_sensitive // ""')" ] || rf_say "sensitive=$(printf '%s' "$u" | jq -r .refresh_sensitive)"
      return 10 ;;
    refresh-feature)
      sk=$key
      summary="Refresh: development into the story"
      ckey="refresh-$sk-$(mc_tip "$ROOT" "$BASE_BRANCH" | cut -c1-12)"
      printf 'Brings %s into the story %s: refreshing the story from it conflicts in %s.\nResolved in the executor'"'"'s resolve mode (skills/_shared/resolve-conflicts.md), reviewed and merged like any feature (stories-spec.md §8).\n' \
        "$BASE_BRANCH" "$sk" "$(printf '%s' "$u" | jq -r '.refresh_files | join("; ")')" > "$MC_DIR/refresh.desc"
      fk=$(bash "$JIRA_SH" --role assigner issue create --project "$(cfg PROJECT_KEY)" --type Subtask --parent "$sk" \
             --summary "$summary" --desc-file "$MC_DIR/refresh.desc" --create-key "$ckey" 2>"$ERRF") \
        || { RF_REASON="its refresh feature couldn't be created: $(mc_err)"; return 1; }
      rf_say "feature=$fk"; RF_DID="refresh-feature $fk"
      return 0 ;;
    clean|pointer) ;;
    *) RF_REASON="refresh: no act for $state (a bug)"; return 1 ;;
  esac
  # The dry run again, members first, before anything is pushed: a conflict found now pushes nothing anywhere.
  : > "$MC_DIR/refresh.plan"
  while IFS=$'\t' read -r repo role slug b tip par; do
    [ -n "$repo" ] || continue
    dir="$ROOT"; [ "$repo" = . ] || dir="$ROOT/$repo"
    [ "$role" = member ] || continue
    par=$(mc_parent_ref "$dir" member "$repo" "$par")
    git -C "$dir" merge-base --is-ancestor "$par" "$tip" 2>/dev/null && continue    # it has it already
    new=$(rf_merge "$dir" "$tip" "$par" "$key: refresh from $(printf '%s' "$u" | jq -r '.base // "its parent"')") \
      || { RF_RESULT=conflict; RF_REASON="refreshing $repo conflicts (it merged clean when read): nothing pushed; read again"; return 1; }
    printf '%s\t%s\t%s\t%s\t%s\n' "$repo" "$slug" "$b" "$tip" "$new" >> "$MC_DIR/refresh.plan"
  done <<EOF
$(rf_targets "$key")
EOF
  # The root: development (or the story's branch) merged in, each member pointer the member's refreshed head, or by
  # the recipe the side that contains the other.
  while IFS=$'\t' read -r repo role slug b tip par; do
    [ "$repo" = . ] || continue
    p1=$tip; p2=$(mc_tip "$ROOT" "$par") || { RF_REASON="origin has no $par"; return 1; }
    # Nothing of the root's own (a feature's root, its work all in members): it moves to its parent, no commit of its
    # own (which would read as commits with no PR); its pointers are the lander's to move.
    if git -C "$ROOT" merge-base --is-ancestor "$p1" "$p2" 2>/dev/null; then
      [ "$p1" = "$p2" ] || printf '.\t%s\t%s\t%s\t%s\n' "$slug" "$b" "$p1" "$p2" >> "$MC_DIR/refresh.plan"
      continue
    fi
    [ -s "$MC_DIR/refresh.plan" ] || ! git -C "$ROOT" merge-base --is-ancestor "$p2" "$p1" || continue
    out=$(git -C "$ROOT" merge-tree --write-tree --name-only --no-messages "$p1" "$p2" 2>/dev/null); rc=$?
    [ "$rc" -le 1 ] || { RF_REASON="git merge-tree failed on the root"; return 1; }
    idx="$MC_DIR/refresh.index"; rm -f "$idx"
    GIT_INDEX_FILE="$idx" git -C "$ROOT" read-tree "$(printf '%s\n' "$out" | head -1)" || { RF_REASON="git read-tree failed"; return 1; }
    for m in $(printf '%s\n' "$out" | tail -n +2 | awk 'NF') $(cut -f1 "$MC_DIR/refresh.plan"); do
      case " $changed " in *" $m "*) continue ;; esac; changed="$changed $m"
      case " $MC_MEMBERS " in *" $m "*) ;; *) RF_RESULT=conflict; RF_REASON="refreshing the root conflicts in $m, which isn't a member pointer: nothing pushed; read again"; return 1 ;; esac
      ptr=$(awk -F'\t' -v r="$m" '$1 == r { print $5 }' "$MC_DIR/refresh.plan")
      if [ -z "$ptr" ]; then   # not refreshed: a pointer conflict, one side containing the other
        a=$(land_ptr "$p1" "$m"); b=$(land_ptr "$p2" "$m")
        [ -n "$a" ] && [ -n "$b" ] || { RF_RESULT=conflict; RF_REASON="refreshing the root conflicts in $m: nothing pushed; read again"; return 1; }
        if rv_contains "$ROOT/$m" "$b" "$a"; then ptr=$a; elif rv_contains "$ROOT/$m" "$a" "$b"; then ptr=$b
        else RF_RESULT=conflict; RF_REASON="the root's $m pointers ${a:0:12} and ${b:0:12} contain neither the other: nothing pushed"; return 1; fi
      fi
      GIT_INDEX_FILE="$idx" git -C "$ROOT" update-index --cacheinfo "160000,$ptr,$m" 2>/dev/null \
        || { RF_RESULT=conflict; RF_REASON="the root conflicts in $m, which isn't a member pointer: nothing pushed; read again"; return 1; }
    done
    tree=$(GIT_INDEX_FILE="$idx" git -C "$ROOT" write-tree); rm -f "$idx"
    new=$(git -C "$ROOT" commit-tree "$tree" -p "$p1" -p "$p2" -m "$key: refresh from $par") || { RF_REASON="git commit-tree failed"; return 1; }
    printf '.\t%s\t%s\t%s\t%s\n' "$slug" "$b" "$p1" "$new" >> "$MC_DIR/refresh.plan"
  done <<EOF
$(rf_targets "$key")
EOF
  [ -s "$MC_DIR/refresh.plan" ] || { RF_RESULT=current; return 10; }
  # Push, members first (the root names their new heads), each leased on the tip it read.
  while IFS=$'\t' read -r repo slug b old new; do
    dir="$ROOT"; [ "$repo" = . ] || dir="$ROOT/$repo"
    rf_push "$dir" "$b" "$old" "$new" || return $?
    label=$(if [ "$repo" = . ]; then printf '%s' "${slug##*/}"; else printf '%s' "$repo"; fi)
    rf_say "refreshed=$label ${old:0:12} ${new:0:12}"; RF_DID="${RF_DID:+$RF_DID }$label:${old:0:12}->${new:0:12}"
    # A jsw/review success on the old head, kept on the new one (the script says why; the read verifies it).
    while IFS=$'\t' read -r n st rdesc; do
      [ -n "$n" ] || continue
      [ "$st" = success ] && rf_keep "$slug" "$label" "$n" "$old" "$new" "$rdesc"
    done <<EOF2
$(jq -r --arg r "$repo" --arg k "$key" --arg o "$old" --argjson rows "$(printf '%s' "$u" | jq -c '.rows // []')" '
    .repos[] | select(.repo == $r) | .prs[] | select(.key == $k and .state == "OPEN" and (.last_oid == $o or .head_oid == $o))
    | (.number | tostring) as $n
    | [$n, ([$rows[] | select(.repo == $r and .pr == $n) | .review] | first // "-"),
       ((.head_review // .review // {}).description // "")] | @tsv' "$MC_DIR/facts.json")
EOF2
  done < "$MC_DIR/refresh.plan"
  RF_RESULT=refreshed; RF_DID="refreshed $RF_DID"
  return 0
}

# rf_targets <KEY> — "repo\trole\tslug\tbranch\ttip\tparent" per repo where KEY's branch is on origin and its PR hasn't
# merged, members first: what a refresh merges, from collect's facts. The parent: a feature's story branch, else the
# repo's base for the key.
rf_targets() {
  jq -r --arg k "$1" '
    ([.repos[] | select(.role == "root") | .story_branch] | first) as $sb
    | [.repos[] | select(.ok) | . as $r | .branches[] | select(.key == $k and .tip != null)
       | select([$r.prs[] | select(.key == $k and .state == "MERGED" and (.cross | not))] | length == 0)
       | [$r.repo, $r.role, $r.slug, .name, .tip, .base]]
    | sort_by(if .[1] == "member" then 0 else 1 end) | .[] | @tsv' "$MC_DIR/facts.json"
}

# v_refresh — repos.sh refresh [<KEY>] --role <role> [--at R1…R6]
v_refresh() {
  local key lock rc round
  mc_requires
  key=$OPT_KEY
  [ -n "$key" ] || key=$(mc_branch_key "$(git -C "$ROOT" branch --show-current 2>/dev/null)")
  [ -n "$key" ] || fail "no issue key: the root isn't on an issue branch here, so name the key (refresh <KEY>)"
  MC_AT=${OPT_AT:-R6}
  mc_scratch
  for round in 1 2 3; do
    mc_read "$key" refresh
    lock=$(jq -r '.story // .key' "$MC_DIR/facts.json")
    mlock_take "$lock" || fail "$MLOCK_ERR"
    refresh_act "$key"; rc=$?
    mlock_release
    [ "$rc" -eq 75 ] && [ "$round" -lt 3 ] && continue
    break
  done
  case "$rc" in
    0)  printf 'result=%s\n%s' "$RF_RESULT" "$RF_OUT"; printf 'reason=%s\n' "$RF_REASON"; exit 0 ;;
    10) printf 'result=%s\n%s' "$RF_RESULT" "$RF_OUT"; printf 'reason=%s\n' "$RF_REASON"; exit 0 ;;
    4)  printf 'result=unknown\nreason=%s: read again (an unknown read changes nothing)\n' "$RF_REASON"; exit 4 ;;
    *)  printf 'result=%s\n%s' "${RF_RESULT:-refused}" "$RF_OUT"; printf 'error=%s\n' "$RF_REASON"; exit 1 ;;
  esac
}
