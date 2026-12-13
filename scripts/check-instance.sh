#!/usr/bin/env bash
# check-instance.sh — regression checks for instance.sh's numbers (the stack contract 2's rules, item 410): a
# checkout's N comes from its kind's range, and the owner file in N's home is the one record.
#
#   1. An issue's N is ISSUE_RANGE's first + (its number mod the size); one whose N another checkout holds (its key
#      a multiple of the size apart) takes the next free N, wrapping round, and says so.
#   2. assign is idempotent, and keeps an N the checkout holds, whatever the rules say (one from before the ranges
#      too); a playground's name (playground-<name>) and a job's (job-<id>) take the lowest free N of their range;
#      anything else is refused.
#   3. lookup reads only the checkout's own N; none → instance=none; release frees it.
#   4. Concurrent assigns (many checkouts, one key) get distinct Ns, and many of one checkout one N, with no lock:
#      the owner file is created exclusively.
#   5. A full range refuses (full=, exit 2), and records nothing.
#   6. A checkout holding two Ns: lookup and assign refuse (claims=). A home with only logs (torn down) is free.
#   7. The writing guide's .jst/bootstrap.sh and teardown.sh, with a fake ./stack:
#      without JST_INSTANCE they act on the worktree's N only, and refuse
#      (touching nothing) when it has none; JST_INSTANCE=<N> teardown.sh refuses an
#      N the worktree doesn't own.
#   8. A bad resources.conf: a misaligned range is refused, naming the nearest aligned block; overlapping ranges too.
#   9. The example stack's clone and discard (stack.d/main.sh), on a scratch main checkout with a member named unlike
#      its path: the member cut from its .gitmodules branch, read by name; a bootstrap step's own exit 3 takes one N
#      and prints a valid line; N held meanwhile takes the next; every N taken meanwhile refuses, nothing made; a
#      playground whose folder is gone is discarded from the main checkout, its unpushed commits counted first (the
#      root's, and each member's HEAD, branches and stash, never its tags, in its git dir found by its submodule name:
#      review runs 694 and 696); a root left detached has its own entry removed, its path matched normalised (..);
#      a git dir matching no member, or a failed read, refuses. A failed clone removes only what its own worktree add
#      made: a path git still lists (an older worktree, its folder deleted) is refused before anything (review run 698).
#
# Runs against a scratch HOME (the homes live under ~/.local/state/<NAME_PREFIX>/), so it never touches real ones.
#
# Usage:  bash scripts/check-instance.sh
# Exit 0 — every check passed. Exit 1 — at least one failed, named on stdout.

set -u
cd "$(dirname "$0")/.." || exit 1
ROOT=$PWD
INST="$ROOT/plugins/jira-sdlc/skills/_shared/scripts/posix/instance.sh"
GUIDE="$ROOT/plugins/jira-sdlc/skills/_shared/stack/writing-guide.md"

LAB=$(cd "$(mktemp -d)" && pwd -P)
cleanup() { rm -rf "$LAB"; }
trap cleanup EXIT
export HOME="$LAB/home"; mkdir -p "$HOME"
PREFIX=jstcheck$$
STATE="$HOME/.local/state/$PREFIX"

PASS=0; FAIL=0
ok() { PASS=$((PASS+1)); printf '  ok    %s\n' "$1"; }
no() { FAIL=$((FAIL+1)); printf '  FAIL  %s\n' "$1"; }
is() { if [ "$2" = "$3" ]; then ok "$1"; else no "$1 (want '$3', got '$2')"; fi; }

conf() { # conf <file> <issue range> <playground range> [<job range> <trial range>]
  printf 'NAME_PREFIX=%s\nISSUE_RANGE=%s\nPLAYGROUND_RANGE=%s\nJOB_RANGE=%s\nTRIAL_RANGE=%s\n' \
    "$PREFIX" "$2" "$3" "${4:-192-223}" "${5:-224-239}" > "$1"
}
CONF="$LAB/resources.conf"; conf "$CONF" 64-127 128-191
co() { mkdir -p "$LAB/co/$1"; printf '%s\n' "$LAB/co/$1"; }   # a checkout (a live directory)
inst() { (cd "$LAB" && bash "$INST" "$@" --conf "$CONF"); }
val() { sed -n "s/^$1=//p"; }                                  # val <key> < output

