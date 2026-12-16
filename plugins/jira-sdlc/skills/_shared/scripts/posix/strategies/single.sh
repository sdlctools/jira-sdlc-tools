# strategies/single.sh — the project is one repo: today's behaviour.
# Sourced by repos.sh, which provides ROOT, BASE_BRANCH, LIST_HEADER and the
# helpers (submodules, repo_row). One function per verb: s_<verb>.
# POSIX only, as repos.sh (JSW-93).

s_strategy() {
  # Submodules the project has but doesn't list in stack.d/stack.conf's MEMBERS stay pinned —
  # shown so a project that could opt in can see what it would be opting in.
  local pinned
  pinned=$(submodules | cut -f2 | paste -sd' ' -)
  printf 'strategy=single\nroot=%s\nmembers=\npinned=%s\n' "$ROOT" "$pinned"
}

s_list() {
  printf '%s\n' "$LIST_HEADER"
  repo_row . root "${BASE_BRANCH:--}" ""
}

# The PR verbs work on the repo set, and a single repo is a set of one: the
# shared implementations in repos.sh need nothing from this strategy.
s_prs()  { v_prs; }
s_conflicts() { v_conflicts; }
s_resolutions() { v_resolutions; }
s_since() { v_since; }
s_land() { v_land; }

s_provision() { v_provision; }
s_sync()      { v_sync; }
s_push()      { v_push; }
s_open_prs()  { v_open_prs; }
s_remove_check() { v_remove_check; }
s_cut()  { v_cut; }
s_next()    { v_next; }
s_story()   { v_story; }
s_advance() { v_advance; }
s_lease()   { v_lease; }
s_record()  { v_record; }
s_refresh() { v_refresh; }
s_dismiss() { v_dismiss; }
s_fixes()   { v_fixes; }
s_release_hold() { v_release_hold; }
s_merge()   { v_merge; }
s_relink()  { v_relink; }
s_playground() { v_playground; }
s_diff()   { v_diff; }
s_to_issue() { v_to_issue; }
s_deliver()  { v_deliver; }
