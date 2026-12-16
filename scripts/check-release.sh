#!/usr/bin/env bash
# check-release.sh — the generic release workflows' logic (JSW-141; the stack plugin's since JSW-143):
# plugins/stack/skills/_shared/release/release.sh, which cut-release.yml, release.yml and release-all.yml only call,
# tested here on scratch repos instead of on a real release run.
#
#   1. next-version: the latest tag + patch|minor|major; no tag is 0.1.0; a bad bump or tag is refused.
#   2. parse-branch: release/X.Y.Z and the old release/sprint-X.Y.Z name their version (its level against the latest
#      release); a malformed name, a leading v, or a version not above the latest release fail; hotfix/* is a patch on
#      the latest tag, refused before the first release; any other branch fails.
#   3. latest-tag: the highest plain vX.Y.Z on a remote (lab prereleases and other tags ignored), nothing on a repo with
#      none, a refusal when the remote can't be read.
#   4. pin-members, in a scratch workspace with relative member URLs: a member whose latest tag contains its pin, one
#      whose latest tag doesn't, one with no tag: refused, naming the last two only, nothing changed; once they are
#      released, every gitlink moves to its tag in one commit; a member already at its tag stays; no submodules: nothing.
#   5. member-versions: each member's release, or untagged with its commit. member-states: released or unreleased.
#   6. back-merge: main (the release's pins) into development (its own pins, moved on since): development's gitlinks
#      unchanged, main's other changes merged, pushed; up to date: nothing; a conflict outside the gitlinks: a sync
#      branch from main pushed, development untouched.
#   7. The plugins repo runs the pair the stack plugin ships: .github/workflows/{cut-release,release}.yml and
#      .github/release/release.sh are byte-identical to plugins/stack/skills/_shared/release/'s, and nothing under
#      plugins/jira-sdlc/ holds a copy (JSW-143); actionlint (when installed) is clean on the templates.
#   8. No release hooks and no lab channel (JSW-142): release.yml runs no .github/release/<hook>/ action and asks for no
#      actions: write; this repo has no before-tag/ or after-release/ hook and no update_lab.yml; its own release step,
#      the docs snapshot, is docs-snapshot.yml on workflow_run of Release.
#  10. The branches (stack contract 4): release.sh reads a repo's base and production branch from its own
#      stack.d/stack.conf (BASE_BRANCH, PRODUCTION_BRANCH), no default left and never stack.d/STACK.md: other names
#      (trunk, stable) carried into cut-body and the back-merge; a member's, from its checked-out folder; no file, a
#      missing, repeated or malformed key, one branch for both: refused, saying what to write; the templates name no
#      branch (no env: default, no trigger filter). In section 9, Release all reads each member's branches from its own
#      stack.conf at the commit the workspace pins (one on trunk and stable), the workspace's recording none of them; a
#      member with no stack.conf there, or an invalid one, refused before any member is cut. And the stack-conf cases
#      (the stack plugin's contracts/stack-conf.txt) through release.sh's reader, its block byte-identical to _stack.sh's.
#   9. A workspace's release-all (JSW-143), with a fake gh over scratch member remotes: release-config (stack.d/stack.conf's
#      RELEASE_BUMP and RELEASE_MEMBERS, no default without the file, its refusals, a declared submodule the commit
#      doesn't pin); release-members cutting
#      each unreleased member itself, in order (its release/X.Y.Z pushed from its development, its PR opened with the
#      cut's text, merged, its tag awaited; no member workflow started), skipping a released one, taking an open release
#      PR as it is; a cut that fails stops it before the next member, and so do a failed release.yml (named by its run)
#      and a tag that never comes; a member with submodules of its own is refused; no token: refused for an unreleased
#      member, fine when all are released; then pin-members pins them all. cut-body: each member's version, and without
#      the token, that the content passed CI on the base. release-all.yml calls cut-release.yml once the members job
#      succeeds, with the secrets. release.sh's usage prints its Environment lines too.
#
#   bash scripts/check-release.sh                  (from the repo root; bash, git and awk; a few seconds)
#   bash scripts/check-release.sh --copies <repo>…  only: each repo's .github copies byte-identical to the templates
#                                                  (release-all.yml too, in a repo with submodules)
#
# Exit 0 every check passed; 1 at least one failed, named on stdout.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
TPL="$ROOT/plugins/stack/skills/_shared/release"
R="$TPL/release.sh"
L=$(mktemp -d); trap 'rm -rf "$L"' EXIT
export GIT_AUTHOR_NAME=check GIT_AUTHOR_EMAIL=check@localhost GIT_COMMITTER_NAME=check GIT_COMMITTER_EMAIL=check@localhost
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=protocol.file.allow GIT_CONFIG_VALUE_0=always
unset RELEASE_MEMBERS_TOKEN RELEASE_BASE_BRANCH RELEASE_PRODUCTION_BRANCH
PASS=0 FAIL=0
ok() { PASS=$((PASS + 1)); printf '  ok    %s\n' "$1"; }
no() { FAIL=$((FAIL + 1)); printf '  FAIL  %s\n' "$1"; }
is() { if [ "$2" = "$3" ]; then ok "$1"; else no "$1 (want '$3', got '$2')"; fi; }
# sconf <file> <members> <base> <production> <bump> <release members>: a stack.d/stack.conf (stack contract 4)
sconf() { printf 'MEMBERS=%s\nBASE_BRANCH=%s\nPRODUCTION_BRANCH=%s\nRELEASE_BUMP=%s\nRELEASE_MEMBERS=%s\n' "$2" "$3" "$4" "$5" "$6" > "$1"; }
# run <args…>: release.sh's stdout in OUT, stderr in ERR, exit in RC
run() { OUT=$("$R" "$@" 2>"$L/err"); RC=$?; ERR=$(cat "$L/err"); }