echo "== 1. an issue's N, and the fallback =="
is "JSW-128's N: 64 + 128 mod 64" "$(inst number JSW-128 | val instance)" 64
is "JSW-27's N: 64 + 27" "$(inst number JSW-27 | val instance)" 91
A=$(co a) B=$(co b) C=$(co c)
NA=$(inst assign JSW-128 --checkout "$A" | val instance)
NB=$(inst assign JSW-192 --checkout "$B" 2>"$LAB/err" | val instance)
is "the first gets its N" "$NA" 64
is "a key 64 apart, its N held, takes the next free one" "$NB" 65
if grep -q 'would be N=64, held by' "$LAB/err"; then ok "assign says it moved"; else no "no move note: $(cat "$LAB/err")"; fi
is "a key nothing collides with gets its own N" "$(inst assign JSW-27 --checkout "$C" | val instance)" 91
is "assign records the checkout in N's owner file" "$(cat "$STATE/i$NB/owner")" "$B"
W=$(co wrap); mkdir -p "$STATE/i127"; echo "$A" > "$STATE/i127/owner"
is "the fallback wraps round the range (JSW-63: 127 held → 64, 65 held → 66)" "$(inst assign JSW-63 --checkout "$W" 2>/dev/null | val instance)" 66
rm -rf "$STATE/i127" "$STATE/i66"

echo "== 2. idempotent; a held N is kept; playgrounds and jobs =="
is "assign again: same N" "$(inst assign JSW-128 --checkout "$A" | val instance)" "$NA"
is "assign again (moved one): same N" "$(inst assign JSW-192 --checkout "$B" | val instance)" "$NB"
D=$(co d); mkdir -p "$STATE/i5"; echo "$D" > "$STATE/i5/owner"
is "assign keeps an N the checkout holds, even outside the ranges" "$(inst assign JSW-29 --checkout "$D" | val instance)" 5
is "assign's home" "$(inst assign JSW-128 --checkout "$A" | val home)" "$STATE/i$NA"
P=$(co p) Q=$(co q) J=$(co j)
is "a playground: the lowest free N of PLAYGROUND_RANGE" "$(inst assign playground-tab-layout --checkout "$P" | val instance)" 128
is "  …the next one, the next" "$(inst assign playground-other --checkout "$Q" | val instance)" 129
is "  …and again: the same N" "$(inst assign playground-tab-layout --checkout "$P" | val instance)" 128
is "a job: the lowest free N of JOB_RANGE" "$(inst assign job-12 --checkout "$J" | val instance)" 192
is "number names what assign would pick now" "$(inst number playground-x | val instance)" 130
is "a name with capitals or underscores is refused (exit 1)" \
  "$(inst assign playground-Tab_Layout --checkout "$P" 2>&1; echo "exit=$?")" \
  "$(printf 'instance: not an issue key, playground-<name> or job-<id>: playground-Tab_Layout\nexit=1')"
is "so is a bare name" "$(inst number tab-layout 2>&1; echo "exit=$?")" \
  "$(printf 'instance: not an issue key, playground-<name> or job-<id>: tab-layout\nexit=1')"
inst release 128 >/dev/null; inst release 129 >/dev/null
is "a released playground N is reused" "$(inst assign playground-third --checkout "$(co r)" | val instance)" 128

echo "== 3. lookup =="
is "lookup A" "$(inst lookup --checkout "$A" | val instance)" "$NA"
is "lookup B" "$(inst lookup --checkout "$B" | val instance)" "$NB"
is "lookup B's home" "$(inst lookup --checkout "$B" | val home)" "$STATE/i$NB"
E=$(co e)
is "lookup of a checkout with no N" "$(inst lookup --checkout "$E" | val instance)" none
(cd "$A" && bash "$INST" lookup --conf "$CONF" | val instance) > "$LAB/out"
is "lookup from inside the checkout" "$(cat "$LAB/out")" "$NA"
inst release "$NB" >/dev/null
is "lookup after release" "$(inst lookup --checkout "$B" | val instance)" none
is "the released N goes to the next key that wants it" "$(inst assign JSW-192 --checkout "$(co b2)" 2>/dev/null | val instance)" "$NB"

