# strategies/submodules.sh — a parent repo holding its member repos as git
# submodules. Sourced by repos.sh, which provides ROOT, BASE_BRANCH,
# MEMBERS_CFG, LIST_HEADER and the helpers. One function per verb: s_<verb>.
# POSIX only, as repos.sh (JSW-93).
#
# Members are the paths stack.d/stack.conf's MEMBERS lists (JSW-151), in that order; .gitmodules checks
# them rather than defining them, so a vendored submodule can never become a
# member by accident. Every other top-level submodule is pinned. Nested
# submodules (a member's own) are never members.

# members_check — fill MEMBERS (validated paths, MEMBERS's order), PINNED and
# ERR (the first problem found, empty when valid). On an error MEMBERS and
# PINNED are left empty: a half-validated list would read as a real one.
members_check() {
  _members_check
  [ -z "$ERR" ] || { MEMBERS=""; PINNED=""; }
}
_members_check() {
  local all p seen=" "
  MEMBERS="" PINNED="" ERR=""
  if [ -n "$MEMBERS_ERR" ]; then ERR=$MEMBERS_ERR; return; fi
  if [ ! -f "$ROOT/.gitmodules" ]; then
    ERR="stack.d/stack.conf's MEMBERS names members, but the project has no .gitmodules — list the submodule paths that take part in issues, or MEMBERS=none for a single repo"
    return
  fi
  all=$(submodules) || { ERR="git can't read .gitmodules"; return; }
  all=" $(printf '%s\n' "$all" | cut -f2 | paste -sd' ' -) "
  for p in $MEMBERS_CFG; do
    case "$seen" in *" $p "*) ERR="stack.d/stack.conf's MEMBERS lists '$p' twice"; return ;; esac
    case "$all" in *" $p "*) ;; *) ERR="stack.d/stack.conf's MEMBERS lists '$p', which isn't a top-level submodule in .gitmodules"; return ;; esac
    seen="$seen$p "
    MEMBERS="${MEMBERS:+$MEMBERS }$p"
  done
  for p in $all; do
    case "$seen" in *" $p "*) ;; *) PINNED="${PINNED:+$PINNED }$p" ;; esac
  done
}

s_strategy() {
  members_check
  printf 'strategy=submodules\nroot=%s\nmembers=%s\npinned=%s\n' "$ROOT" "$MEMBERS" "$PINNED"
  if [ -n "$ERR" ]; then printf 'error=%s\n' "$ERR"; exit 2; fi
}

# member_base <path> — the member's base: its own stack.d/stack.conf's BASE_BRANCH
# (JSW-148, JSW-151: each repo records its own branches, never .gitmodules or .jst/
# config). `error` when it can't be read (no stack.conf, or an invalid one):
# MEMBER_ERR says why. s_list prints `-` for a member not checked out. member_prod <path>: its
# production branch, the same way.
MEMBER_ERR=""
member_base() {
  if jst_branches "$ROOT/$1"; then MEMBER_ERR=""; printf '%s' "$JST_BASE"
  else MEMBER_ERR=$JST_BR_ERR; printf 'error'; fi
}
member_prod() {
  if jst_branches "$ROOT/$1"; then MEMBER_ERR=""; printf '%s' "$JST_PROD"
  else MEMBER_ERR=$JST_BR_ERR; printf 'error'; fi
}

s_list() {
  local p name url slug root_url sm top
  members_check
  if [ -n "$ERR" ]; then printf 'error=%s\n' "$ERR"; exit 2; fi
  sm=$(submodules) || { printf 'error=%s\n' "git can't read .gitmodules"; exit 2; }
  printf '%s\n' "$LIST_HEADER"
  # The root's own state, without its submodules: a member on its issue branch
  # always differs from the parent's gitlink, and moving the gitlink is
  # landing's job, not a sign of uncommitted work here.
  repo_row . root "${BASE_BRANCH:--}" "--ignore-submodules=all"
  root_url=$(git -C "$ROOT" remote get-url origin 2>/dev/null || true)
  for p in $MEMBERS; do
    name=$(printf '%s\n' "$sm" | awk -F'\t' -v p="$p" '$2 == p { print $1; exit }')
    top=""   # checked out: its own top level (an empty folder answers the root's; a missing one isn't checked out)
    if [ -d "$ROOT/$p" ]; then
      top=$(git -C "$ROOT/$p" rev-parse --show-toplevel 2>/dev/null) || { printf 'error=%s\n' "git can't read $p's checkout"; exit 2; }
    fi
    if [ "$top" = "$ROOT/$p" ]; then
      repo_row "$p" member "$(member_base "$p")" ""
    else
      url=$(git config -f "$ROOT/.gitmodules" --get "submodule.$name.url" 2>/dev/null || true)
      slug=$(gh_slug "$(resolve_url "$root_url" "$url")" 2>/dev/null) || slug=-
      printf '%s\tmember\tno\t%s\t-\t-\t-\t-\n' "$p" "$slug"   # not checked out: its own document can't be read
    fi
  done
}

s_prs() { v_prs; }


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