# copies <repo>: its .github copies are the templates', byte for byte (release-all.yml too, in a workspace)
copies() {
  local repo=$1 f files="workflows/cut-release.yml workflows/release.yml release/release.sh"
  [ -f "$repo/.gitmodules" ] && files+=" workflows/release-all.yml"
  for f in $files; do
    if cmp -s "$TPL/$(basename "$f")" "$repo/.github/$f"; then ok "$(basename "$repo")/.github/$f is the template's"
    else no "$(basename "$repo")/.github/$f differs from plugins/stack/skills/_shared/release/$(basename "$f") (cp the template over it)"; fi
  done
  [ -x "$repo/.github/release/release.sh" ] && ok "$(basename "$repo")/.github/release/release.sh is executable" \
    || no "$(basename "$repo")/.github/release/release.sh must be executable (chmod +x)"
}
if [ "${1:-}" = --copies ]; then
  shift; [ $# -ge 1 ] || { echo "usage: check-release.sh --copies <repo>…" >&2; exit 2; }
  for r in "$@"; do copies "$(cd "$r" && pwd)"; done
  echo; echo "$PASS passed, $FAIL failed"; [ "$FAIL" = 0 ]; exit
fi

echo "== 1. next-version"
for c in ":minor:0.1.0" "v0.10.0:minor:0.11.0" "v0.10.0:patch:0.10.1" "v0.10.0:major:1.0.0" "v1.9.9:minor:1.10.0" \
         "v0.10.7:minor:0.11.0"; do
  IFS=: read -r prev bump want <<<"$c"
  run next-version "$prev" "$bump"; is "next-version '${prev}' $bump" "$RC $OUT" "0 $want"
done
run next-version v0.10.0 huge; is "a bad bump is refused" "$RC" 1
run next-version 0.10.0 minor; is "a tag without its v is refused" "$RC" 1
run next-version v0.10.0-lab.2 minor; is "a prerelease isn't a previous release" "$RC" 1

echo "== 2. parse-branch"
pb() { run parse-branch "$2" "$3"; is "$1" "$RC $(echo $OUT)" "$4"; }
pb "release/X.Y.Z, a minor" release/0.11.0 v0.10.0 "0 next=v0.11.0 level=minor"
pb "the old release/sprint-X.Y.Z still reads" release/sprint-0.11.0 v0.10.0 "0 next=v0.11.0 level=minor"
pb "a major" release/1.0.0 v0.10.0 "0 next=v1.0.0 level=major"
pb "a patch" release/0.10.1 v0.10.0 "0 next=v0.10.1 level=patch"
pb "the first release" release/0.1.0 "" "0 next=v0.1.0 level=initial"
pb "a hotfix is a patch on the latest tag" hotfix/JSW-9-fix-it v0.10.0 "0 next=v0.10.1 level=patch"
for bad in release/v0.11.0 release/0.11 release/sprint-v0.11.0 release/01.2.3 release/0.11.0-rc.1 release/next; do
  run parse-branch "$bad" v0.10.0; is "$bad fails" "$RC" 1
done
run parse-branch release/0.10.0 v0.10.0; is "a version already released fails" "$RC" 1
run parse-branch release/0.9.0 v0.10.0; is "a version below the latest release fails" "$RC" 1
run parse-branch hotfix/JSW-9-x ""; is "a hotfix before the first release fails" "$RC" 1
case $ERR in *"first release"*) ok "  …saying why" ;; *) no "  …saying why (got '$ERR')" ;; esac
run parse-branch feature/JSW-9-x v0.10.0; is "a feature branch fails" "$RC" 1

echo "== 3. latest-tag"
git init -q -b main "$L/tags"; git -C "$L/tags" commit -q --allow-empty -m one
for t in v0.9.0 v0.10.0 v0.10.0-lab.3 v0.11.0-lab.1 v2 vfoo release-1; do git -C "$L/tags" tag "$t"; done
git -C "$L/tags" tag -a v0.2.0 -m annotated
run latest-tag "$L/tags"; is "the highest plain vX.Y.Z (lab prereleases ignored)" "$RC $OUT" "0 v0.10.0"
git init -q "$L/notags"; git -C "$L/notags" commit -q --allow-empty -m one
run latest-tag "$L/notags"; is "no tag: nothing" "$RC '$OUT'" "0 ''"
run latest-tag "$L/missing"; is "an unreadable remote is refused, never 'no tag'" "$RC" 1

# A scratch workspace: three members (a, b, c) under $L/remotes, the workspace's origin there too, relative URLs.
mkdir -p "$L/remotes"
commit() { git -C "$1" commit -q --allow-empty -m "$2"; git -C "$1" rev-parse HEAD; }
for m in a b c; do
  git init -q -b development "$L/src-$m"
  commit "$L/src-$m" "$m one" >/dev/null
  git init -q --bare -b development "$L/remotes/$m.git"
done
git -C "$L/src-a" tag -a v1.2.0 -m "a 1.2.0"; A_PIN=$(git -C "$L/src-a" rev-parse HEAD)   # its tag is its pin's commit
A_TAG=$A_PIN
commit "$L/src-a" "a two" >/dev/null; git -C "$L/src-a" tag v1.3.0; A_TAG=$(git -C "$L/src-a" rev-parse HEAD)   # newer tag contains the pin
git -C "$L/src-b" tag v2.0.0; B_PIN=$(commit "$L/src-b" "b two")                         # pinned past its latest tag
C_PIN=$(git -C "$L/src-c" rev-parse HEAD)                                                # no tag at all
for m in a b c; do git -C "$L/src-$m" push -q --tags "$L/remotes/$m.git" development; done

git init -q --bare -b development "$L/remotes/ws.git"
git init -q -b development "$L/ws"
git -C "$L/ws" remote add origin "$L/remotes/ws.git"
for m in a b c; do
  git -C "$L/ws" -c protocol.file.allow=always submodule add -q "../$m.git" "mem-$m" 2>/dev/null \
    || git -C "$L/ws" submodule add -q "$L/remotes/$m.git" "mem-$m"
done
git -C "$L/ws" config -f .gitmodules submodule.mem-a.url ../a.git
git -C "$L/ws" config -f .gitmodules submodule.mem-b.url ../b.git
git -C "$L/ws" config -f .gitmodules submodule.mem-c.url ./../c.git
git -C "$L/ws" update-index --cacheinfo "160000,$A_PIN,mem-a"
git -C "$L/ws" update-index --cacheinfo "160000,$B_PIN,mem-b"
git -C "$L/ws" update-index --cacheinfo "160000,$C_PIN,mem-c"
git -C "$L/ws" add .gitmodules; git -C "$L/ws" commit -q -m "workspace"
git -C "$L/ws" push -q origin development
link() { git -C "$L/ws" ls-tree HEAD -- "$1" | awk '{ print $3 }'; }