echo "== 4. concurrent assigns =="
rm -rf "$STATE"
for i in $(seq 1 12); do co "p$i" >/dev/null; done
for i in $(seq 1 12); do (inst assign JSW-27 --checkout "$LAB/co/p$i" 2>/dev/null | val instance > "$LAB/p$i.n") & done
wait
got=$(cat "$LAB"/p*.n | sort -n); uniq=$(printf '%s\n' "$got" | sort -un | grep -c .)
is "12 concurrent assigns: 12 Ns" "$(printf '%s\n' "$got" | grep -c .)" 12
is "all distinct" "$uniq" 12
is "each home names its own checkout" "$(for i in $(seq 1 12); do cat "$STATE/i$(cat "$LAB/p$i.n")/owner"; done | sort -u | grep -c .)" 12
# One checkout, many assigns at once (the reviewer's 30 trials): it ends with one N, and every run says that N.
bad=0
for t in $(seq 1 30); do
  rm -rf "$STATE" "$LAB"/s*.n; S=$(co "same$t")
  for i in $(seq 1 6); do (inst assign JSW-27 --checkout "$S" 2>/dev/null | val instance > "$LAB/s$i.n") & done
  wait
  held=$(grep -lx "$S" "$STATE"/i*/owner 2>/dev/null | grep -c .)
  said=$(cat "$LAB"/s*.n | sort -u)
  [ "$held" = 1 ] && [ "$said" = "$(grep -lx "$S" "$STATE"/i*/owner | sed 's|.*/i\([0-9]*\)/owner|\1|')" ] || bad=$((bad + 1))
done
is "6 concurrent assigns of one checkout, 30 times: one N each time, the one every run printed" "$bad" 0

echo "== 5. a full range =="
SMALL="$LAB/small.conf"; conf "$SMALL" 2-3 4-7 8-15 16-31
small() { (cd "$LAB" && bash "$INST" "$@" --conf "$SMALL"); }
rm -rf "$STATE"
F1=$(co f1) F2=$(co f2) F3=$(co f3)
small assign JSW-1 --checkout "$F1" >/dev/null; small assign JSW-2 --checkout "$F2" >/dev/null
out=$(small assign JSW-3 --checkout "$F3" 2>"$LAB/err"); rc=$?
is "a third issue in 2-3 exits 2" "$rc" 2
is "it says full=" "$(printf '%s\n' "$out" | val full)" 2-3
if grep -q 'no free N in ISSUE_RANGE 2-3' "$LAB/err"; then ok "with a reason"; else no "reason: $(cat "$LAB/err")"; fi
is "and records nothing" "$(small lookup --checkout "$F3" | val instance)" none

echo "== 6. two Ns, a torn-down home =="
rm -rf "$STATE"
G=$(co g)
mkdir -p "$STATE/i70" "$STATE/i71"; echo "$G" > "$STATE/i70/owner"; echo "$G" > "$STATE/i71/owner"
out=$(inst lookup --checkout "$G" 2>/dev/null); rc=$?
is "lookup of two Ns exits 2" "$rc" 2
is "with claims=" "$(printf '%s\n' "$out" | val claims)" 70,71
out=$(inst assign JSW-27 --checkout "$G" 2>/dev/null); rc=$?
is "assign with two Ns exits 2" "$rc:$(printf '%s\n' "$out" | val claims)" 2:70,71
rm -rf "$STATE"; mkdir -p "$STATE/i91/logs"
is "a home with only logs (torn down) is free" "$(inst assign JSW-27 --checkout "$(co h)" | val instance)" 91

