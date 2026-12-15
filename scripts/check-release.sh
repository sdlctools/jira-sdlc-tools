#!/usr/bin/env bash
# check-release.sh — the generic release workflows' logic (JSW-141): plugins/jira-sdlc/skills/_shared/release/release.sh,
# which cut-release.yml and release.yml only call, tested here on scratch repos instead of on a real release run.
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
#   5. member-versions: each member's release, or untagged with its commit.
#   6. back-merge: main (the release's pins) into development (its own pins, moved on since): development's gitlinks
#      unchanged, main's other changes merged, pushed; up to date: nothing; a conflict outside the gitlinks: a sync
#      branch from main pushed, development untouched.
#   7. The plugins repo runs the pair it ships: .github/workflows/{cut-release,release}.yml and .github/release/release.sh
#      are byte-identical to skills/_shared/release/'s; actionlint (when installed) is clean on the templates.
#   8. No release hooks and no lab channel (JSW-142): release.yml runs no .github/release/<hook>/ action and asks for no
#      actions: write; this repo has no before-tag/ or after-release/ hook and no update_lab.yml; its own release step,
#      the docs snapshot, is docs-snapshot.yml on workflow_run of Release.
#
#   bash scripts/check-release.sh      (from the repo root; bash, git and awk; a few seconds)
#
# Exit 0 every check passed; 1 at least one failed, named on stdout.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
TPL="$ROOT/plugins/jira-sdlc/skills/_shared/release"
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
# run <args…>: release.sh's stdout in OUT, stderr in ERR, exit in RC
run() { OUT=$("$R" "$@" 2>"$L/err"); RC=$?; ERR=$(cat "$L/err"); }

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

echo "== 5. member-versions"
run_ws member-versions
is "each member's release" "$RC $(echo $OUT)" "0 mem-a v1.3.0 mem-b v2.1.0 mem-c v0.1.0"
git -C "$L/ws" switch -q development
run_ws member-versions
is "a pin with no release: untagged, its commit" "$(echo $OUT)" "mem-a v1.2.0 mem-b v2.1.0 mem-c untagged $C_PIN"

echo "== 6. back-merge"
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

echo "== 7. the plugins repo runs the pair it ships"
for f in workflows/cut-release.yml workflows/release.yml release/release.sh; do
  if cmp -s "$TPL/$(basename "$f")" "$ROOT/.github/$f"; then ok ".github/$f is the template's"
  else no ".github/$f differs from skills/_shared/release/$(basename "$f") (cp the template over it)"; fi
done
[ -x "$ROOT/.github/release/release.sh" ] && [ -x "$R" ] && ok "release.sh is executable in both places" || no "release.sh must be executable (chmod +x)"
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

echo
echo "$PASS passed, $FAIL failed"
[ "$FAIL" = 0 ]