echo "== 4. pin-members"
git -C "$L/ws" switch -q -c release/0.1.0
before=$(git -C "$L/ws" rev-parse HEAD)
run_ws() { OUT=$(cd "$L/ws" && "$R" "$@" 2>"$L/err"); RC=$?; ERR=$(cat "$L/err"); }
run_ws pin-members 0.1.0
is "a member to release first: refused" "$RC" 1
case $ERR in *"mem-b: its latest release, v2.0.0, doesn't contain"*) ok "  …naming mem-b (its latest tag lacks its pin)" ;; *) no "  …naming mem-b (got: $ERR)" ;; esac
case $ERR in *"mem-c: no release yet"*) ok "  …naming mem-c (no tag)" ;; *) no "  …naming mem-c (got: $ERR)" ;; esac
case $ERR in *mem-a*) no "  …not naming mem-a, whose tag contains its pin (got: $ERR)" ;; *) ok "  …not naming mem-a, whose tag contains its pin" ;; esac
is "  …nothing committed" "$(git -C "$L/ws" rev-parse HEAD)" "$before"
is "  …nothing staged" "$(git -C "$L/ws" diff --cached --name-only | wc -l | tr -d ' ')" 0

git -C "$L/src-b" tag -a v2.1.0 -m "b 2.1.0"; git -C "$L/src-b" push -q --tags "$L/remotes/b.git" development
commit "$L/src-c" "c two" >/dev/null; git -C "$L/src-c" tag v0.1.0; C_TAG=$(git -C "$L/src-c" rev-parse HEAD)
git -C "$L/src-c" push -q --tags "$L/remotes/c.git" development
run_ws pin-members 0.1.0
is "every member released: done" "$RC" 0
is "  …each member's line" "$OUT" "mem-a v1.3.0 $A_TAG
mem-b v2.1.0 $B_PIN
mem-c v0.1.0 $C_TAG"
is "  …mem-a at its latest tag" "$(link mem-a)" "$A_TAG"
is "  …mem-b at its tag (the pin itself)" "$(link mem-b)" "$B_PIN"
is "  …mem-c at its tag" "$(link mem-c)" "$C_TAG"
is "  …in one commit" "$(git -C "$L/ws" rev-list --count "$before..HEAD")" 1
case $(git -C "$L/ws" log -1 --format=%B) in *"release 0.1.0: pin each member"*"- mem-c v0.1.0"*) ok "  …which lists each member's release" ;; *) no "  …which lists each member's release" ;; esac
after=$(git -C "$L/ws" rev-parse HEAD)
run_ws pin-members 0.1.0
is "run again: nothing to move, no commit" "$RC $(git -C "$L/ws" rev-parse HEAD)" "0 $after"
git init -q "$L/single"; git -C "$L/single" commit -q --allow-empty -m one
OUT=$(cd "$L/single" && "$R" pin-members 0.1.0 2>&1); is "no submodules: nothing" "$? '$OUT'" "0 ''"

echo "== 5. member-versions, member-states"
run_ws member-versions
is "each member's release" "$RC $(echo $OUT)" "0 mem-a v1.3.0 mem-b v2.1.0 mem-c v0.1.0"
run_ws member-states
is "  …each one released" "$RC $(echo $OUT)" "0 mem-a released v1.3.0 mem-b released v2.1.0 mem-c released v0.1.0"
git -C "$L/ws" switch -q development
run_ws member-versions
is "a pin with no release: untagged, its commit" "$(echo $OUT)" "mem-a v1.2.0 mem-b v2.1.0 mem-c untagged $C_PIN"
run_ws member-states
is "  …a pin under its latest tag is released (mem-c's v0.1.0 contains it)" "$RC $(echo $OUT)" "0 mem-a released v1.3.0 mem-b released v2.1.0 mem-c released v0.1.0"

echo "== 6. back-merge"
# The record release.sh reads (stack contract 4): the checkout's stack.d/stack.conf, untracked here.
mkdir -p "$L/ws/stack.d"; sconf "$L/ws/stack.d/stack.conf" "mem-a mem-b mem-c" development main minor none
# main = development as it was, then the release branch merged into it (the pins at the tags) and a file of its own.
git -C "$L/ws" push -q origin development:main
git -C "$L/ws" switch -q -c main --track origin/main 2>/dev/null || git -C "$L/ws" switch -q main
git -C "$L/ws" merge -q --no-ff release/0.1.0 -m "Release v0.1.0"
echo fix > "$L/ws/RELEASE-FIX"; git -C "$L/ws" add RELEASE-FIX; git -C "$L/ws" commit -q -m "a fix on the release branch"
git -C "$L/ws" push -q origin main
# development moved on meanwhile: mem-a's pin advanced past the tag, a change of its own.
git -C "$L/ws" switch -q development
A_DEV=$(commit "$L/src-a" "a three"); git -C "$L/src-a" push -q "$L/remotes/a.git" development
git -C "$L/ws" update-index --cacheinfo "160000,$A_DEV,mem-a"; git -C "$L/ws" commit -q -m "mem-a moves on"
echo dev > "$L/ws/DEV"; git -C "$L/ws" add DEV; git -C "$L/ws" commit -q -m "dev work"
git -C "$L/ws" push -q origin development
git -C "$L/ws" switch -q --detach main
devlinks=$(git -C "$L/ws" ls-tree origin/development | awk '$2 == "commit"')
run_ws back-merge v0.1.0
is "main merged into development" "$RC $OUT" "0 synced=pushed"
git -C "$L/ws" fetch -q origin
is "  …development's gitlinks unchanged (mem-a moved on, mem-c behind the release's tag)" \
  "$(git -C "$L/ws" ls-tree origin/development | awk '$2 == "commit"')" "$devlinks"