echo "== 7. the writing guide's hooks =="
rm -rf "$STATE"
hook() { # hook <bootstrap|teardown> — the guide's block for .jst/<name>.sh
  awk -v want="# .jst/$1.sh:" '/^```bash$/ {inb=1; buf=""; next} /^```$/ && inb {if (hit) {printf "%s", buf; exit} inb=0; next}
    inb {buf = buf $0 "\n"; if (index($0, want) == 1) hit=1}' "$GUIDE"
}
mkwt() { # mkwt <name> — a worktree-shaped checkout with the guide's hooks and a fake ./stack
  local w="$LAB/wt/$1"; mkdir -p "$w/.jst" "$w/stack.d"
  cp "$CONF" "$w/stack.d/resources.conf"
  hook bootstrap > "$w/.jst/bootstrap.sh"; hook teardown > "$w/.jst/teardown.sh"
  printf '#!/usr/bin/env bash\necho "$*" >> "%s/stack.calls"\n' "$w" > "$w/stack"
  chmod +x "$w/stack" "$w/.jst/"*.sh; printf '%s\n' "$w"
}
W1=$(mkwt w1) W2=$(mkwt w2) W3=$(mkwt w3)
if [ -s "$W1/.jst/teardown.sh" ] && [ -s "$W1/.jst/bootstrap.sh" ]; then ok "both hooks found in the guide"; else no "a hook is missing from $GUIDE"; fi
bash -n "$W1/.jst/teardown.sh" && bash -n "$W1/.jst/bootstrap.sh" && ok "both parse" || no "a hook doesn't parse"
grep -q cksum "$W1/.jst/teardown.sh" "$W1/.jst/bootstrap.sh" && no "a hook still hashes the key" || ok "no hook hashes the key"
N1=$(inst assign JSW-27 --checkout "$W1" | val instance); N2=$(inst assign JSW-29 --checkout "$W2" | val instance)
JST_ISSUE_KEY=JSW-29 bash "$W2/.jst/teardown.sh" 2>/dev/null
is "teardown.sh acts on its own claim" "$(cat "$W2/stack.calls" 2>/dev/null | tr '\n' ';')" "stop --instance $N2;teardown --instance $N2;"
[ ! -e "$W1/stack.calls" ] && ok "and not on the other worktree's" || no "it ran in the other worktree"
is "teardown.sh releases its claim" "$(inst lookup --checkout "$W2" | val instance)" none
is "and keeps the other's" "$(inst lookup --checkout "$W1" | val instance)" "$N1"
rm -f "$W2/stack.calls"
JST_INSTANCE=$N1 bash "$W2/.jst/teardown.sh" 2>"$LAB/err"; rc=$?
is "JST_INSTANCE=<another worktree's N> teardown.sh refuses" "$rc" 2
[ ! -e "$W2/stack.calls" ] && ok "touching nothing" || no "it ran ./stack: $(cat "$W2/stack.calls")"
grep -q "owner: $W1" "$LAB/err" && ok "naming the owner" || no "reason: $(cat "$LAB/err")"
is "and never releases another worktree's claim" "$(inst lookup --checkout "$W1" | val instance)" "$N1"
JST_ISSUE_KEY=JSW-27 bash "$W1/.jst/bootstrap.sh" 2>/dev/null
is "bootstrap.sh starts its own claim" "$(cat "$W1/stack.calls" | tr '\n' ';')" "start --instance $N1;"
JST_ISSUE_KEY=JSW-31 bash "$W3/.jst/teardown.sh" 2>"$LAB/err"; rc=$?
is "teardown.sh without a claim refuses" "$rc" 2
[ ! -e "$W3/stack.calls" ] && ok "touching nothing" || no "it ran ./stack: $(cat "$W3/stack.calls")"
grep -q 'no instance claimed' "$LAB/err" && ok "with a reason" || no "reason: $(cat "$LAB/err")"
JST_ISSUE_KEY=JSW-31 bash "$W3/.jst/bootstrap.sh" 2>/dev/null; rc=$?
is "bootstrap.sh without a claim refuses" "$rc" 2
JST_INSTANCE=5 bash "$W3/.jst/teardown.sh" 2>/dev/null; rc=$?
is "JST_INSTANCE=<an unclaimed N> teardown.sh refuses" "$rc" 2
[ ! -e "$W3/stack.calls" ] && ok "touching nothing" || no "it ran ./stack: $(cat "$W3/stack.calls")"
rm -f "$W1/stack.calls"
JST_INSTANCE=$N1 bash "$W1/.jst/teardown.sh"
is "JST_INSTANCE=<its own N> tears it down" "$(cat "$W1/stack.calls" | tr '\n' ';')" "stop --instance $N1;teardown --instance $N1;"
is "and releases it" "$(inst lookup --checkout "$W1" | val instance)" none

echo "== 8. a bad resources.conf =="
BAD="$LAB/bad.conf"
conf "$BAD" 1-150 151-220
out=$(cd "$LAB" && bash "$INST" lookup --checkout "$A" --conf "$BAD" 2>&1); rc=$?
is "a misaligned range exits 2" "$rc" 2
is "naming the nearest aligned block" "$out" "stack: resources.conf: ISSUE_RANGE (1-150) is not an aligned power-of-two block: the nearest is 64-127"
conf "$BAD" 64-127 96-127
out=$(cd "$LAB" && bash "$INST" lookup --checkout "$A" --conf "$BAD" 2>&1); rc=$?
is "overlapping ranges exit 2" "$rc:$out" "2:stack: resources.conf: PLAYGROUND_RANGE (96-127) overlaps ISSUE_RANGE (64-127)"

echo "== 9. the example stack's clone and discard (stack.d/main.sh) =="
# A scratch main checkout of the vite-spa example, its origin a bare repo, Node and Yarn faked (FAKE_YARN_EXIT fails
# the install step with that code). The homes are under the scratch HOME's ~/.local/state/vitespa.
EX="$ROOT/plugins/jira-sdlc/skills/_shared/stack/examples/vite-spa"
X="$LAB/ex"; XS="$HOME/.local/state/vitespa"; mkdir -p "$X/bin" "$X/wts"
export GIT_AUTHOR_NAME=check GIT_AUTHOR_EMAIL=check@localhost GIT_COMMITTER_NAME=check GIT_COMMITTER_EMAIL=check@localhost
printf '#!/usr/bin/env bash\nexit 0\n' > "$X/bin/node"
printf '#!/usr/bin/env bash\n[ -z "${FAKE_YARN_EXIT:-}" ] || exit "$FAKE_YARN_EXIT"\nmkdir -p node_modules && touch node_modules/.yarn-integrity\n' > "$X/bin/yarn"
chmod +x "$X/bin/node" "$X/bin/yarn"
git init -q --bare -b development "$X/origin.git"
git init -q -b development "$X/main"; git -C "$X/main" remote add origin "$X/origin.git"
cp -a "$EX/stack" "$EX/stack.d" "$X/main/"
printf '.env.local\nnode_modules/\n.stack/\n' > "$X/main/.gitignore"; echo 'A=1' > "$X/main/.env.local"
# A member whose submodule name isn't its path (libname, at lib: git keys its git dir and settings by the name), its
# .gitmodules branch trunk, which origin has apart from development.
export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=protocol.file.allow GIT_CONFIG_VALUE_0=always   # local submodule URLs
git init -q --bare -b development "$X/lib.git"; git init -q -b development "$X/libsrc"
git -C "$X/libsrc" commit -q --allow-empty -m lib; git -C "$X/libsrc" remote add origin "$X/lib.git"
git -C "$X/libsrc" push -q origin development 2>/dev/null
git -C "$X/libsrc" switch -q -c trunk; git -C "$X/libsrc" commit -q --allow-empty -m trunk; git -C "$X/libsrc" push -q origin trunk 2>/dev/null
TRUNK=$(git -C "$X/libsrc" rev-parse HEAD)
# and a release tag on a commit no remote branch holds (as jira-sdlc-plugin's lab tags): never a playground's work
git -C "$X/libsrc" switch -q -c release; git -C "$X/libsrc" commit -q --allow-empty -m release-only
git -C "$X/libsrc" tag v9.9.9-lab.1; git -C "$X/libsrc" push -q origin v9.9.9-lab.1 2>/dev/null
git -C "$X/libsrc" switch -q trunk; git -C "$X/libsrc" branch -q -D release
git -C "$X/main" submodule add -q --name libname -b trunk "$X/lib.git" lib 2>/dev/null
git -C "$X/main" add -A; git -C "$X/main" commit -qm example; git -C "$X/main" push -q -u origin development 2>/dev/null
# racy: a playground's own ./stack whose first bootstrap finds its N taken meanwhile by another existing checkout;
# allraced: one whose every bootstrap does
fake_stack() { # fake_stack <branch> <the line deciding the race>
  git -C "$X/main" switch -q -c "$1" development
  printf '%s\n' '#!/usr/bin/env bash' 'h="$HOME/.local/state/vitespa/i$3"; mkdir -p "$h"' "$2" \
    '( set -C; pwd -P > "$h/owner" ) 2>/dev/null || exit 3' > "$X/main/stack"
  git -C "$X/main" commit -qam "$1"; git -C "$X/main" push -q origin "$1" 2>/dev/null; git -C "$X/main" switch -q development
}
fake_stack racy 'if [ ! -e "$h/../raced" ]; then touch "$h/../raced"; echo "$OTHER" > "$h/owner"; exit 3; fi'
fake_stack allraced 'echo "$OTHER" > "$h/owner"; exit 3'
xs() { (cd "$X/main" && NODE_BIN="$X/bin" CF_WORKTREES_DIR="${XWTS:-$X/wts}" ./stack "$@" 2>"$LAB/xs.err"); }
owners() { grep -lx "$1" "$XS"/i*/owner 2>/dev/null | sed 's|.*/i\([0-9]*\)/owner|\1|' | paste -sd' ' -; }
json_ok() { printf '%s' "$1" | jq -e . >/dev/null 2>&1 && echo valid || echo "invalid: $1"; }