is "  …main's own change merged" "$(git -C "$L/ws" show origin/development:RELEASE-FIX 2>/dev/null)" fix
is "  …a merge commit" "$(git -C "$L/ws" log -1 --format=%s origin/development)" "chore: sync main into development after v0.1.0"
is "  …the caller's checkout left where it was" "$(git -C "$L/ws" rev-parse HEAD)" "$(git -C "$L/ws" rev-parse origin/main)"
is "  …no worktree left behind" "$(git -C "$L/ws" worktree list | wc -l | tr -d ' ')" 1
run_ws back-merge v0.1.0
is "again: up to date" "$RC $OUT" "0 synced=up-to-date"
# a conflict outside the gitlinks: the same file changed on both sides.
git -C "$L/ws" switch -q -C development origin/development
echo dev2 > "$L/ws/DEV"; git -C "$L/ws" commit -q -am "dev edits DEV"; git -C "$L/ws" push -q origin development
git -C "$L/ws" switch -q -C main origin/main
echo hot > "$L/ws/DEV"; git -C "$L/ws" add DEV; git -C "$L/ws" commit -q -m "a hotfix edits DEV"; git -C "$L/ws" push -q origin main
dev_before=$(git -C "$L/ws" rev-parse origin/development)
run_ws back-merge v0.1.1
is "a conflict: a sync branch instead" "$RC $(echo $OUT)" "0 synced=conflict sync_branch=sync/main-to-development-v0.1.1"
git -C "$L/ws" fetch -q origin
is "  …development untouched" "$(git -C "$L/ws" rev-parse origin/development)" "$dev_before"
is "  …the sync branch is main" "$(git -C "$L/ws" rev-parse origin/sync/main-to-development-v0.1.1)" "$(git -C "$L/ws" rev-parse origin/main)"
case $ERR in *"conflicts on: DEV"*) ok "  …naming the file" ;; *) no "  …naming the file (got: $ERR)" ;; esac