out=$(xs clone one); rc=$?; out=$(printf "%s\n" "$out" | tail -1)
is "clone: exit 0, the lowest free N of PLAYGROUND_RANGE" "$rc:$(printf '%s' "$out" | jq -r .playground.instance)" 0:128
is "  …recorded for its worktree" "$(owners "$X/wts/worktree-playground-one")" 128
is "  …a member named unlike its path, cut from its own .gitmodules branch (read by its name)" \
  "$(git -C "$X/wts/worktree-playground-one/lib" rev-parse HEAD)" "$TRUNK"
# finding 3: a step's own exit 3 is a failed bootstrap, never "N held": one N, a valid line, discard leaves no owner
out=$(FAKE_YARN_EXIT=3 xs clone two); rc=$?; line=$(printf '%s\n' "$out" | tail -1)
is "a bootstrap step exiting 3: clone exits 1" "$rc" 1
is "  …its line is valid JSON" "$(json_ok "$line")" valid
is "  …naming the one N it took" "$(printf '%s' "$line" | jq -r .playground.instance)" 129
is "  …which is the only one it holds" "$(owners "$X/wts/worktree-playground-two")" 129
is "  …no other N claimed" "$(ls "$XS" | grep -c '^i')" 2
is "  …the step's failure named, with its code" "$(grep -c '^::step-failed::Prepare node_modules (exit 3)' "$LAB/xs.err")" 1
xs discard two --confirm >/dev/null; rc=$?
is "  …discard --confirm removes it, and its owner file" "$rc:$(owners "$X/wts/worktree-playground-two"):$(ls "$XS"/i*/owner | wc -l | tr -d ' ')" "0::1"
# N held by another existing checkout (taken since free_n read it): the next free N
OTHER="$LAB/co/other"; mkdir -p "$OTHER"; export OTHER
out=$(xs clone three --base racy); rc=$?; out=$(printf "%s\n" "$out" | tail -1)
is "N taken meanwhile by another checkout: the next free N" "$rc:$(printf '%s' "$out" | jq -r .playground.instance)" 0:130
is "  …the other's left as it is" "$(cat "$XS/i129/owner")" "$OTHER"
rm -f "$XS/i129/owner"
# every free N taken meanwhile: nothing made, refused (exit 2), no line outside the contract's shape
before=$(ls "$XS"/i*/owner | wc -l)
out=$(xs clone eleven --base allraced); rc=$?
is "every N taken meanwhile: clone refuses (exit 2), printing no line" "$rc:$out" "2:"
is "  …its worktree and branch taken back" \
  "$([ -e "$X/wts/worktree-playground-eleven" ] && echo wt):$(git -C "$X/main" branch --list playground/eleven):$(git -C "$X/main" worktree list | grep -c eleven)" "::0"
is "  …and it holds no N" "$(owners "$X/wts/worktree-playground-eleven")" ""
grep -lx "$OTHER" "$XS"/i*/owner | xargs rm -f; unset OTHER
is "  …(the other checkout's, removed, leave the homes as they were)" "$(ls "$XS"/i*/owner | wc -l)" "$before"
# finding 2: the folder deleted by hand; discard finishes from the main checkout, and only that worktree's git entry goes
xs clone four >/dev/null; W4="$X/wts/worktree-playground-four"; N4=$(owners "$W4")
echo x > "$W4/x.txt"; git -C "$W4" add x.txt; git -C "$W4" commit -qm unpushed
xs clone five >/dev/null; rm -rf "$W4" "$X/wts/worktree-playground-five"
out=$(xs discard four); rc=$?; out=$(printf "%s\n" "$out" | tail -1)
is "its folder gone: discard still sees the unpushed commit (exit 3)" "$rc:$out" '3:{"would_lose": {".": {"uncommitted": 0, "unpushed": 1}}}'
out=$(xs discard four --confirm); rc=$?; out=$(printf "%s\n" "$out" | tail -1)
is "  …--confirm finishes from the main checkout" "$rc:$out" "0:{\"discarded\": {\"name\": \"four\", \"path\": \"$W4\", \"instance\": $N4}}"
is "  …its instance torn down, N free" "$([ -e "$XS/i$N4/owner" ] && echo held)" ""
is "  …its worktree and branch gone" "$(git -C "$X/main" worktree list | grep -c playground-four):$(git -C "$X/main" branch --list playground/four)" "0:"
is "  …another deleted worktree's git entry kept" "$(git -C "$X/main" worktree list | grep -c playground-five)" 1
# Review run 694: with the folder gone, a member's commits are in its git dir, modules/<its submodule name>, on any ref.
gone() { # gone <name> <git commands in the member, ;-separated>: a clone, the member's commit, its folder deleted
  local w="$X/wts/worktree-playground-$1"
  xs clone "$1" >/dev/null; (cd "$w/lib" && eval "$2") >/dev/null 2>&1; rm -rf "$w"
}
LIB='{"would_lose": {"lib": {"uncommitted": 0, "unpushed": 1}}}'
gone six 'git commit -q --allow-empty -m on-the-branch'
out=$(xs discard six); rc=$?; out=$(printf "%s\n" "$out" | tail -1)
is "folder gone: a member named unlike its path, its commit on the branch counted (exit 3)" "$rc:$out" "3:$LIB"
gone seven 'git switch -q --detach && git commit -q --allow-empty -m detached'
out=$(xs discard seven); rc=$?; out=$(printf "%s\n" "$out" | tail -1)
is "folder gone: a member's commit on a detached HEAD counted (exit 3)" "$rc:$out" "3:$LIB"
gone eight 'git switch -q -c side && git commit -q --allow-empty -m side'
out=$(xs discard eight); rc=$?; out=$(printf "%s\n" "$out" | tail -1)
is "folder gone: a member's commit on another branch counted (exit 3)" "$rc:$out" "3:$LIB"
out=$(xs discard eight --confirm); rc=$?
is "  …--confirm discards it" "$rc:$(git -C "$X/main" worktree list | grep -c playground-eight)" 0:0
W9="$X/wts/worktree-playground-nine"; xs clone nine >/dev/null
(cd "$W9/lib" && git switch -q -c side && git commit -q --allow-empty -m side && git switch -q playground/nine)
out=$(xs discard nine); rc=$?; out=$(printf "%s\n" "$out" | tail -1)
is "folder there: a member's other local branch counted too (its git dir goes with the worktree)" "$rc:$out" "3:$LIB"
# Review run 696: a member's tags aren't counted (lib's origin has a release tag on no branch), its stash is.
W12="$X/wts/worktree-playground-twelve"; xs clone twelve >/dev/null
is "  (the member's git dir has the release tag)" "$(git -C "$W12/lib" tag --list v9.9.9-lab.1)" v9.9.9-lab.1
out=$(xs discard twelve); rc=$?
is "an untouched playground: a commit held only by a tag isn't counted, discard exits 0" "$rc:$(printf '%s\n' "$out" | tail -1 | jq -r 'keys[0]')" 0:discarded
gone thirteen 'true'
out=$(xs discard thirteen); rc=$?
is "  …its folder gone too" "$rc:$(printf '%s\n' "$out" | tail -1 | jq -r 'keys[0]')" 0:discarded
gone fourteen 'echo x > stashed.txt && git add stashed.txt && git stash -q'
out=$(xs discard fourteen); rc=$?
is "folder gone: a member's stash counted (exit 3)" "$rc:$(printf '%s\n' "$out" | tail -1 | jq -r '.would_lose.lib.unpushed > 0')" 3:true
xs discard fourteen --confirm >/dev/null
# the root left on a detached HEAD, its folder deleted: its commit counted, then its own git entry removed
W15="$X/wts/worktree-playground-fifteen"; xs clone fifteen >/dev/null
git -C "$W15" switch -q --detach; git -C "$W15" commit -q --allow-empty -m detached-root; rm -rf "$W15"
out=$(xs discard fifteen); rc=$?; out=$(printf "%s\n" "$out" | tail -1)
is "the root detached, its folder gone: its commit counted (exit 3)" "$rc:$out" '3:{"would_lose": {".": {"uncommitted": 0, "unpushed": 1}}}'
out=$(xs discard fifteen --confirm); rc=$?
is "  …--confirm removes its own git entry" \
  "$rc:$(git -C "$X/main" worktree list | grep -c playground-fifteen):$(ls "$(git -C "$X/main" rev-parse --path-format=absolute --git-common-dir)/worktrees" | grep -c fifteen)" 0:0:0