echo "== 7. the plugins repo runs the pair the stack plugin ships"
copies "$ROOT"
[ -x "$R" ] && ok "the template release.sh is executable" || no "plugins/stack/skills/_shared/release/release.sh must be executable (chmod +x)"
[ ! -e "$ROOT/.github/workflows/release-all.yml" ] && ok "no release-all.yml here (not a workspace)" || no "release-all.yml is a workspace's: this repo has no members"
stray=$(find "$ROOT/plugins/jira-sdlc" \( -name release.sh -o -name cut-release.yml -o -name release.yml -o -name release-all.yml \) 2>/dev/null)
[ -z "$stray" ] && ok "nothing under plugins/jira-sdlc/ holds a copy (JSW-143)" || no "plugins/jira-sdlc/ holds a copy: ${stray//$ROOT\//}"
if command -v actionlint >/dev/null 2>&1; then
  if A=$(cd "$L" && mkdir -p tpl/.github/workflows && cp "$TPL"/*.yml tpl/.github/workflows/ && cd tpl && git init -q && actionlint 2>&1); then
    ok "actionlint: the templates are clean"
  else no "actionlint on the templates: $A"; fi
else echo "  skip  actionlint not installed"; fi

echo "== 8. no release hooks, no lab channel"
if grep -nE 'uses: *\./|actions: *write|before-tag|after-release' "$TPL/release.yml" >/dev/null; then
  no "release.yml still names a hook or actions: write: $(grep -nE 'uses: *\./|actions: *write|before-tag|after-release' "$TPL/release.yml" | head -3 | tr '\n' ' ')"
else ok "release.yml runs no hook and asks for no actions: write"; fi
for d in .github/release/before-tag .github/release/after-release .github/workflows/update_lab.yml; do
  [ -e "$ROOT/$d" ] && no "$d is back (JSW-142 retired it)" || ok "no $d"
done
SNAP="$ROOT/.github/workflows/docs-snapshot.yml"
if [ -f "$SNAP" ] && grep -qE '^  workflow_run:' "$SNAP" && grep -qE 'workflows: \[Release\]' "$SNAP" \
   && grep -qE '^  workflow_dispatch:' "$SNAP" && grep -q "conclusion == 'success'" "$SNAP"; then
  ok "docs-snapshot.yml runs on a successful Release run, and by dispatch"
else no "docs-snapshot.yml must run on workflow_run of Release (success only) and on workflow_dispatch"; fi

echo "== 9. a workspace's release-all: release-config, release-members, cut-body"
# A fake gh over the member remotes under $L/r9 (slug owner/repo = r9/<name>), with no `workflow run`: release-members
# starts no member workflow (JSW-143 revision). pr create records the release PR (its body kept); a merge tags v<next>
# at its branch, as the member's release.yml does. FAKE_GH_PR_FAIL=<slug>: pr create fails; FAKE_GH_RELEASE_FAIL=<slug>:
# the merge's release.yml fails (no tag, a failed run); FAKE_GH_NO_TAG=<slug>: the merge tags nothing.
mkdir -p "$L/fakebin" "$L/gh"
cat > "$L/fakebin/gh" <<'GH'
#!/usr/bin/env bash
echo "gh $*" >> "$FAKE_GH_DIR/log"
[ -n "${GH_TOKEN:-}" ] || { echo "gh: no GH_TOKEN" >&2; exit 4; }
verb="$1 $2"; shift 2
slug="" head="" body="" n=""
while [ $# -gt 0 ]; do
  case $1 in -R) slug=$2; shift 2 ;; --head) head=$2; shift 2 ;; --body-file) body=$2; shift 2 ;;
    --base|--state|--json|--jq|--workflow|--limit|--title) shift 2 ;; --merge|--draft) shift ;; *) n=$1; shift ;; esac
done
remote="$FAKE_GH_ROOT/$slug.git"; st="$FAKE_GH_DIR/${slug//\//_}"
case $verb in
  "pr list") [ -f "$st.pr" ] && [ "$(cut -d' ' -f2 "$st.pr")" = "$head" ] && [ ! -f "$st.merged" ] && cut -d' ' -f1 "$st.pr"; exit 0 ;;
  "run list") [ -f "$st.failed" ] && cat "$st.failed"; exit 0 ;;
  "pr create")
    [ "${FAKE_GH_PR_FAIL:-}" != "$slug" ] || { echo "pull request create failed: 403" >&2; exit 1; }
    git --git-dir="$remote" rev-parse -q --verify "refs/heads/$head" >/dev/null || { echo "no branch $head" >&2; exit 1; }
    n=$((RANDOM % 900 + 100)); echo "$n $head ${head#release/}" > "$st.pr"; rm -f "$st.merged"; cp "$body" "$st.body"
    echo "https://github.com/$slug/pull/$n"; exit 0 ;;
  "pr ready") exit 0 ;;
  "pr merge")
    [ "$(cut -d' ' -f1 "$st.pr")" = "$n" ] || { echo "no PR $n" >&2; exit 1; }
    touch "$st.merged"
    if [ "${FAKE_GH_RELEASE_FAIL:-}" = "$slug" ]; then
      echo "https://github.com/$slug/actions/runs/7" > "$st.failed"
    elif [ "${FAKE_GH_NO_TAG:-}" != "$slug" ]; then
      git --git-dir="$remote" tag "v$(cut -d' ' -f3 "$st.pr")" "release/$(cut -d' ' -f3 "$st.pr")"
    fi
    exit 0 ;;
esac
echo "fake gh: $verb not faked" >&2; exit 9
GH
chmod +x "$L/fakebin/gh"
export FAKE_GH_DIR="$L/gh" FAKE_GH_ROOT="$L"
mkdir -p "$L/r9"
# Each member's own stack.d/stack.conf records its branches (stack contract 4): z's are trunk and stable, the others'
# the usual.
base_of() { if [ "$1" = z ]; then echo trunk; else echo development; fi; }
prod_of() { if [ "$1" = z ]; then echo stable; else echo main; fi; }
for m in x y z p q; do
  git init -q -b "$(base_of $m)" "$L/s9-$m"; mkdir -p "$L/s9-$m/stack.d"
  sconf "$L/s9-$m/stack.d/stack.conf" none "$(base_of $m)" "$(prod_of $m)" minor none
  git -C "$L/s9-$m" add stack.d; commit "$L/s9-$m" "$m one" >/dev/null
  git init -q --bare -b "$(base_of $m)" "$L/r9/$m.git"
done
git -C "$L/s9-x" tag v1.0.0; X_PIN=$(git -C "$L/s9-x" rev-parse HEAD)          # released: skipped
git -C "$L/s9-y" tag v0.2.0; Y_PIN=$(commit "$L/s9-y" "y two")                   # past its tag: released as v0.3.0
Z_PIN=$(git -C "$L/s9-z" rev-parse HEAD)                                           # no tag: released as v0.1.0
P_PIN=$(git -C "$L/s9-p" rev-parse HEAD); Q_PIN=$(git -C "$L/s9-q" rev-parse HEAD)
for m in x y z p q; do git -C "$L/s9-$m" push -q --tags "$L/r9/$m.git" "$(base_of $m)"; done
git init -q --bare -b development "$L/r9/ws.git"
git init -q -b development "$L/ws9"; git -C "$L/ws9" remote add origin "$L/r9/ws.git"
for m in x y z p q; do
  git -C "$L/ws9" submodule add -q "../$m.git" "mem-$m" 2>/dev/null || git -C "$L/ws9" submodule add -q "$L/r9/$m.git" "mem-$m"
  git -C "$L/ws9" config -f .gitmodules "submodule.mem-$m.url" "../$m.git"
done
for m in x y z p q; do v=$(echo "$m" | tr a-z A-Z)_PIN; git -C "$L/ws9" update-index --cacheinfo "160000,${!v},mem-$m"; done
git -C "$L/ws9" add .gitmodules; git -C "$L/ws9" commit -q -m workspace; git -C "$L/ws9" push -q origin development
run9() { OUT=$(cd "$L/ws9" && PATH="$L/fakebin:$PATH" "$R" "$@" 2>"$L/err"); RC=$?; ERR=$(cat "$L/err"); }

run9 release-config
is "release-config with no stack.d/stack.conf: refused, naming the survey (no default)" "$RC $(grep -c /stack:survey <<<"$ERR")" "1 1"
mkdir -p "$L/ws9/stack.d"
printf 'Release bump: patch\nRelease members: mem-y mem-x\n' > "$L/ws9/stack.d/STACK.md"; run9 release-config
is "  …STACK.md's old Release lines: never read" "$RC" 1
sconf "$L/ws9/stack.d/stack.conf" "mem-x mem-y mem-z mem-p mem-q" development main patch "mem-y mem-x"; run9 release-config
is "  …RELEASE_BUMP and RELEASE_MEMBERS" "$RC $(echo $OUT)" "0 bump=patch members=mem-y mem-x"
sconf "$L/ws9/stack.d/stack.conf" "mem-x mem-y mem-z mem-p mem-q" development main huge none; run9 release-config
is "  …a bad bump refused" "$RC" 1
sconf "$L/ws9/stack.d/stack.conf" "mem-x mem-y mem-z mem-p mem-q mem-nope" development main minor "mem-x mem-nope"; run9 release-config
is "  …a member it doesn't pin refused" "$RC" 1
case $ERR in *mem-nope*) ok "  …naming it" ;; *) no "  …naming it (got: $ERR)" ;; esac
sconf "$L/ws9/stack.d/stack.conf" "mem-x mem-y mem-z mem-p mem-q" development main minor none; run9 release-config
is "  …none: no member" "$RC $(echo $OUT)" "0 bump=minor members="
sconf "$L/ws9/stack.d/stack.conf" "mem-x mem-y mem-z mem-p mem-q" development main minor "mem-x mem-y mem-z mem-p mem-q"
# Run 783's note: a submodule .gitmodules declares, last, that the commit doesn't pin ended the script on a silent 1.
git -C "$L/ws9" config -f .gitmodules submodule.mem-u.path mem-u; git -C "$L/ws9" config -f .gitmodules submodule.mem-u.url ../u.git
run9 release-config
is "  …a declared submodule the commit doesn't pin: not a silent exit 1" "$RC $(echo $OUT)" "0 bump=minor members=mem-x mem-y mem-z mem-p mem-q"
git -C "$L/ws9" checkout -q -- .gitmodules
# The workspace's own record (stack contract 4): its own branches only. A member's are the member's own stack.conf's.
rm -f "$L/ws9/stack.d/STACK.md"

export GH_TOKEN=fake RELEASE_WAIT_S=2 RELEASE_POLL_S=1
: > "$L/gh/log"
run9 release-members minor mem-x mem-y mem-z
is "release-members: x skipped, y and z released, in order" "$RC $(echo $OUT)" "0 mem-x skipped v1.0.0 mem-y released v0.3.0 mem-z released v0.1.0"
is "  …no member workflow started (cut here, not by its cut-release.yml)" "$(grep -c 'workflow' "$L/gh/log")" 0
is "  …nothing for the released one" "$(grep -c 'r9/x' "$L/gh/log")" 0
is "  …each other's release branch pushed from its base (z's: trunk)" \
  "$(git --git-dir="$L/r9/y.git" rev-parse release/0.3.0) $(git --git-dir="$L/r9/z.git" rev-parse release/0.1.0)" \
  "$(git --git-dir="$L/r9/y.git" rev-parse development) $(git --git-dir="$L/r9/z.git" rev-parse trunk)"
is "  …its PR into its production branch opened (y: main, z: stable), a draft, as the cut opens it" \
  "$(grep -c 'pr create -R r9/y --base main --head release/0\.3\.0 --draft --title Release v0\.3\.0' "$L/gh/log") $(grep -c 'pr create -R r9/z --base stable --head release/0\.1\.0 --draft --title Release v0\.1\.0' "$L/gh/log")" "1 1"
is "  …an open one looked for on that branch too" "$(grep -c 'pr list -R r9/z --head release/0\.1\.0 --base stable' "$L/gh/log")" 1
case $(cat "$L/gh/r9_y.body") in *"Release cut from development."*"release.yml then tags v0.3.0"*) ok "  …with cut-release's body (the token's: no CI line)" ;; *) no "  …with cut-release's body (got: $(cat "$L/gh/r9_y.body"))" ;; esac
case $(cat "$L/gh/r9_z.body") in *"Release cut from trunk."*"merge it into stable."*"merges stable"*"back into trunk"*) ok "  …z's body names its own branches" ;; *) no "  …z's body names its own branches (got: $(cat "$L/gh/r9_z.body"))" ;; esac
grep -q "passed CI" "$L/gh/r9_y.body" && no "  …opened with the token: its checks run, no 'passed CI' line" || ok "  …opened with the token: no 'passed CI' line"
is "  …then marked ready and merged" "$(grep -c 'pr ready .* -R r9/[yz]' "$L/gh/log") $(grep -c 'pr merge .* -R r9/[yz] --merge' "$L/gh/log")" "2 2"
run9 member-states
is "  …y and z now released" "$(echo "$OUT" | grep -E '^mem-[xyz] ' | tr '\n' ' ')" "mem-x released v1.0.0 mem-y released v0.3.0 mem-z released v0.1.0 "
# An open release PR (a rerun after a stop) is taken as it is, no second cut.
git --git-dir="$L/r9/p.git" branch release/0.1.0 development; echo "321 release/0.1.0 0.1.0" > "$L/gh/r9_p.pr"
: > "$L/gh/log"
run9 release-members minor mem-p
is "an open release PR: merged, no new cut" "$RC $(echo $OUT) $(grep -c 'pr create' "$L/gh/log")" "0 mem-p released v0.1.0 0"
# A cut that fails stops it before the next member; so do a failed release.yml and a tag that never comes.
Q2=$(commit "$L/s9-q" "q two"); git -C "$L/s9-q" push -q "$L/r9/q.git" development
Z2=$(commit "$L/s9-z" "z two"); git -C "$L/s9-z" push -q "$L/r9/z.git" trunk
git -C "$L/ws9" update-index --cacheinfo "160000,$Q2,mem-q"; git -C "$L/ws9" update-index --cacheinfo "160000,$Z2,mem-z"
git -C "$L/ws9" commit -q -m "q and z move on"
: > "$L/gh/log"
OUT=$(cd "$L/ws9" && FAKE_GH_PR_FAIL=r9/q PATH="$L/fakebin:$PATH" "$R" release-members minor mem-q mem-z 2>"$L/err"); RC=$?; ERR=$(cat "$L/err")
is "a cut that fails (its PR refused): stopped, exit 1" "$RC '$OUT'" "1 ''"
case $ERR in *"mem-q: can't open r9/q's release PR from release/0.1.0"*"Pull requests: write"*) ok "  …naming the member and the permission" ;; *) no "  …naming the member and the permission (got: $ERR)" ;; esac
is "  …the next member never started" "$(grep -c 'r9/z' "$L/gh/log")" 0
SECONDS=0; : > "$L/gh/log"
OUT=$(cd "$L/ws9" && RELEASE_WAIT_S=30 FAKE_GH_RELEASE_FAIL=r9/z PATH="$L/fakebin:$PATH" "$R" release-members minor mem-z mem-q 2>"$L/err"); RC=$?; ERR=$(cat "$L/err")
is "a failed release.yml: stopped, exit 1, the next member not started" "$RC '$OUT' $(grep -c 'r9/q' "$L/gh/log")" "1 '' 0"
case $ERR in *"mem-z"*"its release.yml failed: https://github.com/r9/z/actions/runs/7"*) ok "  …naming its run (gh run list)" ;; *) no "  …naming its run (got: $ERR)" ;; esac
[ "$SECONDS" -lt 20 ] && ok "  …at once, not after the wait" || no "  …at once, not after the wait (took ${SECONDS}s)"
rm -f "$L/gh/r9_z.failed"
OUT=$(cd "$L/ws9" && FAKE_GH_NO_TAG=r9/z PATH="$L/fakebin:$PATH" "$R" release-members minor mem-z mem-q 2>"$L/err"); RC=$?; ERR=$(cat "$L/err")
is "no tag after the merge: stopped once the wait is over" "$RC '$OUT'" "1 ''"
case $ERR in *"mem-z"*"tagging v0.2.0: nothing after 2s"*) ok "  …saying so" ;; *) no "  …saying so (got: $ERR)" ;; esac
# No token: refused for a member that needs a release; fine when every one is released.
OUT=$(cd "$L/ws9" && GH_TOKEN="" PATH="$L/fakebin:$PATH" "$R" release-members minor mem-x mem-q 2>"$L/err"); RC=$?; ERR=$(cat "$L/err")
is "no token, a member to release: refused after the released one" "$RC $(echo $OUT)" "1 mem-x skipped v1.0.0"
case $ERR in *"mem-q"*RELEASE_MEMBERS_TOKEN*) ok "  …naming the member and the secret" ;; *) no "  …naming the member and the secret (got: $ERR)" ;; esac
OUT=$(cd "$L/ws9" && GH_TOKEN="" PATH="$L/fakebin:$PATH" "$R" release-members minor mem-x mem-y 2>&1); RC=$?
is "no token, every member released: fine" "$RC $(echo $OUT)" "0 mem-x skipped v1.0.0 mem-y skipped v0.3.0"
run9 release-members minor mem-nope; is "an unknown member refused" "$RC" 1
# Released, the workspace's cut pins them all.
OUT=$(cd "$L/ws9" && PATH="$L/fakebin:$PATH" "$R" release-members minor mem-q mem-z 2>&1); RC=$?
is "then q and z released" "$RC $(echo $OUT)" "0 mem-q released v0.1.0 mem-z released v0.2.0"
git -C "$L/ws9" switch -q -c release/0.1.0
OUT=$(cd "$L/ws9" && "$R" pin-members 0.1.0 2>&1); RC=$?
is "  …and the cut pins every member at its release" "$RC $(echo "$OUT" | awk '{ print $1 "=" $2 }' | tr '\n' ' ')" \
  "0 mem-x=v1.0.0 mem-y=v0.3.0 mem-z=v0.2.0 mem-p=v0.1.0 mem-q=v0.1.0 "
# A member with submodules of its own: refused (its cut would pin them: its own Cut release's work), nothing pushed.
git init -q -b development "$L/s9-w"; printf '[submodule "v"]\n\tpath = v\n\turl = ../v.git\n' > "$L/s9-w/.gitmodules"
git -C "$L/s9-w" add .gitmodules; git -C "$L/s9-w" commit -q -m "w with a submodule"; W_PIN=$(git -C "$L/s9-w" rev-parse HEAD)
git init -q --bare -b development "$L/r9/w.git"; git -C "$L/s9-w" push -q "$L/r9/w.git" development
git -C "$L/ws9" config -f .gitmodules submodule.mem-w.path mem-w; git -C "$L/ws9" config -f .gitmodules submodule.mem-w.url ../w.git
git -C "$L/ws9" update-index --add --cacheinfo "160000,$W_PIN,mem-w"; git -C "$L/ws9" add .gitmodules; git -C "$L/ws9" commit -q -m "mem-w"
run9 release-members minor mem-w
is "a member with submodules of its own: refused, nothing pushed" "$RC $(git --git-dir="$L/r9/w.git" for-each-ref refs/heads/release | wc -l | tr -d ' ')" "1 0"
case $ERR in *"mem-w: it has submodules of its own"*) ok "  …saying so" ;; *) no "  …saying so (got: $ERR)" ;; esac
# A member's branches are its own stack.conf's, at the commit the workspace pins (stack contract 4): none there, refused.
# addmem <m> <its own stack.conf's text, or empty for none>: a member repo on development, pinned in ws9.
addmem() {
  git init -q -b development "$L/s9-$1"
  if [ -n "$2" ]; then
    mkdir -p "$L/s9-$1/stack.d"; printf '%b\n' "$2" > "$L/s9-$1/stack.d/stack.conf"; git -C "$L/s9-$1" add stack.d
  fi
  git -C "$L/s9-$1" commit -q --allow-empty -m "$1 one"
  git init -q --bare -b development "$L/r9/$1.git"; git -C "$L/s9-$1" push -q "$L/r9/$1.git" development
  git -C "$L/ws9" config -f .gitmodules "submodule.mem-$1.path" "mem-$1"
  git -C "$L/ws9" config -f .gitmodules "submodule.mem-$1.url" "../$1.git"
  git -C "$L/ws9" update-index --add --cacheinfo "160000,$(git -C "$L/s9-$1" rev-parse HEAD),mem-$1"
  git -C "$L/ws9" add .gitmodules; git -C "$L/ws9" commit -q -m "mem-$1"
}
addmem a ""                                    # no stack.conf of its own
addmem b "MEMBERS=none\\nRELEASE_BUMP=minor\\nRELEASE_MEMBERS=none"   # one with no branches
addmem c "MEMBERS=none\\nBASE_BRANCH=development\\nPRODUCTION_BRANCH=main\\nRELEASE_BUMP=minor\\nRELEASE_MEMBERS=none"   # a good one
A_PIN=$(git -C "$L/ws9" ls-tree HEAD -- mem-a | awk '{ print $3 }')
: > "$L/gh/log"
run9 release-members minor mem-a
is "a member with no stack.d/stack.conf of its own at its pin: refused, nothing pushed" \
  "$RC $(git --git-dir="$L/r9/a.git" for-each-ref refs/heads/release | wc -l | tr -d ' ')" "1 0"
case $ERR in *"mem-a: no stack.d/stack.conf at the commit it is pinned at (${A_PIN:0:12})"*"/stack:survey"*) ok "  …naming it and what to write" ;; *) no "  …naming it and what to write (got: $ERR)" ;; esac
run9 release-members minor mem-b
is "a member whose own stack.conf records no branches: refused, nothing pushed" \
  "$RC $(git --git-dir="$L/r9/b.git" for-each-ref refs/heads/release | wc -l | tr -d ' ')" "1 0"
case $ERR in *"mem-b's stack.d/stack.conf at "*"sets no BASE_BRANCH"*) ok "  …naming it" ;; *) no "  …naming it (got: $ERR)" ;; esac
is "  …no release PR opened for either" "$(grep -c 'pr create' "$L/gh/log")" 0
# Read before any cut: c (fine, unreleased) named before a (refused) is not cut either.
: > "$L/gh/log"
run9 release-members minor mem-c mem-a
is "a member refused after one to release: refused before either is cut" \
  "$RC '$OUT' $(wc -l < "$L/gh/log" | tr -d ' ') $(git --git-dir="$L/r9/c.git" for-each-ref refs/heads/release | wc -l | tr -d ' ')" "1 '' 0 0"
unset GH_TOKEN RELEASE_WAIT_S RELEASE_POLL_S
printf 'mem-x v1.0.0 %s\nmem-y v0.3.0 %s\n' "$X_PIN" "$Y_PIN" > "$L/m.txt"
run_ws cut-body 0.4.0 release/0.4.0 no "$L/m.txt"
case $OUT in *"Members, each pinned at its release:"*"- mem-x v1.0.0"*"- mem-y v0.3.0"*) ok "cut-body: each member's version" ;; *) no "cut-body: each member's version (got: $OUT)" ;; esac
case $OUT in *"passed CI on development"*) ok "  …without the token: its content passed CI on development" ;; *) no "  …without the token, says it passed CI on development (got: $OUT)" ;; esac
run_ws cut-body 0.4.0 release/0.4.0 yes
case $OUT in *"passed CI"*|*Members*) no "  …with the token, nor members: neither line (got: $OUT)" ;; *"merge it into main"*) ok "  …with the token and no members: the steps only" ;; *) no "  …the steps (got: $OUT)" ;; esac
OUT=$("$R" 2>&1); RC=$?
case "$RC $OUT" in "2 "*"release-members"*"Environment:"*"RELEASE_POLL_S"*"Exit 0 done"*) ok "usage: the verbs and the Environment lines (run 783's note)" ;; *) no "usage: the verbs and the Environment lines (got $RC: $OUT)" ;; esac
RA="$TPL/release-all.yml"
if grep -q 'uses: ./.github/workflows/cut-release.yml' "$RA" && grep -q 'needs: members' "$RA" && grep -q 'secrets: inherit' "$RA" \
   && grep -q '^  workflow_call:' "$TPL/cut-release.yml" && grep -q 'release.sh release-members' "$RA"; then
  ok "release-all.yml: the members job, then cut-release.yml (workflow_call) with the secrets"
else no "release-all.yml must run release-members, then call cut-release.yml (needs: members, secrets: inherit)"; fi
c=$(grep -c 'secrets.RELEASE_MEMBERS_TOKEN || github.token' "$TPL/cut-release.yml")
is "cut-release.yml pushes and opens its PR with RELEASE_MEMBERS_TOKEN when set" "$c" 2

echo "== 10. the branches: stack.d/stack.conf, no default"
B="$L/b10"; git init -q -b trunk "$B"; git -C "$B" commit -q --allow-empty -m one
runb() { OUT=$(cd "$B" && "$R" "$@" 2>"$L/err"); RC=$?; ERR=$(cat "$L/err"); }
mkdir -p "$B/stack.d"; printf '# Stack: b10\n\nBranches: . base=trunk production=stable\n' > "$B/stack.d/STACK.md"
runb branches
is "no stack.d/stack.conf (a STACK.md Branches line is never read): refused" "$RC '$OUT'" "1 ''"
case $ERR in *"no stack.d/stack.conf:"*"/stack:survey"*) ok "  …saying what to write" ;; *) no "  …saying what to write (got: $ERR)" ;; esac
OUT=$(cd "$B" && RELEASE_BASE_BRANCH=development RELEASE_PRODUCTION_BRANCH=main "$R" cut-body 1.0.0 release/1.0.0 yes 2>/dev/null); RC=$?
is "  …the old environment variables are no default: cut-body refused too" "$RC '$OUT'" "1 ''"
OUT=$(cd "$B" && "$R" back-merge v1.0.0 2>/dev/null); is "  …and back-merge" "$? '$OUT'" "1 ''"
rm "$B/stack.d/STACK.md"
# One record per repo: the member's own stack.conf holds its branches, never the workspace's.
sconf "$B/stack.d/stack.conf" lib trunk stable minor none
mkdir -p "$B/lib/stack.d"; sconf "$B/lib/stack.d/stack.conf" none dev prod minor none
runb branches; is "this repo's stack.conf: trunk and stable" "$RC $(echo $OUT)" "0 base=trunk production=stable"
runb branches lib; is "a member's: its own checked-out stack.conf, not this one's" "$RC $(echo $OUT)" "0 base=dev production=prod"
runb branches other; is "a member with no stack.conf of its own: refused" "$RC" 1
case $ERR in *"no other/stack.d/stack.conf"*"/stack:survey"*) ok "  …saying what to write" ;; *) no "  …saying what to write (got: $ERR)" ;; esac
rm -rf "$B/lib"
for bad in "BASE_BRANCH=trunk production" "BASE_BRANCH=a..b" "PRODUCTION_BRANCH=trunk" "BASE_BRANCH= trunk"; do
  sconf "$B/stack.d/stack.conf" none trunk stable minor none
  k=${bad%%=*}; sed -i "s|^$k=.*|$bad|" "$B/stack.d/stack.conf"
  runb branches; is "'$bad': refused" "$RC '$OUT'" "1 ''"
done
sconf "$B/stack.d/stack.conf" none trunk stable minor none; echo 'BASE_BRANCH=dev' >> "$B/stack.d/stack.conf"
runb branches; is "a key twice: refused" "$RC" 1
case $ERR in *"BASE_BRANCH is set twice"*) ok "  …saying so" ;; *) no "  …saying so (got: $ERR)" ;; esac
sconf "$B/stack.d/stack.conf" none trunk stable minor none
runb cut-body 1.1.0 release/1.1.0 no
case $OUT in *"Release cut from trunk."*"merge it into stable."*"merges stable"*"back into trunk"*"passed CI on trunk"*) ok "cut-body names the record's branches" ;; *) no "cut-body names the record's branches (got: $OUT)" ;; esac
# back-merge with other names: stable (a hotfix on it) merged into trunk, pushed; no development or main appears.
git init -q --bare -b trunk "$L/b10.git"; git -C "$B" remote add origin "$L/b10.git"
git -C "$B" add stack.d; git -C "$B" commit -q -m record; git -C "$B" push -q origin trunk
git -C "$B" switch -q -c stable; echo hot > "$B/HOT"; git -C "$B" add HOT; git -C "$B" commit -q -m "a hotfix"
git -C "$B" push -q origin stable
runb back-merge v1.0.1
is "back-merge: stable into trunk, pushed" "$RC $OUT" "0 synced=pushed"
is "  …trunk has the hotfix" "$(git --git-dir="$L/b10.git" show trunk:HOT 2>/dev/null)" hot
is "  …a merge commit named for the record's branches" "$(git --git-dir="$L/b10.git" log -1 --format=%s trunk)" "chore: sync stable into trunk after v1.0.1"
is "  …no other branch made" "$(git --git-dir="$L/b10.git" for-each-ref --format='%(refname:short)' refs/heads | tr '\n' ' ')" "stable trunk "
# The templates name no branch: no env: default, no trigger filter, nothing but the record.
named=$(for f in "$TPL"/*.yml "$R"; do grep -nvE '^[[:space:]]*#' "$f" | grep -wE 'development|main|RELEASE_BASE_BRANCH|RELEASE_PRODUCTION_BRANCH' | sed "s#^#$(basename "$f"):#"; done)
is "the templates name no branch outside their comments" "$named" ""
awk '/^on:/,/^permissions:/' "$TPL/release.yml" | grep -q 'branches' && no "release.yml's trigger filters branches: the record decides" || ok "release.yml's trigger filters no branch (its first job reads the record)"
# The stack-conf cases (the stack plugin's contracts/stack-conf.txt) through release.sh's own reader, the block
# byte-identical to _stack.sh's (check-stack.sh runs the same cases through _stack.sh's and lib.sh's).
while IFS= read -r line; do
  case $line in "ok "*) ok "release.sh: ${line#ok }" ;; *) no "release.sh: ${line#FAIL }" ;; esac
done < <(bash "$ROOT/scripts/lib/stack-conf-cases.sh" "$R"; bash "$ROOT/scripts/lib/stack-conf-cases.sh" --same "$ROOT/plugins/stack/skills/_shared/scripts/_stack.sh" "$R")

echo
echo "$PASS passed, $FAIL failed"
[ "$FAIL" = 0 ]