# Review run 698: a path git still lists (an older worktree, its folder deleted: here a playground converted to an
# issue, its branches renamed, with an unpushed member commit) is never a clone's to remove.
WC="$X/wts/worktree-playground-conv"; xs clone conv >/dev/null
git -C "$WC/lib" commit -q --allow-empty -m issue-work; SHA=$(git -C "$WC/lib" rev-parse HEAD)
git -C "$WC/lib" branch -q -m playground/conv feature/XX-1-conv; git -C "$WC" branch -q -m playground/conv feature/XX-1-conv
ADM="$(git -C "$X/main" rev-parse --path-format=absolute --git-common-dir)/worktrees/worktree-playground-conv"
rm -rf "$WC"
kept() { echo "$(git -C "$X/main" worktree list | grep -c 'playground-conv .*feature/XX-1-conv'):$(git --git-dir="$ADM/modules/libname" --work-tree="$ADM/modules/libname" cat-file -t "$SHA" 2>&1)"; }
out=$(xs clone conv); rc=$?
is "the path still listed: clone refuses (exit 2) before making anything, naming it, printing no line" \
  "$rc:$out:$(grep -c "git still lists a worktree at $WC" "$LAB/xs.err")" "2::1"
is "  …the older worktree's entry and its member's commit kept" "$(kept)" 1:commit
is "  …no playground/conv branch made" "$(git -C "$X/main" branch --list playground/conv)" ""
out=$(xs clone conv --base nope); rc=$?
is "  …and one whose fetch would fail: refused the same, the entry and the commit kept" "$rc:$(kept)" 2:1:commit
out=$(xs clone fetchfail --base nope); rc=$?
is "a failed fetch, nothing listed there: exit 1, nothing made" \
  "$rc:$([ -e "$X/wts/worktree-playground-fetchfail" ] && echo wt):$(git -C "$X/main" branch --list playground/fetchfail):$(git -C "$X/main" worktree list | grep -c fetchfail)" "1:::0"
# WORKTREES_DIR written with ..: a detached root, its folder deleted, is still matched by its path
WD="$X/wts/worktree-playground-dotdot"; xs clone dotdot >/dev/null
git -C "$WD" switch -q --detach; git -C "$WD" commit -q --allow-empty -m detached-root; rm -rf "$WD"
out=$(XWTS="$X/wts/../wts" xs discard dotdot); rc=$?; out=$(printf "%s\n" "$out" | tail -1)
is "WORKTREES_DIR with ..: the detached root found, its commit counted (exit 3)" "$rc:$out" '3:{"would_lose": {".": {"uncommitted": 0, "unpushed": 1}}}'
out=$(XWTS="$X/wts/../wts" xs discard dotdot --confirm); rc=$?
is "  …--confirm removes its own git entry" "$rc:$(git -C "$X/main" worktree list | grep -c playground-dotdot)" 0:0
gone ten 'true'
git init -q --bare "$(git -C "$X/main" rev-parse --path-format=absolute --git-common-dir)/worktrees/worktree-playground-ten/modules/stray"
out=$(xs discard ten --confirm); rc=$?
is "folder gone: a git dir matching no member's name refuses (exit 2), even with --confirm" \
  "$rc:$(git -C "$X/main" worktree list | grep -c playground-ten):$(grep -c 'modules/stray matches no member' "$LAB/xs.err")" 2:1:1
out=$(cd "$X/main" && ./stack stop --instance 128 2>&1); rc=$?
is "the main checkout won't stop an existing checkout's instance" "$rc" 2
# a failed read is never "nothing to lose"
chmod 000 "$X/wts/worktree-playground-three/.git"
xs discard three --confirm >/dev/null; rc=$?
chmod 644 "$X/wts/worktree-playground-three/.git"
is "can't read what would be lost: discard refuses (exit 2), the worktree stays" "$rc:$(git -C "$X/main" worktree list | grep -c playground-three)" 2:1

printf '\n%s passed, %s failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
