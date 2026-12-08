#!/usr/bin/env bash
# repos.sh — the set of repos an issue's work spans, behind one front door.
#
# A project is one repo (the "single" strategy) or a parent repo holding member
# repos as git submodules (the "submodules" strategy). The skills call this
# script for repo work and act on its output; which strategy applies, and what
# it means for each verb, lives in strategies/<name>.sh. A single-repo project
# is a set of one, so the same skill sentence covers both. Design:
# https://kantorv.github.io/jira-sdlc-tools/docs/submodules/repos-sh
#
# Usage: bash repos.sh <verb> [--branch <b>] [--state all|open] [--base <b>]
#                              [--check] [--add <path>] [--title <t>]
#                              [--body-file <f>]
#        bash repos.sh plan|cut <KEY> --role <role> [--add <paths>] [--base <b>]
#        bash repos.sh next|story|advance <KEY> --role <role>
#        bash repos.sh refresh [<KEY>] --role <role> [--at R1|R2|R3|R4|R5|R6] [--qa keep|again]
#        bash repos.sh record review approved|changes-requested [<KEY>] --role <role>
#        bash repos.sh record qa passed|failed|incomplete [<STORY>] --role <role> [--plan <KEY>|findings]
#        bash repos.sh record qa override [<STORY>] --role <role> --reason <text>
#        bash repos.sh record finding [<KEY>] --role <role> --text <text>
#        bash repos.sh dismiss <STORY> --role <role> --finding <id> --reason <text>
#        bash repos.sh fixes <STORY> --role <role> [--findings <ids>] [--leave-out <ids>] [--part <n>]
#        bash repos.sh release-hold <STORY> --role <role> --reason <text>
#        bash repos.sh merge <KEY> --role <role> [--land]                  (the user's: user.sh merge, user.sh land)
#        bash repos.sh relink <B> --role <role> (--drop <A> | --add <A>)  (the user's: user.sh relink)
#        bash repos.sh land <KEY> --role <role> | land --check --commit <sha> [--base <b>]
#        bash repos.sh lease take|clear|show [--holder <h>]
#
# A story (JSW-72) is a Jira Story whose features are its Sub-tasks, ordered by
# Jira's "Blocks" links (B depends on A: A blocks B). Each feature's branch is
# cut from the story's branch, and its PRs target it; the story lands into its
# own base once every feature has merged. The base of every verb follows one
# rule: --base, when it names an issue branch (feature/<KEY>-…, hotfix/<KEY>-…,
# a story's), is the base of every repo in the set — the story's branch has the
# same name in the workspace and in each member it touches — and so is the
# root's branch.<--branch>.parentbranch when there is no --base and it names
# one (a feature's worktree, as cut leaves it). Otherwise the root's base is
# --base (default DEFAULT_BASE_BRANCH) and each member's is its own.
#   strategy  which strategy applies — key=value lines:
#               strategy=single|submodules
#               root=<project root>
#               members=<paths, space-separated; empty for single>
#               pinned=<top-level submodules that aren't members>
#   list      one row per repo in the set, root first — tab-separated, with a
#             header: repo role initialized slug base branch dirty ahead.
#             Local facts only: no network.
#   prs       every PR whose head is --branch (default: the root's current
#             branch), in every repo of the set — tab-separated, with a header:
#             repo slug pr state base url. One row per PR; `none` when a repo
#             has none; `error` when it couldn't be looked up (exit 4). --state
#             open keeps only OPEN ones. The query is the one rule for reading
#             PRs (JST-310): --head is the bare branch name, every state, no
#             --base — `gh` answers a filter that misses with `[]`, not an
#             error, so a narrowed query reads an open PR as none — and an
#             empty answer is asked twice before it counts as none.
#   gate      the phase of --branch's PR set — key=value lines (phase, reason,
#             root, members), then the prs table. phase is one of: none,
#             review, land, review-landing, conflict, merged, stop (reason
#             says why). With members (JSW-88): review while a member PR is
#             open (the root's own PR, open beside them, merges last); land
#             once every member PR merged and their pointers are neither on
#             the root's base nor on its branch (the lander's turn, also when
#             another landing moved a pointer the root PR moves too); review-
#             landing once they are on the root's branch and its PR is open
#             (merge it last); merged once they are on the base and no root PR
#             is open. --base is the root PR's expected base (default
#             DEFAULT_BASE_BRANCH); a member's is its own base (the story's
#             branch for a feature: the rule above).
#             conflict replaces review, land and review-landing (each would
#             start a review or a merge) when --branch conflicts with its base
#             in the root or in a member whose PR is open — the conflicts
#             verb's `conflict` against the base; reason names the repo and
#             files. A `gitlink` result isn't a pause (land fixes it), and the
#             gate takes no --against: two open branches conflicting is a
#             warning, read with conflicts. merged and stop keep theirs; an
#             unreadable conflict check is stop (unknown is not none), except a
#             git older than 2.38, which leaves the phase as it is and says so.
#             With conflict, a sensitive= line follows members= (the base
#             rows' sensitive files as <repo>:<path>, space-separated); with a
#             stop that couldn't read the state, unknown=prs (gh failed, or a
#             member's base can't be read from .gitmodules) or
#             unknown=conflicts (a fetch or merge-tree failed): unknown, so an
#             app that last read conflict keeps it.
#   resolutions  the conflict-resolving merges on origin/--branch its base
#             lacks, per repo, newest first — tab-separated, with a header:
#             repo commit by files. A merge whose parents, merged again,
#             conflict; by is agent (a Conflict-Resolved: trailer, the
#             executor's resolve mode) or hand; files what it resolved.
#             An `error` in by (and its reason in files) when a repo can't be
#             read: exit 4. The reviewer's resolution review keys on them.
#   since     does an approval at --commit still cover origin/--branch in
#             --repo (. for the root)? verdict= (approved: nothing since, or
#             only clean merges of the base; resolution-review: the rest are
#             resolutions rows; full: a commit or another merge, or the branch
#             doesn't contain --commit — a rebase, a force push; error: exit 4),
#             reason=, then TSV commit kind: resolution, base-merge (its tree
#             is the clean merge's), merge (another branch, an octopus, or a
#             clean merge with edits of its own) or commit, oldest first.
#   conflicts does --branch merge with its base, and with each --against
#             branch? A dry run (git merge-tree --write-tree: no worktree or
#             index touched) of origin/--branch against origin/<base> (after a
#             fetch) and against each origin/--against, in each repo of the
#             set — tab-separated, with a header: repo against result files
#             sensitive recipe. against is origin/<base> or the other branch;
#             files are space-separated, `-` when none, an error's reason for
#             `error`. sensitive: the conflicted files a human resolves, grant
#             or not (.jst/, stack, stack.d/, .github/workflows/, migrations,
#             .gitmodules, credentials);
#             recipe: <recipe>:<path> for the ones a mechanical recipe resolves
#             (gitlink: a member pointer one side's commit contains;
#             migration-number: both sides added a numbered migration at one
#             path) — never also sensitive.
#             result: clean (merges clean; against the base, it also contains
#             it), behind (against the base only: merges clean, lacks it),
#             conflict (the files named), gitlink (the only conflicted paths
#             are member pointers, one side's commit containing the other's:
#             git fast-forwards them, GitHub calls it a conflict), error (git
#             older than 2.38, a fetch failure, a branch missing from the root's
#             origin, a member not checked out — never clean). A member whose
#             origin lacks --branch takes no part (no rows), and an --against
#             branch a member's origin lacks is no row either. --against may be
#             repeated, or list several (space- or comma-separated).
#   land      the lander (JSW-88, machine/land.sh): `land <KEY> --role <role>`, once every member PR of
#             KEY's set has merged (next: state=landing), moves the workspace's member pointers to their
#             merge commits in plumbing (no worktree, no checkout), as one commit on the root's issue
#             branch, the head of its landing PR (opened when there is none), posts jsw/land on it; that
#             PR merges last. Re-lands when the branch moved; one landing at a time per project. A single
#             repo: nothing to land. contracts/repos-land.txt is the format. `land --check --commit
#             <sha>` instead: is <sha> a lander commit, by the rule (covers= the commit a review covers).
#   provision put each member whose issue branch (--branch) is on its origin
#             onto that branch, with branch.<b>.parentbranch set to the
#             member's base inside the member's own git directory (a worktree's
#             members have their own); the rest stay pinned at their gitlinks.
#             --add <paths> (space- or comma-separated) first creates the issue
#             branch in each of those members from origin/<base> and pushes it:
#             the assigner's in-scope members, or the executor's scope growth.
#             Every listed path must be a member. A feature's member whose
#             origin lacks the story's branch gets it first, from the member's
#             own base (the story grows into that member). Idempotent.
#   sync      merge origin/<base> into each member on the issue branch. Stops
#             at a conflict (conflict=, files=; exit 1) and leaves it for the
#             user. The root's own merge is the skill's (its .jst/ recovery).
#   push      push every repo on the issue branch with work its origin lacks:
#             members first, the root last, under push.recurseSubmodules=check.
#   open-prs  open one PR per repo that needs one — a single repo: the root,
#             into --base; with members: each member with commits ahead of its
#             base, and the root when it has commits of its own (its PR merges
#             last, after the lander: JSW-88) — and when no member takes part
#             (no commits ahead, no PR on the branch), the root's PR alone.
#             --title and
#             --body-file are the model's; with members, a PR-set section is
#             appended and kept current in every open PR of the set.
#   plan      a story's features and what each can do now (JSW-72): the one
#             place readiness is computed — the skills and the web app read it,
#             nobody recomputes the graph. <KEY> is the story; --role is the
#             Jira credential to read it with. key=value lines story= and
#             branch= (the story's branch on the root's origin, - when none),
#             then one line per feature in dependency order, then the story's:
#             `<KEY> <state> <reason>`. A feature is blocked (reason: by the
#             unmerged features it depends on), ready (no branch yet, nothing
#             in its way), in-progress (a branch, no PR), in-review (a PR open),
#             approved (the reviewer's last verdict on it APPROVED, or its member
#             PRs merged with the workspace pointer still to land), merged (into
#             the story's branch: its root PR, or with members its landing PR) or
#             unknown (Jira or gh couldn't say). The story is collecting
#             (features still open), qa (every feature merged, no PR into its
#             base yet: QA it in its worktree), landing (its PRs into its base
#             exist) or merged (its root PR merged), or unknown. Only "Blocks"
#             links between the story's own features are edges.
#   cut       bring a story node to what plan says is due (JSW-72), from any
#             checkout of the project. <KEY> a feature (a sub-task; a Story, Task or Bug under an Epic is no feature, JSW-75): cut its branch from
#             origin/<story branch> (pushed), set its parentbranch, add its
#             worktree (<WORKTREES_DIR>/worktree-<KEY>) and provision it with
#             the members the story's branch is on; refused while plan says
#             blocked, and once merged. <KEY> a story without a branch: cut and
#             push it from origin/<--base, default DEFAULT_BASE_BRANCH> in the
#             root, and in each --add member from that member's own base (no
#             checkout needed). <KEY> a story whose features have all merged
#             (qa, landing): add its worktree, the final QA's and the landing's.
#             key=value lines cut, branch, base, worktree (empty when none is
#             due) and members; error=<reason> and exit 1 when refused.
#   next      the story machine (stories-spec.md §5, §6, §12; machine/): one issue's state and next
#             action, for every kind of issue (a single issue, a story's feature, a story), read in full
#             every time — one Jira search, one fetch and one GraphQL query per repo, an Actions read per
#             open head a declared CI gate rules on. key=value lines (key, kind, story, branch, base,
#             state, action, who, code, from, refresh, behind, blocked_by, notice, reason), then the repos
#             as TSV (repo slug pr state base head review ci). Exit 0 a complete read, 3 blocked (the
#             executor's guard: don't start), 5 stopped, 4 unknown (no write on it), 1 refused (error=).
#             contracts/repos-next.txt is the format.
#   story     a story, its features (TSV, dependency order), what it waits for (waiting=) and its open
#             findings (finding=): contracts/repos-story.txt. Exit 0, 4 unknown, 1 not a story.
#   advance   collect, decide, then under the story's lock (refs/jsw/lock/<STORY> on origin) every due
#             who=script action this step of the build has: cut the story's branch, cut a ready feature
#             (branch, worktree, members), cut the story's worktree for QA (from origin's story branch),
#             correct a feature's parentbranch cache from Jira. did= / remains= / state= lines
#             (machine/act.sh), and runs the lander for an issue (or a feature) in state landing, and refresh
#             where the rules ask the script for it (R1 before a cut, R2 a feature behind its story's branch,
#             R4 the story, before QA; R5, before it lands, is land's). Never in a worktree a run has leased.
#   refresh   merge a branch's parent into it (stories-spec.md §7, §8; machine/refresh.sh): a feature's from its
#             story's branch, a single issue's and a story's from development (each member from the commit
#             development's workspace records for it), members first, in plumbing (no worktree), each push
#             leased (a branch with nothing of its own moved, never merged); the verdict re-posted on the new
#             head ("kept over a clean refresh of <sha12>", an approval or changes requested). A real
#             conflict pushes nothing anywhere (result=conflict, files=, sensitive=); on a story it creates its
#             refresh feature (result=refresh-feature, feature=), once. <KEY> defaults to the root's branch's key;
#             --at the point that asks (R6, by hand, by default; the executor's first step passes R3, which a
#             single issue or a story skips: they are refreshed at gates). Never under a run's lease
#             (result=held, exit 1). result=, refreshed=, kept=, reason=; exit 0, 1 held or refused, 4 unknown.
#   lease     a run's lease on the worktree it works in: take (refused while another run holds a
#             fresh one), clear, show. advance honours it (machine/lock.sh).
#   record    record review approved|changes-requested [<KEY>]: the reviewer's verdict as the jsw/review
#             commit status (stories-spec.md §10, contracts/record-review.txt), posted on every open PR head
#             of KEY's set (default: the key of the root's current branch), each the HEAD checked out here,
#             under the story's lock. Its description names the run: JSW_RUN (the web app's run) → app:<id>,
#             else CLAUDE_CODE_SESSION_ID → session:<id>. recorded=<repo>#<pr> <sha12> <state> <createdAt>
#             per status, record=<description>; the lock's release keeps what it posted
#             (refs/jsw/posted/<STORY>), so a read that doesn't show it yet is unknown. Exit 0; 1 error=
#             (refused, or a post failed); 4 unknown read (nothing posted).
#             record qa <passed|failed|incomplete> [<STORY>] [--plan <KEY>|findings] (JSW-90, stories-spec.md
#             §9, §10, contracts/record-qa.txt): a story's QA round as the jsw/qa commit status on each head of its
#             set (the root's story branch, each member's that has commits development lacks), each the HEAD
#             checked out here (the story's worktree). With --plan, one run's result for its plan (a feature's
#             docs/qa/<KEY>.md on the story's branch, or the open findings), kept in the machine's record of the
#             round (refs/jsw/qa/<STORY>, keyed on the heads); the status is posted once every plan of the round has
#             one (failed, else incomplete, else passed), and `waits=` names the plans left until then. Without it,
#             the whole round at once. Under the story's lock; a re-run records nothing twice (the same result on
#             the same heads: `exists`). story=, round=, plan=, waits=, recorded=<repo> <sha12> <state>
#             <createdAt|exists> per head, record=<description>.
#             record qa override [<STORY>] --reason <text>: the QA override, the user's ("Land without passing QA":
#             user.sh override calls it, nothing else may): a jsw/qa success naming the reason on the exact heads,
#             and the reason on the story as a comment (comment=), each once.
#             record finding [<KEY>] --text <text>: a problem a run noticed outside its own feature, as a comment on
#             the story (its first line `Finding: <text>`; KEY a feature names its story), once (finding=<id>
#             created|exists). It never fixes, reopens or creates anything (contracts/story-findings.txt).
#   dismiss   dismiss <STORY> --finding <id> --reason <text>: the user's (user.sh dismiss calls it): an open finding
#             dismissed, recorded on the story (`Finding dismissed: <id> · <reason>`), never checked again; once
#             (dismissed=, comment=).
#   fixes     fixes <STORY> [--findings <ids>] [--leave-out <ids>] [--part <n>]: the user's confirm-fixes (user.sh
#             confirm-fixes calls it): a failed QA round's fixes feature, a sub-task "Fixes: round <n>" (part <n>
#             when the user splits the round's findings), created once (keyed on the story, the round and the
#             part, recorded as refresh features are), with the open findings in it (all of them, or --findings,
#             less --leave-out), taken on the story (`Findings taken: <ids> · into <KEY>`). Only from state failed;
#             under JST_QA=required, past JST_STORY_QA_ROUNDS the story is stopped and nothing is automatic
#             (under reported a failure never holds, so neither does the limit). A part after the first (--part
#             <n>) is confirmed while the round's first part is open. A re-run takes only what the feature's
#             description lists (`Findings: <ids>`). story=, round=, fixes=<KEY> created|exists, findings=, comment=.
#   release-hold  release-hold <STORY> --reason <text>: the user's (a stopped or abandoned story, user.sh calls
#             it): the story's hold on the landing lock (JST_STORY_QA_ON_REFRESH=hold) released, the reason on the
#             story first (`Releasing the landing hold (user): <reason>`), then `Landing hold released (user):
#             <reason>` only once it is (a refused release leaves none), each once. story=, released=, comment=
#             (the released line's), or hold=none when nothing is held. A hold also ends when its story lands or closes, or after
#             JST_QA_HOLD_TTL.
#   merge     merge <KEY> [--land]: the user's merge (user.sh merge, user.sh land; machine/merge.sh, JSW-91): KEY's PR
#             set merged in the machine's order (members, the lander, the root's last), each pinned to a head a
#             jsw/review success covers, on a complete read, under the landing lock; --land, a story's Land: R5 first
#             (JST_STORY_QA_ON_REFRESH's hold in every layout), its QA gate, then as merge. Refused unless user.sh runs
#             it (JSW_USER_SH: no skill pre-approves user.sh) or the app's confirmed entry does (JSW_ENTRY, below).
#             contracts/user-commands.txt is the format.
#   relink    relink <B> --drop <A> | --add <A>: the user's (user.sh relink): B's dependency on A (Jira's "Blocks").
#   remove-check  is this worktree safe to delete? One row per repo (the root
#             and every checked-out member): ok, dirty (uncommitted or
#             untracked work), unpushed (commits on no remote, on a branch
#             the removal would lose: the worktree's own, or every branch of
#             a member checked out only here), or unknown;
#             then safe=yes|no (exit 0|1). A commit on no remote is still ok
#             when it is the head of a merged PR, or an ancestor of it: a
#             squash merge leaves exactly that behind. It deletes nothing —
#             `git worktree remove` (with --force, when members are checked
#             out) is the human's.
#
# The strategy comes from JST_MEMBERS in .jst/jira-sdlc-tools.env: the
# submodule paths that take part in issues. Unset or empty → single, whether or
# not the project has submodules (unlisted ones stay pinned); set → submodules.
#
# Exit 0 — ok (for gate, every phase, `stop` included: it's a decision).
# Exit 1 — land refused (result=refused), or land --check found no lander commit.
# Exit 2 — usage error (message on stderr, nothing on stdout), or JST_MEMBERS
#          is invalid: stdout then ends with an `error=<reason>` line, which
#          statuscheck's repo_strategy row relays.
# Exit 1 — also: cut refused (error=), or plan was given a feature, not its
#          story (error=).
# Exit 4 — prs couldn't look up at least one repo, conflicts or
#          resolutions couldn't read at least one row (an `error` row),
#          since couldn't read the branch (verdict=error), or plan couldn't
#          read a feature or the story (an `unknown` line; error= when Jira
#          couldn't read the story at all): unknown, never none.
#
# win/repos.ps1 is the twin: same arguments, output and exit codes (next, story, advance, lease, record and land are
# POSIX only, stories-spec.md §13: it refuses them, exit 2).
#
# contract: repos-conflicts (contracts/repos-conflicts.txt): conflicts: read by jira-sdlc-web core/conflicts.py (parse_conflicts, read_conflicts, check_project, refresh).
# contract: repos-gate (contracts/repos-gate.txt): gate: read by jira-sdlc-web core/landing.py (parse_gate, read_gate, remember_gate), core/resolutions.py (gate_moved).
# contract: repos-plan (contracts/repos-plan.txt): plan: no longer read by jira-sdlc-web (JSW-92: repos.sh story and next).
# contract: repos-next (contracts/repos-next.txt): next: read by jira-sdlc-web core/machine.py (parse_next, read_next: kept per issue, JSW-92).
# contract: repos-story (contracts/repos-story.txt): story: read by jira-sdlc-web core/machine.py (parse_story, read_story: the story page and its steps, JSW-92).
# contract: record-review (contracts/record-review.txt): record review posts it; read back by the machine (machine/facts.jq review_of) and by jira-sdlc-web core/records.py (core/machine.py parse_record).
# contract: repos-land (contracts/repos-land.txt): land, land --check: run by repos.sh merge, never parsed by the app (JSW-92).
# contract: repos-merge (contracts/repos-merge.txt): merge through the app's landing (its entry): read by jira-sdlc-web core/landing.py (parse_merge, land).
# contract: user-entry (contracts/user-entry.txt): every user command through the app's confirmed entry (JSW_ENTRY, the guard's user_entry): read by jira-sdlc-web core/entries.py (parse_command), core/landing.py (parse_merge).
# contract: record-land (contracts/record-land.txt): land posts it on its commit; read by jira-sdlc-web core/machine.py (parse_record).
# contract: record-qa (contracts/record-qa.txt): record qa posts it (machine/qa.sh); read back by the machine (machine/facts.jq qa_of) and by jira-sdlc-web core/machine.py (parse_record).
# contract: story-findings (contracts/story-findings.txt): record finding, dismiss and fixes write its lines on the story (machine/qa.sh); read by the machine (machine/facts.jq findings_of) and by jira-sdlc-web core/machine.py (parse_finding, through parse_story's finding=).
# contract: repos-remove-check (contracts/repos-remove-check.txt): remove-check: read by jira-sdlc-web core/instance_ops.py (wipe, unsafe_rows).
# contract: repos-resolutions (contracts/repos-resolutions.txt): resolutions, since: not run by the app; the reviewer reads them (skills/_shared/resolution-review.md, jira-task-reviewer step 3a).
# contract: repos-sync (contracts/repos-sync.txt): sync, push: read by jira-sdlc-web core/merge_screen.py (parse_values, _sync, save).
# A change to a contract's output is a change to both members (this plugin and jira-sdlc-web), made in one issue, with its file.

set -u
SC_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
. "$SC_DIR/_jst_root.sh"

die_usage() { printf '%s\n' "repos: $1" >&2; exit 2; }

VERBS="strategy, list, prs, gate, conflicts, resolutions, since, land, provision, sync, push, open-prs, remove-check, plan, cut, next, story, advance, lease, record, refresh, dismiss, fixes, release-hold, merge, relink"
VERB="${1:-}"
case "$VERB" in
  strategy|list|prs|gate|conflicts|resolutions|since|land|provision|sync|push|open-prs|remove-check|plan|cut|next|story|advance|lease|record|refresh|dismiss|fixes|release-hold|merge|relink) shift ;;
  "") die_usage "a verb is required — one of: $VERBS" ;;
  *)  die_usage "unknown verb '$VERB' — one of: $VERBS" ;;
esac
OPT_BRANCH="" OPT_STATE=all OPT_BASE="" OPT_CHECK="" OPT_ADD="" OPT_TITLE="" OPT_BODY="" OPT_AGAINST="" OPT_REPO="" OPT_COMMIT=""
OPT_ROLE="" OPT_KEY="" OPT_HOLDER="" OPT_RECORD="" OPT_VERDICT="" OPT_AT=""
OPT_PLAN="" OPT_REASON="" OPT_TEXT="" OPT_FINDING="" OPT_FINDINGS="" OPT_LEAVE="" OPT_PART="" OPT_QA="" OPT_SEEN=" "
OPT_DROP="" OPT_LANDFLAG=""
while [ $# -gt 0 ]; do
  case "$1" in
    --branch)    OPT_BRANCH="${2:-}"; shift 2 ;;
    --branch=*)  OPT_BRANCH="${1#--branch=}"; shift ;;
    --against)   OPT_AGAINST="$OPT_AGAINST ${2:-}"; shift 2 ;;
    --against=*) OPT_AGAINST="$OPT_AGAINST ${1#--against=}"; shift ;;
    --state)     OPT_STATE="${2:-}"; shift 2 ;;
    --state=*)   OPT_STATE="${1#--state=}"; shift ;;
    --base)      OPT_BASE="${2:-}"; shift 2 ;;
    --base=*)    OPT_BASE="${1#--base=}"; shift ;;
    --check)     OPT_CHECK=1; shift ;;
    --role)      OPT_ROLE="${2:-}"; shift 2 ;;
    --role=*)    OPT_ROLE="${1#--role=}"; shift ;;
    --repo)      OPT_REPO="${2:-}"; shift 2 ;;
    --repo=*)    OPT_REPO="${1#--repo=}"; shift ;;
    --commit)    OPT_COMMIT="${2:-}"; shift 2 ;;
    --commit=*)  OPT_COMMIT="${1#--commit=}"; shift ;;
    --add)       OPT_ADD="${2:-}"; shift 2 ;;
    --add=*)     OPT_ADD="${1#--add=}"; shift ;;
    --title)     OPT_TITLE="${2:-}"; shift 2 ;;
    --title=*)   OPT_TITLE="${1#--title=}"; shift ;;
    --body-file) OPT_BODY="${2:-}"; shift 2 ;;
    --body-file=*) OPT_BODY="${1#--body-file=}"; shift ;;
    --holder)    OPT_HOLDER="${2:-}"; shift 2 ;;
    --at)        OPT_AT="${2:-}"; shift 2 ;;
    --at=*)      OPT_AT="${1#--at=}"; shift ;;
    --holder=*)  OPT_HOLDER="${1#--holder=}"; shift ;;
    --drop)      [ $# -ge 2 ] || die_usage "--drop needs a value"; OPT_DROP="$2"; shift 2 ;;
    --land)      OPT_LANDFLAG=1; shift ;;
    --plan|--reason|--text|--finding|--findings|--leave-out|--part|--qa)
                 [ $# -ge 2 ] || die_usage "$1 needs a value"
                 OPT_SEEN="$OPT_SEEN$1 "
                 case "$1" in --plan) OPT_PLAN="$2" ;; --reason) OPT_REASON="$2" ;; --text) OPT_TEXT="$2" ;;
                   --finding) OPT_FINDING="$2" ;; --findings) OPT_FINDINGS="$2" ;; --leave-out) OPT_LEAVE="$2" ;;
                   --part) OPT_PART="$2" ;; --qa) OPT_QA="$2" ;; esac
                 shift 2 ;;
    -*) die_usage "unknown argument '$1'" ;;
    *) case "$VERB" in
         plan|cut|next|story|advance|lease|land|refresh|dismiss|fixes|release-hold|merge|relink) [ -z "$OPT_KEY" ] && { OPT_KEY="$1"; shift; continue; } ;;
         record) if [ -z "$OPT_RECORD" ]; then OPT_RECORD="$1"; shift; continue
                 elif [ -z "$OPT_VERDICT" ] && [ "$OPT_RECORD" != finding ]; then OPT_VERDICT="$1"; shift; continue
                 elif [ -z "$OPT_KEY" ]; then OPT_KEY="$1"; shift; continue; fi ;;
       esac
       die_usage "unknown argument '$1'" ;;
  esac
done
case "$VERB" in
  plan|cut|next|story|advance|merge|relink)
    printf '%s' "$OPT_KEY" | grep -Eqx '[A-Za-z][A-Za-z0-9]*-[0-9]+' || die_usage "$VERB needs an issue key (got '$OPT_KEY')"
    if [ "$VERB" = relink ]; then
      { [ -n "$OPT_DROP" ] && [ -z "$OPT_ADD" ]; } || { [ -z "$OPT_DROP" ] && [ -n "$OPT_ADD" ]; } || die_usage "relink needs one of --drop <A> or --add <A>"
      printf '%s' "$OPT_DROP$OPT_ADD" | grep -Eqx '[A-Za-z][A-Za-z0-9]*-[0-9]+' || die_usage "relink's --drop or --add names an issue key (got '$OPT_DROP$OPT_ADD')"
    fi
    [ -n "$OPT_ROLE" ] || die_usage "$VERB needs --role <assigner|executor|reviewer>: Jira has no default credential" ;;
  lease)
    case "$OPT_KEY" in take|clear|show) ;; *) die_usage "lease needs take, clear or show (got '$OPT_KEY')" ;; esac ;;
  land)
    if [ -n "$OPT_CHECK" ]; then
      [ -z "$OPT_KEY" ] || die_usage "land --check takes --commit <sha>, not a key"
      [ -n "$OPT_COMMIT" ] || die_usage "land --check needs --commit <sha>: the commit to check"
    else
      printf '%s' "$OPT_KEY" | grep -Eqx '[A-Za-z][A-Za-z0-9]*-[0-9]+' || die_usage "land needs an issue key (got '$OPT_KEY')"
      [ -n "$OPT_ROLE" ] || die_usage "land needs --role <assigner|executor|reviewer>: Jira has no default credential"
      [ -z "$OPT_COMMIT" ] || die_usage "--commit is for land --check"
    fi ;;
  refresh)
    [ -z "$OPT_KEY" ] || printf '%s' "$OPT_KEY" | grep -Eqx '[A-Za-z][A-Za-z0-9]*-[0-9]+' || die_usage "refresh's key isn't an issue key (got '$OPT_KEY')"
    case "$OPT_AT" in ''|R[1-6]) ;; *) die_usage "--at names the point that asks: R1 to R6 (got '$OPT_AT')" ;; esac
    [ -n "$OPT_ROLE" ] || die_usage "refresh needs --role <assigner|executor|reviewer>: Jira has no default credential" ;;
  record)
    case "$OPT_RECORD" in
      review) case "$OPT_VERDICT" in approved|changes-requested) ;; *) die_usage "record review needs approved or changes-requested (got '$OPT_VERDICT')" ;; esac ;;
      qa)     case "$OPT_VERDICT" in passed|failed|incomplete) [ -z "$OPT_REASON" ] || die_usage "--reason is for record qa override" ;;
                override) [ -n "$OPT_REASON" ] || die_usage "record qa override needs --reason <text>: the user's reason"
                          [ -z "$OPT_PLAN" ] || die_usage "--plan is for a QA run's result, not the override" ;;
                *) die_usage "record qa needs passed, failed, incomplete or override (got '$OPT_VERDICT')" ;; esac
              [ -z "$OPT_PLAN" ] || [ "$OPT_PLAN" = findings ] || printf '%s' "$OPT_PLAN" | grep -Eqx '[A-Za-z][A-Za-z0-9]*-[0-9]+' \
                || die_usage "--plan names a feature's key, or findings (got '$OPT_PLAN')" ;;
      finding) [ -n "$OPT_TEXT" ] || die_usage "record finding needs --text <the finding, one line>" ;;
      *) die_usage "record needs what it records: review, qa or finding (got '$OPT_RECORD')" ;;
    esac
    [ -z "$OPT_KEY" ] || printf '%s' "$OPT_KEY" | grep -Eqx '[A-Za-z][A-Za-z0-9]*-[0-9]+' || die_usage "record $OPT_RECORD's key isn't an issue key (got '$OPT_KEY')"
    [ -n "$OPT_ROLE" ] || die_usage "record needs --role <assigner|executor|reviewer>: Jira has no default credential" ;;
  dismiss|fixes|release-hold)
    printf '%s' "$OPT_KEY" | grep -Eqx '[A-Za-z][A-Za-z0-9]*-[0-9]+' || die_usage "$VERB needs the story's key (got '$OPT_KEY')"
    [ -n "$OPT_ROLE" ] || die_usage "$VERB needs --role <assigner|executor|reviewer>: Jira has no default credential"
    if [ "$VERB" = release-hold ]; then
      [ -n "$OPT_REASON" ] || die_usage "release-hold needs --reason <text>: why the hold is released, recorded on the story"
    elif [ "$VERB" = dismiss ]; then
      printf '%s' "$OPT_FINDING" | grep -Eqx '[0-9]+' || die_usage "dismiss needs --finding <the finding's comment id> (got '$OPT_FINDING')"
      [ -n "$OPT_REASON" ] || die_usage "dismiss needs --reason <text>: why it is dismissed, recorded on the story"
    else
      [ -z "$OPT_PART" ] || printf '%s' "$OPT_PART" | grep -Eqx '[1-9][0-9]?' || die_usage "--part is a number from 1 (got '$OPT_PART')"
      for x in $(printf '%s %s' "$OPT_FINDINGS" "$OPT_LEAVE" | tr ',' ' '); do
        printf '%s' "$x" | grep -Eqx '[0-9]+' || die_usage "--findings and --leave-out list comment ids (got '$x')"
      done
    fi ;;
  *) [ -z "$OPT_ROLE" ] || die_usage "--role is for plan, cut, next, story, advance, record, refresh, dismiss, fixes, release-hold, merge, relink and land only" ;;
esac
[ -z "$OPT_AT" ] || [ "$VERB" = refresh ] || die_usage "--at is for refresh only"
case "$OPT_QA" in '') ;; keep|again) [ "$VERB" = refresh ] || die_usage "--qa is for refresh only" ;; *) die_usage "--qa takes keep or again (got '$OPT_QA')" ;; esac
for x in $OPT_SEEN; do   # each of the new options belongs to one verb (JSW-90)
  case "$x:$VERB:$OPT_RECORD" in
    --plan:record:qa|--reason:record:qa|--reason:dismiss:*|--reason:release-hold:*|--text:record:finding|--finding:dismiss:*|--findings:fixes:*|--leave-out:fixes:*|--part:fixes:*|--qa:refresh:*) ;;
    *) die_usage "$x isn't an option of $VERB${OPT_RECORD:+ $OPT_RECORD}" ;;
  esac
done
[ -z "$OPT_HOLDER" ] || [ "$VERB" = lease ] || die_usage "--holder is for lease only"
[ -z "$OPT_ADD" ] || case "$VERB" in provision|cut|relink) ;; *) die_usage "--add is for provision, cut and relink only" ;; esac
[ -z "$OPT_DROP" ] || [ "$VERB" = relink ] || die_usage "--drop is for relink only"
[ -z "$OPT_LANDFLAG" ] || [ "$VERB" = merge ] || die_usage "--land is for merge only (a story's Land: user.sh land)"
case "$OPT_STATE" in all|open) ;; *) die_usage "--state must be all or open (got '$OPT_STATE')" ;; esac
OPT_AGAINST=$(printf '%s' "$OPT_AGAINST" | tr ',' ' ' | xargs 2>/dev/null || true)
[ -z "$OPT_AGAINST" ] || [ "$VERB" = conflicts ] || die_usage "--against is for conflicts only"
[ -z "$OPT_REPO" ] || [ "$VERB" = since ] || die_usage "--repo is for since only"
[ -z "$OPT_COMMIT" ] || [ "$VERB" = since ] || [ "$VERB" = land ] || die_usage "--commit is for since and land --check only"
# The user's decisions (JSW-91, JSW-92; D16): two entries, one rule. user.sh (JSW_USER_SH: the skills pre-approve
# repos.sh, never user.sh, so each call is a permission the user grants), or the app's confirmed entry (JSW_ENTRY=<id>,
# JSW_ENTRY_SECRET, JSW_URL; contracts/user-entry.txt): the user's click on the story page, the issue's Merge, or a merge
# by policy under the user's away box made an entry row in the app with a secret, handed to the one repos.sh call the
# app's job makes for it. Before anything is read, user_entry asks the app (jsw.sh entry check) to confirm that entry is
# this command's, for this key, unused, and its job's; anything else is refused, nothing done. The check asks the app at
# the caller's JSW_URL: it trusts whoever set the environment (the app's job), as it trusts JSW_ENTRY. The secret is
# unset once confirmed, so nothing this call runs (gh, git, the lander) sees it. Never inside an app run (JSW_RUN):
# neither entry. The verb's name is user.sh's (merge --land is land).
case "$VERB:$OPT_RECORD:$OPT_VERDICT" in
  record:qa:override) UVERB=override ;; dismiss:*) UVERB=dismiss ;; fixes:*) UVERB=confirm-fixes ;;
  release-hold:*) UVERB=release-hold ;; merge:*) UVERB=merge ;; relink:*) UVERB=relink ;; *) UVERB="" ;;
esac
[ "$UVERB" != merge ] || [ -z "$OPT_LANDFLAG" ] || UVERB=land
# user_entry <command> <key> — the app's entry, confirmed: prints entry=<id> <user|policy> (the output's first line);
# refused (error=, exit 1) when the app doesn't confirm it, unknown (exit 4) when the app can't be asked.
user_entry() {
  local out rc started errf why
  printf '%s' "$JSW_ENTRY" | grep -Eqx '[0-9]+' || { printf 'error=JSW_ENTRY is an entry id (got %s): nothing done\n' "$JSW_ENTRY"; exit 1; }
  errf=$(mktemp "${TMPDIR:-/tmp}/repos-entry.XXXXXX")
  out=$(bash "$SC_DIR/jsw.sh" entry check "$JSW_ENTRY" --key "$2" --command "$1" 2>"$errf"); rc=$?
  why=$(head -1 "$errf" | tr -d '\r'); rm -f "$errf"
  case "$rc" in
    0) started=$(printf '%s' "$out" | jq -r --arg k "$2" --arg c "$1" \
         'select(.confirmed == true and .key == $k and .command == $c) | .started // empty' 2>/dev/null)
       case "$started" in user|policy) printf 'entry=%s %s\n' "$JSW_ENTRY" "$started" ;;
         *) printf 'error=the app'"'"'s answer for entry %s doesn'"'"'t confirm %s %s: nothing done\n' "$JSW_ENTRY" "$1" "$2"; exit 1 ;; esac ;;
    4) printf 'error=entry %s is unknown to the app: nothing done\n' "$JSW_ENTRY"; exit 1 ;;
    3|5) printf 'error=the app doesn'"'"'t confirm entry %s for %s %s (%s): nothing done\n' "$JSW_ENTRY" "$1" "$2" "$why"; exit 1 ;;
    *) printf 'error=the app can'"'"'t confirm entry %s now (%s): nothing done, run it again\n' "$JSW_ENTRY" "$why"; exit 4 ;;
  esac
}
if [ -n "$UVERB" ]; then
  if [ -z "${JSW_USER_SH:-}" ] && [ -z "${JSW_ENTRY:-}" ]; then case "$UVERB" in
    merge) die_usage "merge is the user's: user.sh merge ${OPT_KEY:-<KEY>}" ;;
    land) die_usage "a story's Land is the user's: user.sh land ${OPT_KEY:-<STORY>}" ;;
    *) die_usage "$VERB${OPT_RECORD:+ $OPT_RECORD $OPT_VERDICT} is the user's: user.sh $UVERB ${OPT_KEY:-<STORY>}" ;; esac
  fi
  if [ -n "${JSW_RUN:-}" ]; then
    printf 'error=inside an app run: %s is the user'"'"'s (user.sh %s, never in a run)\n' "$VERB${OPT_RECORD:+ $OPT_RECORD $OPT_VERDICT}" "$UVERB"; exit 1
  fi
  [ -n "${JSW_USER_SH:-}" ] || user_entry "$UVERB" "$OPT_KEY"
  unset JSW_ENTRY_SECRET   # confirmed (or user.sh's): single use, never handed on
fi

ROOT=$(jst_root) || die_usage "not inside a git repository"
CFG_DIR="$ROOT/.jst"

# Config through _jst_config.sh, the one reader (local overrides team, parsed,
# never sourced).
. "$SC_DIR/_jst_config.sh"
jst_config_init "$ROOT"
cfg() { jst_cfg "$@"; }

# --- helpers the strategies share ---------------------------------------------

# gh_slug <remote-url> -> OWNER/REPO; non-zero when not github.com (statuscheck's rule).
gh_slug() {
  local u="$1" s
  case "$u" in *github.com*) ;; *) return 1 ;; esac
  s=${u#*github.com}
  s=${s#:}; s=${s#/}; s=${s%/}; s=${s%.git}
  printf '%s' "$s" | grep -qE '^[^/]+/[^/]+$' || return 1
  printf '%s' "$s"
}

# resolve_url <base-url> <url> — a .gitmodules URL, with git's relative form
# (./x, ../x) resolved against the root's origin. Absolute URLs pass through.
resolve_url() {
  local base="$2" rel
  case "$2" in ./*|../*) ;; *) printf '%s' "$2"; return 0 ;; esac
  base="$1"; rel="$2"
  base=${base%/}
  while :; do
    case "$rel" in
      ./*)  rel=${rel#./} ;;
      ../*) rel=${rel#../}
            case "$base" in */*) base=${base%/*} ;; *:*) base=${base%%:*}: ;; esac ;;
      *) break ;;
    esac
  done
  case "$base" in *:) printf '%s%s' "$base" "$rel" ;; *) printf '%s/%s' "$base" "$rel" ;; esac
}

# submodules — "<name>\t<path>" per top-level submodule, in .gitmodules order.
# Names may contain dots, hence the greedy match.
# 1 when git can't read .gitmodules (git's 1 is "none"): no answer, never "no submodules" (JSW-104).
submodules() {
  local out
  [ -f "$ROOT/.gitmodules" ] || return 0
  out=$(git config -f "$ROOT/.gitmodules" --get-regexp '^submodule\..*\.path$' 2>/dev/null)
  case $? in 0) ;; 1) return 0 ;; *) return 1 ;; esac
  printf '%s\n' "$out" | sed -E 's/^submodule\.(.*)\.path (.*)$/\1\t\2/'
}

# repo_row <path> <role> <base> <dirty-flags> — one `list` row for a checked-out repo.
repo_row() {
  local p="$1" dir branch dirty ahead slug url
  dir="$ROOT"; [ "$p" = . ] || dir="$ROOT/$p"
  # The configured URL, not `remote get-url`'s: that one applies url.*.insteadOf
  # rewrites, and the slug names the GitHub repo, not where fetches go.
  url=$(git -C "$dir" config --get remote.origin.url 2>/dev/null || true)
  slug=$(gh_slug "$url" 2>/dev/null) || slug=-
  branch=$(git -C "$dir" branch --show-current 2>/dev/null || true)
  [ -n "$branch" ] || branch="(detached)"
  # shellcheck disable=SC2086  # $4 is a deliberate list of flags
  if [ -n "$(git -C "$dir" status --porcelain $4 2>/dev/null)" ]; then dirty=yes; else dirty=no; fi
  ahead=$(git -C "$dir" rev-list --count '@{u}..HEAD' 2>/dev/null) || ahead=-
  printf '%s\t%s\tyes\t%s\t%s\t%s\t%s\t%s\n' "$p" "$2" "$slug" "$3" "$branch" "$dirty" "$ahead"
}

LIST_HEADER=$(printf 'repo\trole\tinitialized\tslug\tbase\tbranch\tdirty\tahead')
BASE_BRANCH=$(cfg DEFAULT_BASE_BRANCH || true)
MEMBERS_CFG=$(cfg JST_MEMBERS || true)

if [ -n "$MEMBERS_CFG" ]; then STRATEGY=submodules; else STRATEGY=single; fi
. "$SC_DIR/strategies/$STRATEGY.sh"

# --- the PR verbs (prs, gate, land) -------------------------------------------
# They work on the repo set — the root, plus members when the strategy has
# them — so a single repo is just a set without members, not another branch of
# code. Network calls go through gh.sh: gh with the project's GITHUB_PAT_TOKEN
# for that one call, never a stored gh login (JST-331).

PRS_HEADER=$(printf 'repo\tslug\tpr\tstate\tbase\turl')
TMOUT_CMD=""; command -v timeout >/dev/null 2>&1 && TMOUT_CMD="timeout 30"
GH_SH="$SC_DIR/gh.sh"
ERRF=$(mktemp "${TMPDIR:-/tmp}/repos-err.XXXXXX")
MC_DIR=""
# A lock this run took is released however it ends (machine/lock.sh); scratch files go too.
trap 'command -v mlock_release >/dev/null && mlock_release; rm -rf "$ERRF" ${MC_DIR:+"$MC_DIR"}' EXIT
ROOT_BASE="${OPT_BASE:-$BASE_BRANCH}"

# is_issue_branch <b> — <prefix>/<KEY>-<slug> (jira-api-reference §12): an issue's branch, a story's included.
is_issue_branch() { printf '%s' "$1" | grep -Eq '^(feature|hotfix)/[A-Za-z][A-Za-z0-9]*-[0-9]+(-|$)'; }

# set_bases — the story base rule (the header): STORY_BASE, the base of every repo in the set, from
# --base when it names an issue branch, else from the root's parentbranch for --branch when that does.
STORY_BASE=""
set_bases() {
  local pb
  if [ -n "$OPT_BASE" ]; then is_issue_branch "$OPT_BASE" && STORY_BASE=$OPT_BASE; return 0; fi
  pb=$(git -C "$ROOT" config "branch.$OPT_BRANCH.parentbranch" 2>/dev/null)
  case $? in 0|1) ;; *) die_usage "git can't read branch.$OPT_BRANCH.parentbranch, so its base can't be told (JSW-104)" ;; esac
  if is_issue_branch "$pb"; then STORY_BASE=$pb; ROOT_BASE=$pb; fi
  return 0
}

need_branch() {
  [ -n "$OPT_BRANCH" ] || OPT_BRANCH=$(git -C "$ROOT" branch --show-current 2>/dev/null || true)
  [ -n "$OPT_BRANCH" ] || die_usage "no branch: the root is on a detached HEAD — pass --branch <b>"
  set_bases
}

# repo_set — "repo\tslug\tbase\trole" per repo, root first (from s_list). An
# invalid JST_MEMBERS ends the run here with s_list's error= line, exit 2.
# REPO_SET_READ: a verb that judges by the set (gate) reads it once and keeps it here, so the prs and conflicts it
# runs read the same set, and a base read that failed is the one it judges (JSW-107), never a later read's.
REPO_SET_READ=""
repo_set() {
  local out
  [ -z "$REPO_SET_READ" ] || { printf '%s\n' "$REPO_SET_READ"; return 0; }
  out=$(s_list) || { printf '%s\n' "$out"; exit 2; }
  printf '%s\n' "$out" | tail -n +2 | awk -F'\t' -v rb="$ROOT_BASE" -v sb="$STORY_BASE" \
    '{ b = (sb != "") ? sb : (($2 == "root" && rb != "") ? rb : $5); print $1 "\t" $4 "\t" b "\t" $2 }'
}

urlenc() { printf '%s' "$1" | sed 's#/#%2F#g'; }   # a branch name inside an API path

# pr_rows <slug> <branch> — "pr\tstate\tbase\turl" per PR. Exit 1 on a gh error
# (message in $ERRF). An empty answer is asked once more before it stands.
pr_rows() {
  local out i
  for i in 1 2; do
    out=$($TMOUT_CMD bash "$GH_SH" pr list -R "$1" --head "$2" --state all --json number,state,baseRefName,url \
          --jq '.[] | [.number, .state, .baseRefName, .url] | @tsv' 2>"$ERRF") || return 1
    [ -n "$out" ] && break
  done
  [ -z "$out" ] || printf '%s\n' "$out"
}

v_prs() {
  local set rc=0 repo slug base role rows
  need_branch
  set=$(repo_set) || { printf '%s\n' "$set"; exit 2; }
  printf '%s\n' "$PRS_HEADER"
  while IFS=$'\t' read -r repo slug base role; do
    [ -n "$repo" ] || continue
    if [ "$slug" = - ]; then
      printf '%s\t-\t-\terror\t-\t-\n' "$repo"
      printf '%s\n' "repos: $repo: origin isn't a github.com remote, so its PRs can't be looked up" >&2
      rc=4; continue
    fi
    if ! rows=$(pr_rows "$slug" "$OPT_BRANCH"); then
      printf '%s\t%s\t-\terror\t-\t-\n' "$repo" "$slug"
      printf '%s\n' "repos: $slug: $(awk 'NF{print; exit}' "$ERRF")" >&2
      rc=4; continue
    fi
    [ "$OPT_STATE" = open ] && rows=$(printf '%s\n' "$rows" | awk -F'\t' '$2 == "OPEN"')
    if [ -z "$rows" ]; then
      printf '%s\t%s\t-\tnone\t-\t-\n' "$repo" "$slug"
    else
      printf '%s\n' "$rows" | awk -F'\t' -v r="$repo" -v s="$slug" '{ print r "\t" s "\t" $1 "\t" $2 "\t" $3 "\t" $4 }'
    fi
  done <<EOF
$set
EOF
  exit "$rc"
}

# effective <prs-rows-for-one-repo> <expected-base> — one word for a repo's PRs:
# none | OPEN <n> | MERGED <n> | stop <reason>. Several PRs → the OPEN one;
# several OPEN, an OPEN one off its base, or only CLOSED ones → stop.
effective() {
  local rows="$1" want="$2" opens n b
  [ -n "$rows" ] || { echo none; return; }
  opens=$(printf '%s\n' "$rows" | awk -F'\t' '$4 == "OPEN"' | wc -l | tr -d ' ')
  if [ "$opens" -gt 1 ]; then echo "stop several OPEN PRs in $(printf '%s' "$rows" | head -1 | cut -f1)"; return; fi
  if [ "$opens" -eq 1 ]; then
    n=$(printf '%s\n' "$rows" | awk -F'\t' '$4 == "OPEN" { print $3 }')
    b=$(printf '%s\n' "$rows" | awk -F'\t' '$4 == "OPEN" { print $5 }')
    if [ -n "$want" ] && [ "$b" != "$want" ]; then
      echo "stop $(printf '%s' "$rows" | head -1 | cut -f2)#$n targets '$b', but its base is '$want'"; return
    fi
    echo "OPEN $n"; return
  fi
  n=$(printf '%s\n' "$rows" | awk -F'\t' '$4 == "MERGED" { print $3; exit }')
  [ -n "$n" ] && { echo "MERGED $n"; return; }
  n=$(printf '%s\n' "$rows" | awk -F'\t' '$4 == "CLOSED" { print $3; exit }')
  echo "stop $(printf '%s' "$rows" | head -1 | cut -f2)#$n was closed without merging — abandoned on purpose? Ask before reviewing or replacing it"
}

# takes_part <slug> <base> — for a member with no PR: "no" (the issue branch isn't
# on its origin, or has no commits ahead of base), "pushed" (commits, no PR), or
# "error <message>".
takes_part() {
  local ahead
  if ! $TMOUT_CMD bash "$GH_SH" api "repos/$1/branches/$(urlenc "$OPT_BRANCH")" >/dev/null 2>"$ERRF"; then
    grep -qE '404|Not Found' "$ERRF" && { echo no; return; }
    echo "error $(awk 'NF{print; exit}' "$ERRF")"; return
  fi
  ahead=$($TMOUT_CMD bash "$GH_SH" api "repos/$1/compare/$(urlenc "$2")...$(urlenc "$OPT_BRANCH")" --jq .ahead_by 2>"$ERRF") \
    || { echo "error $(awk 'NF{print; exit}' "$ERRF")"; return; }
  # a count GitHub didn't give is no count: unknown, never "nothing ahead" (JSW-107)
  case "$ahead" in ''|*[!0-9]*) echo "error GitHub gave no ahead_by count ('$ahead')"; return ;; esac
  if [ "$ahead" -gt 0 ]; then echo pushed; else echo no; fi
}

# --- conflicts (and the gate's pause) ---------------------------------------------
# Dry-run merges with git merge-tree --write-tree (git ≥ 2.38): nothing in a
# worktree or an index moves. Only git runs here, no GitHub API.

CONFLICTS_HEADER=$(printf 'repo\tagainst\tresult\tfiles\tsensitive\trecipe')
ZERO_SHA=0000000000000000000000000000000000000000

# merge_tree_ok — 0 when git has merge-tree --write-tree (2.38); 1 an older git (GIT_V its version); 2 when `git version`
# fails (ERRF): unknown, never an old git, which a gate answers without its conflict check (JSW-105).
GIT_V=""
git_version() { git version 2>/dev/null | awk '{ print $3 }'; }
merge_tree_ok() {
  local v maj min
  v=$(git version 2>"$ERRF") || { GIT_V=""; return 2; }
  GIT_V=$(printf '%s\n' "$v" | awk '{ print $3; exit }')
  v=$GIT_V; maj=${v%%.*}; min=${v#*.}; min=${min%%.*}
  case "$maj" in ''|*[!0-9]*) return 1 ;; esac
  case "$min" in ''|*[!0-9]*) return 1 ;; esac
  [ "$maj" -gt 2 ] || { [ "$maj" -eq 2 ] && [ "$min" -ge 38 ]; }
}

# gitlinks_moved <dir> <from> <to> — "path\tsha" per member pointer <to> changed since <from>. Every one, whatever
# submodule.<name>.ignore or diff.ignoreSubmodules say: with `all`, git diff drops a pointer's move (JSW-104).
# 1 when git diff fails (ERRF): its empty output is no answer, never "nothing moved".
gitlinks_moved() {
  local out
  out=$(git -C "$1" diff --raw --no-abbrev --no-renames --ignore-submodules=none "$2" "$3" 2>"$ERRF") || return 1
  printf '%s\n' "$out" | awk -F'\t' 'NF { split($1, m, " "); if (m[1] == ":160000" || m[2] == "160000") print $2 "\t" m[4] }'
}

# missing_of <dir> <a> <b> — how many of the two commits <dir> lacks (0, 1 or 2); 1 when git fails.
missing_of() {
  local out
  out=$(printf '%s\n%s\n' "$2" "$3" | git -C "$1" cat-file --batch-check='%(objecttype)' 2>/dev/null) || return 1
  [ "$(printf '%s\n' "$out" | wc -l | tr -d ' ')" = 2 ] || return 1
  printf '%s\n' "$out" | awk '$1 != "commit" { n++ } END { print n + 0 }'
}

# contains_other <member-dir> <a> <b> — one commit contains the other (a fast-forward), read in the member. 0 yes; 1 no:
# git's own no, a pointer removed, the member not checked out here, or a commit its origin hasn't (after a fetch that
# worked); 2 when a git read or the fetch fails: classify's error, never a conflict it didn't read (JSW-104).
contains_other() {
  local top rc miss a b
  [ -d "$1" ] || return 1
  top=$(git -C "$1" rev-parse --show-toplevel 2>/dev/null) || return 2
  [ "$top" = "$1" ] || return 1
  [ "$2" != "$ZERO_SHA" ] && [ "$3" != "$ZERO_SHA" ] || return 1   # a pointer removed is a real conflict
  miss=$(missing_of "$1" "$2" "$3") || return 2
  if [ "$miss" != 0 ]; then
    git -C "$1" fetch -q origin 2>/dev/null || return 2
    miss=$(missing_of "$1" "$2" "$3") || return 2
    [ "$miss" = 0 ] || return 1
  fi
  for a in "$2" "$3"; do
    b=$3; [ "$a" = "$2" ] || b=$2
    git -C "$1" merge-base --is-ancestor "$a" "$b" 2>/dev/null; rc=$?
    case "$rc" in 0) return 0 ;; 1) ;; *) return 2 ;; esac
  done
  return 1
}

# sensitive_path <path> — a path a human resolves, grant or not (JSW-33): the project's own
# machinery (.jst/, stack, stack.d/, CI workflows, .gitmodules), database migrations, and credentials (a file named
# for them, a key file). The one list (stories-spec.md §8): refresh flags its conflicts from it too (JSW-89).
sensitive_path() {
  case "$1" in
    stack|.jst/*|stack.d/*|.github/workflows/*|migrations/*|*/migrations/*) return 0 ;;
    .gitmodules|*credential*|*.pem) return 0 ;;
  esac
  return 1
}

# file_marks <dir> <merge-base> <path> — "sensitive", "recipe <name>" or nothing, for a conflicted
# file. The migration-number recipe: both sides added a numbered migration at the same path
# (absent at the merge base), so renumbering one onto the other's leaf resolves it; any other
# migration conflict is sensitive. The same number under two names merges clean: migration_clashes.
# 1 when git can't read the merge base (ERRF): a failed read is never "absent", which is the recipe (JSW-104).
file_marks() {
  local at
  case "$3" in
    migrations/[0-9][0-9][0-9][0-9]_*.py|*/migrations/[0-9][0-9][0-9][0-9]_*.py)
      at=$(git -C "$1" ls-tree "$2" -- "$3" 2>"$ERRF") || return 1
      [ -n "$at" ] || { echo "recipe migration-number"; return 0; } ;;
  esac
  sensitive_path "$3" && echo sensitive
  return 0
}

# added_migrations <dir> <merge-base> <side> — the numbered migrations <side> added since the merge base; 1 when
# git diff-tree fails (ERRF).
added_migrations() {
  local out
  out=$(git -C "$1" diff-tree -r --name-only --no-renames --diff-filter=A "$2" "$3" 2>"$ERRF") || return 1
  printf '%s\n' "$out" | grep -E '(^|/)migrations/[0-9]{4}_[^/]*\.py$'
  return 0
}

# migration_clashes <dir> <merge-base> <ours> <theirs> — "ours\ttheirs" per pair of numbered migrations,
# one added by each side since the merge base, in one folder under one number with two names (JSW-36).
# Git merges them clean; Django's migrate then finds two leaves. The recipe renumbers ours, never theirs.
# 1 when a side's migrations can't be read (ERRF).
migration_clashes() {
  local o t
  { o=$(added_migrations "$1" "$2" "$3") && t=$(added_migrations "$1" "$2" "$4"); } || return 1
  [ -n "$o" ] && [ -n "$t" ] || return 0
  awk 'FILENAME == ARGV[1] { t[++n] = $0; next }
       { k = $0; sub(/_[^\/]*$/, "", k)
         for (i = 1; i <= n; i++) { j = t[i]; sub(/_[^\/]*$/, "", j); if (j == k && t[i] != $0) print $0 "\t" t[i] } }' \
    <(printf '%s\n' "$t") <(printf '%s\n' "$o")
}

# classify <dir> <ours> <theirs> <base|other> — "result\tfiles\tsensitive\trecipe" for merging <theirs>
# into <ours> (`-` for an empty column). GitHub doesn't look inside submodules: a pointer both sides
# moved to different commits is a conflict there even when git fast-forwards it, so those are judged
# here, not by merge-tree. sensitive: the conflicted files a human resolves; recipe: <recipe>:<path>
# for the ones a mechanical recipe resolves (gitlink, migration-number). One migration number
# under two names, one per side, is a conflict too (both in files, ours the recipe's), though git merges it.
# Every git read's exit status is checked: one that fails is an `error` row, never a clean or behind (JSW-104).
classify() {
  local d="$1" ours="$2" theirs="$3" mb out mrc names moved p a b real="" links="" sens="" recipe="" m o t clashes rc
  mb=$(git -C "$d" merge-base "$ours" "$theirs" 2>/dev/null) \
    || { printf 'error\t%s and %s have no common history\t-\t-\n' "${ours#refs/remotes/}" "${theirs#refs/remotes/}"; return; }
  out=$(git -C "$d" merge-tree --write-tree --name-only --no-messages "$ours" "$theirs" 2>"$ERRF"); mrc=$?
  case "$mrc" in
    0) names="" ;;
    1) names=$(printf '%s\n' "$out" | tail -n +2 | awk 'NF') ;;
    *) printf 'error\tgit merge-tree failed: %s\t-\t-\n' "$(awk 'NF{print; exit}' "$ERRF")"; return ;;
  esac
  { o=$(gitlinks_moved "$d" "$mb" "$ours") && t=$(gitlinks_moved "$d" "$mb" "$theirs"); } \
    || { printf 'error\tgit diff failed: %s\t-\t-\n' "$(awk 'NF{print; exit}' "$ERRF")"; return; }
  moved=$(awk -F'\t' 'NR == FNR { if (NF) o[$1] = $2; next } NF && ($1 in o) && o[$1] != $2 { print $1 "\t" o[$1] "\t" $2 }' \
            <(printf '%s\n' "$o") <(printf '%s\n' "$t"))
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    printf '%s\n' "$moved" | cut -f1 | grep -qxF -- "$p" && continue   # a pointer: judged below
    real="${real:+$real }$p"
  done <<EOF
$names
EOF
  while IFS=$'\t' read -r p a b; do
    [ -n "$p" ] || continue
    contains_other "$d/$p" "$a" "$b"; rc=$?
    case "$rc" in
      0) links="${links:+$links }$p" ;;
      1) real="${real:+$real }$p" ;;
      *) printf 'error\t%s: git can'"'"'t tell whether one of its pointers contains the other\t-\t-\n' "$p"; return ;;
    esac
  done <<EOF
$moved
EOF
  for p in $real; do
    m=$(file_marks "$d" "$mb" "$p") || { printf 'error\tgit ls-tree failed: %s\t-\t-\n' "$(awk 'NF{print; exit}' "$ERRF")"; return; }
    case "$m" in
      sensitive) sens="${sens:+$sens }$p" ;;
      recipe*)   recipe="${recipe:+$recipe }${m#recipe }:$p" ;;
    esac
  done
  clashes=$(migration_clashes "$d" "$mb" "$ours" "$theirs") \
    || { printf 'error\tgit diff-tree failed: %s\t-\t-\n' "$(awk 'NF{print; exit}' "$ERRF")"; return; }
  while IFS=$'\t' read -r a b; do   # the same number under two names: a conflict git doesn't see
    [ -n "$a" ] || continue
    for p in "$a" "$b"; do case " $real " in *" $p "*) ;; *) real="${real:+$real }$p" ;; esac; done
    case " $recipe " in *" migration-number:$a "*) ;; *) recipe="${recipe:+$recipe }migration-number:$a" ;; esac
  done <<EOF
$clashes
EOF
  for p in $links; do recipe="${recipe:+$recipe }gitlink:$p"; done
  if [ -n "$real" ]; then printf 'conflict\t%s\t%s\t%s\n' "$real${links:+ $links}" "${sens:--}" "${recipe:--}"
  elif [ -n "$links" ]; then printf 'gitlink\t%s\t-\t%s\n' "$links" "$recipe"
  elif [ "$4" = base ]; then
    git -C "$d" merge-base --is-ancestor "$theirs" "$ours" 2>"$ERRF"; rc=$?
    case "$rc" in
      0) printf 'clean\t-\t-\t-\n' ;;
      1) printf 'behind\t-\t-\t-\n' ;;
      *) printf 'error\tgit merge-base failed: %s\t-\t-\n' "$(awk 'NF{print; exit}' "$ERRF")" ;;
    esac
  else printf 'clean\t-\t-\t-\n'; fi
}

# conflict_rows <repos, space-separated; empty = every repo> <against…> — the conflicts
# table's rows (no header) into CROWS; returns 4 when a row is an `error`. CF_OLD_GIT is set
# when git can't dry-run a merge at all; CF_GIT_ERR when `git version` failed (every row an error, JSW-105).
CROWS="" CF_OLD_GIT="" CF_GIT_ERR=""
conflict_rows() {
  local only="$1" against="$2" set repo slug base role dir heads a res rc=0 lsr
  CROWS="" CF_OLD_GIT="" CF_GIT_ERR=""
  set=$(repo_set) || { printf '%s\n' "$set"; exit 2; }
  merge_tree_ok
  case $? in 0) ;; 1) CF_OLD_GIT=${GIT_V:-unknown} ;; *) CF_GIT_ERR="git version failed: $(awk 'NF{print; exit}' "$ERRF")" ;; esac
  # row <repo> <against> <result> <files…> — <files…> is classify's three columns, or an error's reason.
  row() { case "$4" in *"	"*) CROWS="$CROWS$1	$2	$3	$4
" ;; *) CROWS="$CROWS$1	$2	$3	$4	-	-
" ;; esac; }
  while IFS=$'\t' read -r repo slug base role; do
    [ -n "$repo" ] || continue
    if [ -n "$only" ]; then case " $only " in *" $repo "*) ;; *) continue ;; esac; fi
    dir="$ROOT"; [ "$repo" = . ] || dir="$ROOT/$repo"
    if [ -n "$CF_OLD_GIT" ]; then
      row "$repo" "origin/$base" error "git ${CF_OLD_GIT:-unknown} has no merge-tree --write-tree (needs 2.38 or later)"; rc=4; continue
    fi
    if [ -n "$CF_GIT_ERR" ]; then row "$repo" "origin/$base" error "$CF_GIT_ERR"; rc=4; continue; fi
    if [ "$repo" != . ] && [ "$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null)" != "$dir" ]; then
      row "$repo" "origin/$base" error "not checked out here, so it can't be read"; rc=4; continue
    fi
    # One look at origin's branches, then one fetch of those that exist.
    if ! lsr=$($TMOUT_CMD git -C "$dir" ls-remote --heads origin 2>"$ERRF"); then
      row "$repo" "origin/$base" error "can't read origin's branches: $(awk 'NF{print; exit}' "$ERRF")"; rc=4; continue
    fi
    heads=" $(printf '%s\n' "$lsr" | awk -F'\t' '{ sub("^refs/heads/", "", $2); print $2 }' | paste -sd' ' -) "
    has() { case "$heads" in *" $1 "*) return 0 ;; esac; return 1; }
    if ! has "$OPT_BRANCH"; then
      [ "$repo" = . ] || continue   # a member without the issue branch takes no part
      row "$repo" "origin/$base" error "origin has no $OPT_BRANCH"; rc=4; continue
    fi
    local refspecs="+refs/heads/$OPT_BRANCH:refs/remotes/origin/$OPT_BRANCH"
    has "$base" && refspecs="$refspecs +refs/heads/$base:refs/remotes/origin/$base"
    for a in $against; do has "$a" && refspecs="$refspecs +refs/heads/$a:refs/remotes/origin/$a"; done
    # shellcheck disable=SC2086  # a deliberate list of refspecs
    if ! $TMOUT_CMD git -C "$dir" fetch -q origin $refspecs 2>"$ERRF"; then
      row "$repo" "origin/$base" error "fetch failed: $(awk 'NF{print; exit}' "$ERRF")"; rc=4; continue
    fi
    if has "$base"; then
      res=$(classify "$dir" "refs/remotes/origin/$OPT_BRANCH" "refs/remotes/origin/$base" base)
      row "$repo" "origin/$base" "${res%%	*}" "${res#*	}"; [ "${res%%	*}" = error ] && rc=4
    else
      row "$repo" "origin/$base" error "origin has no $base"; rc=4
    fi
    for a in $against; do
      [ "$a" != "$OPT_BRANCH" ] || continue
      if ! has "$a"; then
        [ "$repo" = . ] || continue   # the other issue doesn't touch this member
        row "$repo" "$a" error "origin has no $a"; rc=4; continue
      fi
      res=$(classify "$dir" "refs/remotes/origin/$OPT_BRANCH" "refs/remotes/origin/$a" other)
      row "$repo" "$a" "${res%%	*}" "${res#*	}"; [ "${res%%	*}" = error ] && rc=4
    done
  done <<EOF
$set
EOF
  return "$rc"
}

v_conflicts() {
  local rc
  need_branch
  conflict_rows "" "$OPT_AGAINST"; rc=$?
  printf '%s\n%s' "$CONFLICTS_HEADER" "$CROWS"
  exit "$rc"
}

RESOLUTIONS_HEADER=$(printf 'repo\tcommit\tby\tfiles')

# v_resolutions — the conflict-resolving merges on origin/--branch that its base lacks, per repo of the
# set, newest first (JSW-33): a merge whose parents, merged again, conflict — the resolve mode's
# (its Conflict-Resolved: trailer, by=agent) or one made by hand (by=hand). files: what it resolved.
# The reviewer's resolution review keys on them; `git show --remerge-diff <commit>` shows each.
# Every git read's exit status is checked: one that fails is an error row (exit 4), never a shorter clean list (JSW-105).
v_resolutions() {
  local set repo slug base role dir lsr m p1 p res by rc=0 parents merges body top
  need_branch
  set=$(repo_set) || { printf '%s\n' "$set"; exit 2; }
  printf '%s\n' "$RESOLUTIONS_HEADER"
  merge_tree_ok
  case $? in
    0) ;;
    1) printf '.\t-\terror\tgit %s has no merge-tree --write-tree (needs 2.38 or later)\n' "$GIT_V"; exit 4 ;;
    *) printf '.\t-\terror\tgit version failed: %s\n' "$(awk 'NF{print; exit}' "$ERRF")"; exit 4 ;;
  esac
  while IFS=$'\t' read -r repo slug base role; do
    [ -n "$repo" ] || continue
    dir="$ROOT"; [ "$repo" = . ] || dir="$ROOT/$repo"
    if [ "$repo" != . ]; then   # a member not checked out here is pinned: it takes no part in this worktree
      [ -e "$dir/.git" ] || continue
      if ! top=$(git -C "$dir" rev-parse --show-toplevel 2>"$ERRF"); then
        printf '%s\t-\terror\tgit can'"'"'t read its checkout: %s\n' "$repo" "$(awk 'NF{print; exit}' "$ERRF")"; rc=4; continue
      fi
      [ "$top" = "$dir" ] || continue
    fi
    if ! lsr=$($TMOUT_CMD git -C "$dir" ls-remote --heads origin 2>"$ERRF"); then
      printf '%s\t-\terror\tcannot read the branches of origin: %s\n' "$repo" "$(awk 'NF{print; exit}' "$ERRF")"; rc=4; continue
    fi
    printf '%s\n' "$lsr" | awk -F'\t' -v r="refs/heads/$OPT_BRANCH" '$2 == r { f = 1 } END { exit !f }' || continue  # no part
    if ! printf '%s\n' "$lsr" | awk -F'\t' -v r="refs/heads/$base" '$2 == r { f = 1 } END { exit !f }'; then
      printf '%s\t-\terror\torigin has no %s\n' "$repo" "$base"; rc=4; continue
    fi
    if ! $TMOUT_CMD git -C "$dir" fetch -q origin "+refs/heads/$OPT_BRANCH:refs/remotes/origin/$OPT_BRANCH" \
         "+refs/heads/$base:refs/remotes/origin/$base" 2>"$ERRF"; then
      printf '%s\t-\terror\tfetch failed: %s\n' "$repo" "$(awk 'NF{print; exit}' "$ERRF")"; rc=4; continue
    fi
    # The merges to look at: a rev-list that fails lists none, which must never read as "no resolution" (JSW-105).
    if ! merges=$(git -C "$dir" rev-list --merges "refs/remotes/origin/$OPT_BRANCH" "^refs/remotes/origin/$base" 2>"$ERRF"); then
      printf '%s\t-\terror\tgit rev-list failed: %s\n' "$repo" "$(awk 'NF{print; exit}' "$ERRF")"; rc=4; continue
    fi
    for m in $merges; do
      if ! parents=$(git -C "$dir" rev-list --parents -n 1 "$m" 2>"$ERRF") || [ -z "$parents" ]; then
        printf '%s\t%s\terror\tgit rev-list can'"'"'t read its parents: %s\n' "$repo" "$m" "$(awk 'NF{print; exit}' "$ERRF")"; rc=4; continue
      fi
      parents=${parents#* }; p1=${parents%% *}
      for p in ${parents#* }; do
        res=$(classify "$dir" "$p1" "$p" other)
        case "${res%%	*}" in
          conflict|gitlink)
            if ! body=$(git -C "$dir" log -1 --format=%B "$m" 2>"$ERRF"); then   # never by=hand for a body not read
              printf '%s\t%s\terror\tgit log can'"'"'t read its message: %s\n' "$repo" "$m" "$(awk 'NF{print; exit}' "$ERRF")"; rc=4; break
            fi
            if printf '%s\n' "$body" | grep -q '^Conflict-Resolved:'; then by=agent; else by=hand; fi
            printf '%s\t%s\t%s\t%s\n' "$repo" "$m" "$by" "$(printf '%s' "$res" | cut -f2)"
            break ;;
          error) printf '%s\t%s\terror\t%s\n' "$repo" "$m" "$(printf '%s' "$res" | cut -f2)"; rc=4; break ;;
        esac
      done
    done
  done <<EOF
$set
EOF
  exit "$rc"
}

SINCE_HEADER=$(printf 'commit\tkind')

since_out() {   # since_out <verdict> <reason> [exit] — the since verb's answer, its rows from SROWS
  printf 'verdict=%s\nreason=%s\n%s\n' "$1" "$2" "$SINCE_HEADER"
  [ -z "$SROWS" ] || printf '%s' "$SROWS"
  exit "${3:-0}"
}
# since_err <what> — verdict=error (exit 4): a git read failed, its first stderr line (ERRF) said (JSW-105).
since_err() { since_out error "$1: $(awk 'NF{print; exit}' "$ERRF")" 4; }

# v_since — does an approval at --commit still cover origin/--branch in --repo (JSW-33)? Every commit
# on the branch since --commit that its base lacks, by kind: a resolution (a merge whose parents,
# merged again, conflict — a resolutions row), a base-merge (only origin/<base> commits merged in, and
# its tree is the clean merge's: nothing to review), or anything else, a merge or a commit, which no
# review read. A branch that doesn't contain --commit (a rebase, a force push) is a full re-review too.
# Every git read's exit status is checked: one that fails is verdict=error, never approved (JSW-105). A yes/no read
# (merge-base --is-ancestor) is "no" only on git's own 1; any other exit is unknown.
v_since() {
  local set line slug base role dir head c parents p1 p k res others=0 resol=0 n rc list mt tree why
  SROWS=""
  need_branch
  [ -n "$OPT_REPO" ] || die_usage "since needs --repo <path> (. for the root)"
  printf '%s' "$OPT_COMMIT" | grep -Eqx '[0-9a-f]{7,40}' || die_usage "since needs --commit <sha> (got '$OPT_COMMIT')"
  set=$(repo_set) || { printf '%s\n' "$set"; exit 2; }
  line=$(printf '%s\n' "$set" | awk -F'\t' -v r="$OPT_REPO" '$1 == r')
  [ -n "$line" ] || die_usage "--repo '$OPT_REPO' is not one of this project's repos"
  IFS=$'\t' read -r _ slug base role <<EOF
$line
EOF
  dir="$ROOT"; [ "$OPT_REPO" = . ] || dir="$ROOT/$OPT_REPO"
  merge_tree_ok
  case $? in
    0) ;;
    1) since_out error "git $GIT_V has no merge-tree --write-tree (needs 2.38 or later)" 4 ;;
    *) since_err "git version failed" ;;
  esac
  if ! $TMOUT_CMD git -C "$dir" fetch -q origin "+refs/heads/$OPT_BRANCH:refs/remotes/origin/$OPT_BRANCH" \
       "+refs/heads/$base:refs/remotes/origin/$base" 2>"$ERRF"; then
    since_out error "fetch failed: $(awk 'NF{print; exit}' "$ERRF")" 4
  fi
  head=$(git -C "$dir" rev-parse --verify -q "refs/remotes/origin/$OPT_BRANCH^{commit}" 2>"$ERRF") && [ -n "$head" ] \
    || since_err "git rev-parse can't read origin/$OPT_BRANCH"
  git -C "$dir" merge-base --is-ancestor "$OPT_COMMIT" "$head" 2>"$ERRF"; rc=$?
  case "$rc" in
    0) ;;
    1) since_out full "origin/$OPT_BRANCH doesn't contain the approved $OPT_COMMIT (a rebase or a force push)" ;;
    *) # git's failure, or a commit this clone hasn't (a force push that dropped it, before this clone fetched it)
       why=$(awk 'NF{print; exit}' "$ERRF")
       git -C "$dir" rev-parse -q --verify "$OPT_COMMIT^{commit}" >/dev/null 2>"$ERRF"; rc=$?
       case "$rc" in
         1) since_out full "origin/$OPT_BRANCH doesn't contain the approved $OPT_COMMIT (a rebase or a force push)" ;;
         0) since_out error "git merge-base can't tell whether origin/$OPT_BRANCH contains $OPT_COMMIT: $why" 4 ;;
         *) since_err "git rev-parse can't tell whether $OPT_COMMIT is here" ;;
       esac ;;
  esac
  list=$(git -C "$dir" rev-list --reverse "$head" "^$OPT_COMMIT" "^refs/remotes/origin/$base" 2>"$ERRF") \
    || since_err "git rev-list failed"
  for c in $list; do
    parents=$(git -C "$dir" rev-list --parents -n 1 "$c" 2>"$ERRF") && [ -n "$parents" ] \
      || since_err "$c: git rev-list can't read its parents"
    parents=$(printf '%s\n' "$parents" | cut -d' ' -f2-)
    if [ "$parents" = "${parents#* }" ]; then SROWS="$SROWS$c	commit
"; others=$((others + 1)); continue; fi
    p1=${parents%% *}; k=""
    for p in ${parents#* }; do
      res=$(classify "$dir" "$p1" "$p" other)
      case "${res%%	*}" in
        conflict|gitlink) k=resolution; break ;;
        error) since_out error "$c: $(printf '%s' "$res" | cut -f2)" 4 ;;
      esac
    done
    if [ -z "$k" ]; then
      k=base-merge; n=0
      for p in ${parents#* }; do
        n=$((n + 1))
        git -C "$dir" merge-base --is-ancestor "$p" "refs/remotes/origin/$base" 2>"$ERRF"; rc=$?
        case "$rc" in 0) ;; 1) k=merge ;; *) since_err "$c: git merge-base can't tell whether ${p:0:12} is on origin/$base" ;; esac
      done
      [ "$n" -eq 1 ] || k=merge   # an octopus
      if [ "$k" = base-merge ]; then   # its tree is the clean merge's (merge-tree: 0 clean, 1 conflicts; else a failure)
        mt=$(git -C "$dir" merge-tree --write-tree "$p1" "${parents#* }" 2>"$ERRF"); rc=$?
        [ "$rc" -le 1 ] || since_err "$c: git merge-tree failed"
        tree=$(git -C "$dir" rev-parse --verify -q "$c^{tree}" 2>"$ERRF") && [ -n "$tree" ] \
          || since_err "$c: git rev-parse can't read its tree"
        [ "$rc" -eq 0 ] && [ "$(printf '%s\n' "$mt" | head -1)" = "$tree" ] || k=merge
      fi
    fi
    SROWS="$SROWS$c	$k
"
    case "$k" in resolution) resol=$((resol + 1)) ;; merge) others=$((others + 1)) ;; esac
  done
  [ "$others" -eq 0 ] || since_out full "$others commit(s) since the approval no review read (a commit, or a merge that isn't a clean one of origin/$base)"
  [ "$resol" -eq 0 ] || since_out resolution-review "$resol conflict-resolving merge(s) since the approval, the rest clean merges of origin/$base"
  case "$head" in "$OPT_COMMIT"*) since_out approved "origin/$OPT_BRANCH is the approved commit" ;; esac
  since_out approved "only clean merges of origin/$base since the approval"
}

# gate_go <phase> <reason> <root> <members> <repos to check> — the gate's answer for a phase that
# would start a review or a merge: phase=conflict instead when a repo conflicts with its base.
gate_go() {
  local crc said
  conflict_rows "$5" ""; crc=$?
  if [ -n "$CF_OLD_GIT" ]; then
    gate_out "$1" "$2 (conflicts not checked: git $CF_OLD_GIT has no merge-tree --write-tree, needs 2.38)" "$3" "$4"
  fi
  if [ "$crc" -ne 0 ]; then
    said=$(printf '%s' "$CROWS" | awk -F'\t' '$3 == "error" { print $1 ": " $4; exit }')
    GATE_EXTRA="unknown=conflicts"
    gate_out stop "conflicts unknown for $said — unknown is not none" "$3" "$4"
  fi
  said=$(printf '%s' "$CROWS" | awk -F'\t' '$3 == "conflict" {
           printf "%sconflicts with %s in %s: %s", sep, $2, ($1 == "." ? "the root" : $1), $4; sep = "; " }')
  if [ -n "$said" ]; then
    GATE_EXTRA="sensitive=$(printf '%s' "$CROWS" | awk -F'\t' '$3 == "conflict" && $5 != "-" {
                  n = split($5, f, " "); for (i = 1; i <= n; i++) { printf "%s%s:%s", sep, $1, f[i]; sep = " " } }')"
    gate_out conflict "$said" "$3" "$4"
  fi
  gate_out "$1" "$2" "$3" "$4"
}

v_gate() {
  local prsout rc set repo slug base role eff word root="none" root_n="" stop="" open_m="" merged_m="" n_part=0 tp
  need_branch
  set=$(repo_set) || { printf '%s\n' "$set"; exit 2; }
  REPO_SET_READ=$set   # one read of the set for the whole gate: prs, the conflict check
  prsout=$(v_prs); rc=$?
  [ "$rc" -eq 2 ] && { printf '%s\n' "$prsout"; exit 2; }
  # GATE_EXTRA: one more key=value line — sensitive= with conflict, unknown= with a stop that
  # couldn't read the state (prs: gh failed; conflicts: a fetch or merge-tree failed).
  gate_out() { printf 'phase=%s\nreason=%s\nroot=%s\nmembers=%s\n%s%s\n' "$1" "$2" "$3" "$4" "${GATE_EXTRA:+$GATE_EXTRA
}" "$prsout"; exit 0; }
  GATE_EXTRA=""
  if [ "$rc" -ne 0 ]; then
    GATE_EXTRA="unknown=prs"
    gate_out stop "PRs unknown for: $(printf '%s\n' "$prsout" | awk -F'\t' '$4 == "error" { print $1 }' | paste -sd' ' -) — gh failed; unknown is not none" unknown unknown
  fi
  while IFS=$'\t' read -r repo slug base role; do
    [ -n "$repo" ] || continue
    # A member's base unreadable from .gitmodules (member_base's `error`: a read that failed, or `branch = .`) is no
    # base to judge its PRs or its commits ahead against: unknown, never a stop that names `error` as its base (JSW-107).
    if [ "$base" = error ]; then
      [ -n "$stop" ] || { stop="$repo: its base can't be read from .gitmodules, so its PRs and commits can't be judged against it — unknown is not none"; GATE_EXTRA="unknown=prs"; }
      continue
    fi
    eff=$(effective "$(printf '%s\n' "$prsout" | awk -F'\t' -v r="$repo" 'NR > 1 && $1 == r && $4 != "none"')" "$base")
    word=${eff%% *}
    if [ "$word" = stop ]; then stop="${stop:-${eff#stop }}"; continue; fi
    if [ "$role" = root ]; then
      root=$(printf '%s' "$word" | tr '[:upper:]' '[:lower:]'); root_n=${eff#* }
      continue
    fi
    case "$word" in
      OPEN)   open_m="${open_m:+$open_m }$repo"; n_part=$((n_part + 1)) ;;
      MERGED) merged_m="${merged_m:+$merged_m }$repo"; n_part=$((n_part + 1)) ;;
      none)
        tp=$(takes_part "$slug" "$base")
        case "$tp" in
          pushed) stop="${stop:-$repo has commits on $OPT_BRANCH ahead of $base, but no PR — pushed, no PR}" ;;
          error*) [ -n "$stop" ] || { stop="could not tell whether $repo takes part: ${tp#error } — unknown is not none"; GATE_EXTRA="unknown=prs"; } ;;
        esac ;;
    esac
  done <<EOF
$set
EOF
  local members=n/a
  if printf '%s\n' "$set" | awk -F'\t' '$4 == "member"' | grep -q .; then
    if   [ -n "$open_m" ] && [ -n "$merged_m" ]; then members=mixed
    elif [ -n "$open_m" ];   then members=open
    elif [ -n "$merged_m" ]; then members=merged
    else members=none; fi
  fi
  [ -n "$stop" ] && gate_out stop "$stop" "$root" "$members"
  if [ "$n_part" -eq 0 ]; then   # the root is the only repo with work: today's single-step check
    case "$root" in
      none)   gate_out none "no PR on $OPT_BRANCH in any repo" "$root" "$members" ;;
      open)   gate_go review "PR #$root_n open" "$root" "$members" . ;;
      merged) gate_out merged "PR #$root_n merged" "$root" "$members" ;;
    esac
  fi
  # The pause checks the repos whose merge is still ahead: the root, and each member whose PR is
  # open (a merged member's branch is in its base already, squashed or not). The root's own PR, open
  # beside them, is part of the set: it merges last, after the lander (JSW-88, item 168).
  if [ -n "$open_m" ]; then
    case "$root" in
      none|open) gate_go review "member PRs open: $open_m${merged_m:+ (merged: $merged_m)}$([ "$root" = open ] && echo "; the root PR #$root_n merges last, after the lander")" "$root" "$members" ". $open_m" ;;
      *)    gate_out stop "the root PR #$root_n is $root while member PRs are still open ($open_m) — it lands only after they merge" "$root" "$members" ;;
    esac
  fi
  # Every member PR merged: where are their pointers? On the root's base (landed), on the root's
  # branch (staged: the lander's commit, the landing PR's head), or not yet (the lander's turn).
  gate_pointers "$set" "$prsout"
  case "$GP" in
    unknown*) GATE_EXTRA="unknown=prs"; gate_out stop "the members' pointers unknown: ${GP#unknown } — unknown is not none" "$root" "$members" ;;
  esac
  local key; key=$(mc_branch_key "$OPT_BRANCH")
  if [ "$root" = open ] && [ "$GP" != none ]; then
    local res; res=$(classify "$ROOT" "refs/remotes/origin/$OPT_BRANCH" "refs/remotes/origin/$ROOT_BASE" base)
    case "${res%%	*}" in
      gitlink) gate_out land "every member PR is merged ($merged_m); another landing moved a pointer the root PR #$root_n moves too — the lander re-lands it: repos.sh land $key" "$root" "$members" ;;
      error)   # never review-landing on a read that failed (JSW-105)
        GATE_EXTRA="unknown=conflicts"
        gate_out stop "conflicts unknown for .: $(printf '%s' "$res" | cut -f2) — unknown is not none" "$root" "$members" ;;
    esac
    gate_go review-landing "every member PR is merged ($merged_m) and its pointer is on the root PR #$root_n's branch — merge it last" "$root" "$members" .
  fi
  if [ "$GP" = landed ]; then gate_out merged "every member PR is merged ($merged_m) and its pointer landed on $ROOT_BASE" "$root" "$members"; fi
  gate_out land "every member PR is merged ($merged_m); the workspace's pointers to land: repos.sh land $key" "$root" "$members"
}

# gate_pointers <set> <prs> — GP: where the merged member PRs' merge commits are recorded: `landed` (the pointer on
# origin/<base> contains each), `staged` (the pointer on origin/<branch> does: the landing PR's head), `none`, or
# `unknown <why>`. One `gh pr view` per merged member (its merge commit), and the root's refs as fetched.
# Every git read's exit status is checked: one that fails is unknown, never "not there" (JSW-105). Whether a pointer
# contains a merge commit is land_shape_contains' answer (machine/land.sh): a commit still missing after a fetch that
# worked is not there; a fetch or a read that failed is unknown.
GP=""
gate_pointers() {
  local repo slug base role eff mc p landed=1 staged=1 rc ref which lsr has="" b
  # The root's base and branch as origin has them now: a ref origin hasn't records no pointer (never a stale one).
  lsr=$($TMOUT_CMD git -C "$ROOT" ls-remote --heads origin 2>"$ERRF") \
    || { GP="unknown can't read the root's branches on origin: $(awk 'NF{print; exit}' "$ERRF")"; return; }
  for b in "$ROOT_BASE" "$OPT_BRANCH"; do
    printf '%s\n' "$lsr" | awk -F'\t' -v r="refs/heads/$b" '$2 == r { f = 1 } END { exit !f }' || continue
    has="$has $b "
    $TMOUT_CMD git -C "$ROOT" fetch -q origin "+refs/heads/$b:refs/remotes/origin/$b" 2>"$ERRF" \
      || { GP="unknown the root's fetch of $b failed: $(awk 'NF{print; exit}' "$ERRF")"; return; }
  done
  while IFS=$'\t' read -r repo slug base role; do
    [ "$role" = member ] || continue
    eff=$(effective "$(printf '%s\n' "$2" | awk -F'\t' -v r="$repo" 'NR > 1 && $1 == r && $4 != "none"')" "$base")
    case "$eff" in MERGED*) ;; *) continue ;; esac
    [ "$slug" != - ] || { GP="unknown $repo: its origin's GitHub repo can't be read, so its PR's merge commit can't be"; return; }
    mc=$($TMOUT_CMD bash "$GH_SH" pr view "${eff#MERGED }" -R "$slug" --json mergeCommit --jq .mergeCommit.oid 2>"$ERRF") \
      || { GP="unknown $slug#${eff#MERGED }: $(awk 'NF{print; exit}' "$ERRF")"; return; }
    [ -n "$mc" ] && [ "$mc" != null ] || { GP="unknown $slug#${eff#MERGED }: GitHub gave no merge commit"; return; }
    [ -e "$ROOT/$repo/.git" ] || { GP="unknown $repo isn't checked out here"; return; }
    p=$(git -C "$ROOT/$repo" rev-parse --show-toplevel 2>"$ERRF") \
      || { GP="unknown $repo: git can't read its checkout: $(awk 'NF{print; exit}' "$ERRF")"; return; }
    [ "$p" = "$ROOT/$repo" ] || { GP="unknown $repo isn't checked out here"; return; }
    for which in base branch; do
      b=$ROOT_BASE; [ "$which" = base ] || b=$OPT_BRANCH
      ref="refs/remotes/origin/$b"; p=""
      case "$has" in
        *" $b "*) p=$(git -C "$ROOT" ls-tree "$ref" -- "$repo" 2>"$ERRF") \
                    || { GP="unknown git ls-tree can't read $repo's pointer on origin/$b: $(awk 'NF{print; exit}' "$ERRF")"; return; }
                  p=$(printf '%s\n' "$p" | awk '$1 == "160000" { print $3 }') ;;
      esac
      rc=1   # no pointer: nothing there. Else the lander's proof (machine/land.sh): fetched once when a commit is missing
      if [ -n "$p" ]; then
        land_shape_contains "$repo" "$mc" "$p"; rc=$?
        [ "$rc" -le 1 ] || { GP="unknown $LS_ERR"; return; }
      fi
      [ "$rc" -eq 0 ] || { if [ "$which" = base ]; then landed=""; else staged=""; fi; }
    done
  done <<EOF
$1
EOF
  if [ -n "$landed" ]; then GP=landed; elif [ -n "$staged" ]; then GP=staged; else GP=none; fi
}

# --- the executor's verbs (provision, sync, push, open-prs) --------------------

fail() { printf 'error=%s\n' "$1"; exit 1; }

# on_branch <dir> — the repo at <dir> has the issue branch checked out.
on_branch() { [ "$(git -C "$1" branch --show-current 2>/dev/null)" = "$OPT_BRANCH" ]; }

members_of() { printf '%s\n' "$1" | awk -F'\t' '$4 == "member"'; }   # members_of <repo_set>

# own_base <member> — the member's own base (list's base column), whatever the story rule says.
own_base() { s_list | awk -F'\t' -v r="$1" 'NR > 1 && $1 == r { print $5; exit }'; }

# story_into_member <member> <story-branch> — push the story's branch to the member's origin, cut from the
# member's own base: no checkout moves.
story_into_member() {
  local own; own=$(own_base "$1")
  git -C "$ROOT/$1" fetch -q origin "$own" 2>"$ERRF" || fail "$1: can't fetch origin/$own: $(awk 'NF{print; exit}' "$ERRF")"
  git -C "$ROOT/$1" push -q origin "refs/remotes/origin/$own:refs/heads/$2" 2>"$ERRF" \
    || fail "$1: can't push the story's branch $2: $(awk 'NF{print; exit}' "$ERRF")"
}

v_provision() {

  local set mem repo slug base role on pinned="" provisioned="" name a
  need_branch
  set=$(repo_set) || { printf '%s\n' "$set"; exit 2; }
  mem=$(members_of "$set")
  if [ -z "$mem" ]; then printf 'provisioned=\npinned=\n'; exit 0; fi
  on_branch "$ROOT" || fail "run provision from the issue worktree, on $OPT_BRANCH (the root is on '$(git -C "$ROOT" branch --show-current 2>/dev/null)')"
  OPT_ADD=$(printf '%s' "$OPT_ADD" | tr ',' ' ')
  for a in $OPT_ADD; do
    printf '%s\n' "$mem" | awk -F'\t' -v p="$a" '$1 == p { f = 1 } END { exit !f }' \
      || fail "--add $a: not a member (JST_MEMBERS lists the members)"
  done
  git -C "$ROOT" submodule update -q --init --recursive 2>"$ERRF" || fail "submodule update failed: $(awk 'NF{print; exit}' "$ERRF")"
  while IFS=$'\t' read -r repo slug base role; do
    [ -n "$repo" ] || continue
    if case " $OPT_ADD " in *" $repo "*) true ;; *) false ;; esac \
       && ! git -C "$ROOT/$repo" ls-remote --exit-code --heads origin "$OPT_BRANCH" >/dev/null 2>&1; then
      if [ -n "$STORY_BASE" ] && ! git -C "$ROOT/$repo" ls-remote --exit-code --heads origin "$base" >/dev/null 2>&1; then
        story_into_member "$repo" "$base"   # the story grows into this member: its branch, from the member's own base
      fi
      git -C "$ROOT/$repo" fetch -q origin "$base" 2>"$ERRF" || fail "$repo: can't fetch origin/$base: $(awk 'NF{print; exit}' "$ERRF")"
      git -C "$ROOT/$repo" switch -q -c "$OPT_BRANCH" "origin/$base" 2>"$ERRF" || fail "$repo: can't create $OPT_BRANCH: $(awk 'NF{print; exit}' "$ERRF")"
      git -C "$ROOT/$repo" push -q -u origin "$OPT_BRANCH" 2>"$ERRF" || fail "$repo: created $OPT_BRANCH, but the push failed: $(awk 'NF{print; exit}' "$ERRF")"
    fi
    if git -C "$ROOT/$repo" ls-remote --exit-code --heads origin "$OPT_BRANCH" >/dev/null 2>&1; then
      if ! on_branch "$ROOT/$repo"; then
        git -C "$ROOT/$repo" fetch -q origin "$OPT_BRANCH" 2>/dev/null
        if git -C "$ROOT/$repo" rev-parse -q --verify "refs/heads/$OPT_BRANCH" >/dev/null; then
          git -C "$ROOT/$repo" switch -q "$OPT_BRANCH" 2>"$ERRF"
        else
          git -C "$ROOT/$repo" switch -q -c "$OPT_BRANCH" --track "origin/$OPT_BRANCH" 2>"$ERRF"
        fi || fail "$repo: can't switch to $OPT_BRANCH: $(awk 'NF{print; exit}' "$ERRF")"
      fi
      git -C "$ROOT/$repo" config "branch.$OPT_BRANCH.parentbranch" "$base"
      git -C "$ROOT/$repo" submodule update -q --init --recursive 2>/dev/null
      provisioned="${provisioned:+$provisioned }$repo"
    else
      pinned="${pinned:+$pinned }$repo"
    fi
  done <<EOF
$mem
EOF
  git -C "$ROOT" config push.recurseSubmodules check
  printf 'provisioned=%s\npinned=%s\n' "$provisioned" "$pinned"
  exit 0
}

v_sync() {
  local set mem repo slug base role synced="" files
  need_branch
  set=$(repo_set) || { printf '%s\n' "$set"; exit 2; }
  mem=$(members_of "$set")
  while IFS=$'\t' read -r repo slug base role; do
    [ -n "$repo" ] || continue
    on_branch "$ROOT/$repo" || continue
    git -C "$ROOT/$repo" fetch -q origin "$base" 2>"$ERRF" || fail "$repo: can't fetch origin/$base: $(awk 'NF{print; exit}' "$ERRF")"
    if ! git -C "$ROOT/$repo" merge -q --no-edit "origin/$base" >/dev/null 2>"$ERRF"; then
      files=$(git -C "$ROOT/$repo" diff --name-only --diff-filter=U | paste -sd' ' -)
      printf 'conflict=%s\nfiles=%s\nsynced=%s\n' "$repo" "${files:-$(awk 'NF{print; exit}' "$ERRF")}" "$synced"
      exit 1
    fi
    synced="${synced:+$synced }$repo"
  done <<EOF
$mem
EOF
  printf 'synced=%s\n' "$synced"
  exit 0
}

# needs_push <dir> — the issue branch there has commits its upstream lacks, or no upstream.
needs_push() {
  local n
  n=$(git -C "$1" rev-list --count '@{u}..HEAD' 2>/dev/null) || return 0
  [ "${n:-0}" -gt 0 ]
}

v_push() {
  local set mem repo slug base role pushed=""
  need_branch
  set=$(repo_set) || { printf '%s\n' "$set"; exit 2; }
  mem=$(members_of "$set")
  while IFS=$'\t' read -r repo slug base role; do   # members first: the root may point at their commits
    [ -n "$repo" ] || continue
    on_branch "$ROOT/$repo" && needs_push "$ROOT/$repo" || continue
    git -C "$ROOT/$repo" push -q -u origin "$OPT_BRANCH" 2>"$ERRF" || fail "$repo: push failed: $(awk 'NF{print; exit}' "$ERRF")"
    pushed="${pushed:+$pushed }$repo"
  done <<EOF
$mem
EOF
  on_branch "$ROOT" || fail "the root isn't on $OPT_BRANCH"
  # A single repo always pushes, as the executor always did; with members, only when it has work.
  if [ -z "$mem" ] || needs_push "$ROOT"; then
    git -C "$ROOT" -c push.recurseSubmodules=check push -q -u origin "$OPT_BRANCH" 2>"$ERRF" \
      || fail "root: push failed: $(awk 'NF{print; exit}' "$ERRF")"
    pushed="${pushed:+$pushed }."
  fi
  printf 'pushed=%s\n' "$pushed"
  exit 0
}

PRSET_OPEN='<!-- jst:pr-set -->'; PRSET_CLOSE='<!-- /jst:pr-set -->'

# with_set <body-file> <section> — the body without any old PR-set section, then the new one.
with_set() {
  awk -v o="$PRSET_OPEN" -v c="$PRSET_CLOSE" '$0 == o { skip = 1 } !skip { print } $0 == c { skip = 0 }' "$1" \
    | sed -e :a -e '/^\n*$/{$d;N;ba' -e '}'
  printf '\n%s\n%s\n%s\n' "$PRSET_OPEN" "$2" "$PRSET_CLOSE"
}

v_open_prs() {
  local set mem repo slug base role prsout rc eff ahead url targets="" rows="" key section part="" root_row
  need_branch
  [ -n "$OPT_TITLE" ] || die_usage "open-prs needs --title"
  [ -f "$OPT_BODY" ] || die_usage "open-prs needs --body-file <an existing file>"
  set=$(repo_set) || { printf '%s\n' "$set"; exit 2; }
  mem=$(members_of "$set")
  key=$(printf '%s' "${OPT_BRANCH#*/}" | grep -oE '^[A-Za-z][A-Za-z0-9]*-[0-9]+' || true)
  prsout=$(v_prs); rc=$?
  [ "$rc" -eq 0 ] || fail "PRs unknown (prs exit $rc) — nothing opened"
  if [ -z "$mem" ]; then
    targets=$(printf '%s\n' "$set" | awk -F'\t' '$4 == "root"')
  else
    while IFS=$'\t' read -r repo slug base role; do
      [ -n "$repo" ] || continue
      # A member takes part as gate counts it: commits ahead of its base (it
      # gets a PR), or any PR already on the branch (merged ones land later).
      [ "$(git -C "$ROOT/$repo" rev-parse --show-toplevel 2>/dev/null)" = "$ROOT/$repo" ] || continue
      git -C "$ROOT/$repo" fetch -q origin "$base" 2>/dev/null
      ahead=$(git -C "$ROOT/$repo" rev-list --count "origin/$base..refs/heads/$OPT_BRANCH" 2>/dev/null || echo 0)
      if [ "${ahead:-0}" -gt 0 ]; then
        part=1; targets="$targets$repo	$slug	$base	$role
"
      elif printf '%s\n' "$prsout" | awk -F'\t' -v r="$repo" 'NR > 1 && $1 == r && $4 != "none" { f = 1 } END { exit !f }'; then
        part=1
      fi
    done <<EOF
$mem
EOF
    # The root's own commits get their own PR too, into --base (JSW-88): it is
    # part of the set, reviewed with it, and merges last, after the lander has
    # put the members' pointers on its branch. No member taking part
    # (workspace-only, or members in scope that stayed empty): the root's PR
    # is the only one, as a single repo's.
    root_row=$(printf '%s\n' "$set" | awk -F'\t' '$4 == "root"')
    if [ -z "$part" ]; then targets=$root_row
    else
      git -C "$ROOT" fetch -q origin "$ROOT_BASE" 2>/dev/null
      ahead=$(git -C "$ROOT" rev-list --count "origin/$ROOT_BASE..refs/heads/$OPT_BRANCH" 2>/dev/null || echo 0)
      if [ "${ahead:-0}" -gt 0 ] || printf '%s\n' "$prsout" | awk -F'\t' 'NR > 1 && $1 == "." && $4 == "OPEN" { f = 1 } END { exit !f }'; then
        targets="$targets$root_row
"
      fi
    fi
  fi
  printf 'repo\tslug\tpr\taction\turl\n'
  while IFS=$'\t' read -r repo slug base role; do
    [ -n "$repo" ] || continue
    eff=$(effective "$(printf '%s\n' "$prsout" | awk -F'\t' -v r="$repo" 'NR > 1 && $1 == r && $4 != "none"')" "$base")
    case "$eff" in
      stop*) fail "${eff#stop }" ;;
      OPEN*) url=$(printf '%s\n' "$prsout" | awk -F'\t' -v r="$repo" -v n="${eff#OPEN }" 'NR > 1 && $1 == r && $3 == n { print $6 }')
             printf '%s\t%s\t%s\texists\t%s\n' "$repo" "$slug" "${eff#OPEN }" "$url" ;;
      *)     url=$($TMOUT_CMD bash "$GH_SH" pr create -R "$slug" --base "$base" --head "$OPT_BRANCH" --title "$OPT_TITLE" \
                   --body-file "$OPT_BODY" 2>"$ERRF" | tail -1)
             [ -n "$url" ] || fail "$slug: gh pr create failed: $(awk 'NF{print; exit}' "$ERRF")"
             printf '%s\t%s\t%s\tcreated\t%s\n' "$repo" "$slug" "${url##*/}" "$url" ;;
    esac
  done <<EOF
$targets
EOF
  [ -n "$mem" ] && [ -n "$part" ] || exit 0   # a set of one has no PR-set section
  # Every open PR of the set lists the whole set, so a reviewer on any one sees the rest.
  prsout=$(v_prs) || exit 0
  section="**PR set** for $key (kept current by jira-sdlc):"$'\n'$(printf '%s\n' "$prsout" \
    | awk -F'\t' 'NR > 1 && $3 != "-" { print "- " $2 "#" $3 " — " $4 }')
  printf '%s\n' "$prsout" | awk -F'\t' 'NR > 1 && $4 == "OPEN" { print $2 "\t" $3 }' | while IFS=$'\t' read -r slug n; do
    $TMOUT_CMD bash "$GH_SH" pr view "$n" -R "$slug" --json body --jq .body > "$ERRF.cur" 2>/dev/null || continue
    with_set "$ERRF.cur" "$section" > "$ERRF.new"
    cmp -s "$ERRF.cur" "$ERRF.new" || $TMOUT_CMD bash "$GH_SH" pr edit "$n" -R "$slug" --body-file "$ERRF.new" >/dev/null 2>&1
  done
  rm -f "$ERRF.cur" "$ERRF.new"
  exit 0
}

# --- remove-check ---------------------------------------------------------------

# own_branches <dir> — the branches removing this worktree would lose: every
# one when no other worktree shares <dir>'s git dir (a member checked out only
# here), else just the one checked out (the root's branches live on in the main
# checkout, so an unrelated branch's commits are no reason to keep this one).
# 1 when a git read fails, its reason in ERRF: no list, never "no branches" (JSW-105).
own_branches() {
  local out what
  what="git worktree list"; out=$(git -C "$1" worktree list --porcelain 2>"$ERRF") || { ob_fail "$what"; return 1; }
  if [ "$(printf '%s\n' "$out" | grep -c '^worktree ')" -gt 1 ]; then
    what="git branch"; out=$(git -C "$1" branch --show-current 2>"$ERRF") || { ob_fail "$what"; return 1; }
  else
    what="git for-each-ref"; out=$(git -C "$1" for-each-ref --format='%(refname:short)' refs/heads 2>"$ERRF") || { ob_fail "$what"; return 1; }
  fi
  [ -z "$out" ] || printf '%s\n' "$out"
}
ob_fail() { local r; r=$(awk 'NF{print; exit}' "$ERRF"); printf '%s failed: %s\n' "$1" "$r" > "$ERRF"; }

# unpushed_ok <dir> <slug> — exit 0 when every commit on no remote is covered by a merged PR's head (printing the ok
# row's detail), 1 when one isn't (printing the reason), 2 when it can't tell (the reason): a git read that fails is
# can't tell, never "nothing unpushed" (JSW-105).
unpushed_ok() {
  local dir="$1" slug="$2" b bs tip heads h covered cur out rc any=""
  git -C "$dir" rev-parse -q --verify HEAD >/dev/null 2>"$ERRF"; rc=$?
  case "$rc" in
    0) ;;
    1) echo "clean, everything pushed"; return 0 ;;   # no commit yet
    *) echo "git rev-parse can't read HEAD: $(awk 'NF{print; exit}' "$ERRF")"; return 2 ;;
  esac
  cur=$(git -C "$dir" branch --show-current 2>"$ERRF") || { echo "git branch failed: $(awk 'NF{print; exit}' "$ERRF")"; return 2; }
  if [ -z "$cur" ]; then
    out=$(git -C "$dir" log HEAD --not --remotes --branches --format=%h -1 2>"$ERRF") \
      || { echo "git log failed: $(awk 'NF{print; exit}' "$ERRF")"; return 2; }
    [ -z "$out" ] || { echo "a detached HEAD holds commits on no branch and no remote"; return 1; }
  fi
  bs=$(own_branches "$dir") || { awk 'NF{print; exit}' "$ERRF"; return 2; }
  for b in $bs; do
    out=$(git -C "$dir" log "$b" --not --remotes --format=%h 2>"$ERRF") \
      || { echo "git log failed: $(awk 'NF{print; exit}' "$ERRF")"; return 2; }
    [ -n "$out" ] || continue
    [ "$slug" != - ] || { echo "$b has commits on no remote, and origin isn't GitHub, so merged PRs can't be checked"; return 2; }
    tip=$(git -C "$dir" rev-parse -q --verify "$b^{commit}" 2>"$ERRF") && [ -n "$tip" ] \
      || { echo "git rev-parse can't read $b: $(awk 'NF{print; exit}' "$ERRF")"; return 2; }
    heads=$($TMOUT_CMD bash "$GH_SH" pr list -R "$slug" --head "$b" --state merged --json headRefOid --jq '.[].headRefOid' 2>"$ERRF") \
      || { echo "$b: merged PRs unknown: $(awk 'NF{print; exit}' "$ERRF")"; return 2; }
    covered=""
    for h in $heads; do
      [ "$h" = "$tip" ] && { covered=1; break; }
      git -C "$dir" merge-base --is-ancestor "$tip" "$h" 2>"$ERRF"; rc=$?
      case "$rc" in
        0) covered=1; break ;;
        1) ;;
        *) # a head this clone hasn't (its branch deleted, never fetched) covers nothing provable; else git failed
           git -C "$dir" rev-parse -q --verify "$h^{commit}" >/dev/null 2>/dev/null; [ $? -eq 1 ] \
             || { echo "$b: git merge-base can't tell whether ${h:0:12} contains it"; return 2; } ;;
      esac
    done
    [ -n "$covered" ] || { echo "$b has commits on no remote ($(printf '%s\n' "$out" | wc -l | tr -d ' ')), and no merged PR covers them"; return 1; }
    any=1
  done
  if [ -n "$any" ]; then echo "commits on no remote are the head of a merged PR"; else echo "clean, everything pushed"; fi
  return 0
}

v_remove_check() {
  local set repo slug base role dir st why rc res safe=yes top flags
  set=$(repo_set) || { printf '%s\n' "$set"; exit 2; }
  printf 'repo\tresult\tdetail\n'
  while IFS=$'\t' read -r repo slug base role; do
    [ -n "$repo" ] || continue
    dir="$ROOT"; [ "$repo" = . ] || dir="$ROOT/$repo"
    if [ "$repo" != . ]; then   # a member not checked out here holds no work here; a read that fails is unknown
      [ -e "$dir/.git" ] || { printf '%s\tok\tnot checked out here\n' "$repo"; continue; }
      if ! top=$(git -C "$dir" rev-parse --show-toplevel 2>"$ERRF"); then
        printf '%s\tunknown\tgit can'"'"'t read its checkout: %s\n' "$repo" "$(awk 'NF{print; exit}' "$ERRF")"; safe=no; continue
      fi
      [ "$top" = "$dir" ] || { printf '%s\tok\tnot checked out here\n' "$repo"; continue; }
    fi
    # The root's gitlink drift isn't work: moving gitlinks is landing's job.
    flags=""; [ "$repo" = . ] && flags="--ignore-submodules=all"
    # shellcheck disable=SC2086  # $flags: one flag or none
    if ! st=$(git -C "$dir" status --porcelain $flags 2>"$ERRF"); then
      printf '%s\tunknown\tgit status failed: %s\n' "$repo" "$(awk 'NF{print; exit}' "$ERRF")"; safe=no; continue
    fi
    if [ -n "$st" ]; then
      printf '%s\tdirty\t%s uncommitted or untracked path(s)\n' "$repo" "$(printf '%s\n' "$st" | wc -l | tr -d ' ')"; safe=no; continue
    fi
    why=$(unpushed_ok "$dir" "$slug"); rc=$?
    case "$rc" in
      0) res=ok ;;
      1) res=unpushed; safe=no ;;
      *) res=unknown; safe=no ;;
    esac
    printf '%s\t%s\t%s\n' "$repo" "$res" "$why"
  done <<EOF
$set
EOF
  printf 'safe=%s\n' "$safe"
  [ "$safe" = yes ]; exit $?
}

# --- stories: plan and cut (JSW-72) --------------------------------------------------
# A story is a Jira Story; its features are its Sub-tasks; "B depends on A" is a "Blocks" link,
# A blocks B. Jira is read through jira.sh with --role (it has no default credential); PRs with the
# one rule for reading them (pr_rows: --head, every state, an empty answer asked twice).
# An issue's story is its parent only when the issue is a sub-task (STORY_OF_JQ, jira-api-reference.md
# §10): a Story, Task or Bug under an Epic has the epic as its parent, its epic, never its story (JSW-75).

JIRA_SH="$SC_DIR/jira.sh"
VERDICT_JQ='[.fields.comment.comments[]? | [.body.content[0].content[]?.text // empty] | join("")
             | sub("^[#*_ ]+"; "") | select(startswith("APPROVED — ") or startswith("CHANGES REQUESTED — "))]
            | last // "" | if startswith("APPROVED") then "approved" elif . == "" then "-" else "changes" end'
STORY_OF_JQ='if .fields.issuetype.subtask == true then .fields.parent.key // empty else empty end'

jira_read() {   # jira_read <args…> — jira.sh as --role; its stderr's first line in $ERRF on failure
  bash "$JIRA_SH" --role "$OPT_ROLE" "$@" 2>"$ERRF"
}

# slugify <text> — jira-api-reference §12: lowercase, spaces → hyphens, punctuation stripped.
slugify() {
  printf '%s' "$1" | tr '[:upper:]' '[:lower:]' | sed -E 's/[^a-z0-9 -]+//g; s/[ -]+/-/g; s/^-//; s/-$//'
}

# origin_branch <heads> <KEY> — the issue's branch among ls-remote's heads; empty when none, "several" when ambiguous.
origin_branch() {
  local m
  m=$(printf '%s\n' "$1" | awk -F'\t' -v k="$2" '{ b = $2; sub("^refs/heads/", "", b) }
       b ~ ("^(feature|hotfix)/" k "-") || b == "feature/" k || b == "hotfix/" k { print b }')
  case "$(printf '%s' "$m" | grep -c .)" in 0) ;; 1) printf '%s' "$m" ;; *) printf 'several' ;; esac
}

# repo_effective <repo> <slug> <branch> <base> — effective()'s word for one repo's PRs from <branch>,
# with the repo and slug columns prs prints; "unknown <reason>" when gh failed.
repo_effective() {
  local rows
  rows=$(pr_rows "$2" "$3") || { echo "unknown $2: $(awk 'NF{print; exit}' "$ERRF")"; return; }
  effective "$(printf '%s\n' "$rows" | awk -F'\t' -v r="$1" -v s="$2" 'NF { print r "\t" s "\t" $0 }')" "$4"
}

# set_unknown <repo_set's output> — the unknown line when the repo set can't be read again (s_list's git reads: .gitmodules,
# a member's checkout), returned 1: whatever it printed, its caller's answer is unknown, never "no PRs" (JSW-105).
set_unknown() { printf 'unknown\tthe repos can'"'"'t be read: %s\n' "$(printf '%s\n' "$1" | sed -n 's/^error=//p' | head -1)"; return 1; }

# feature_prs <branch> <story-branch> <verdict> — "<state>\t<reason>" for a feature with a branch, from
# its PRs into the story's branch in every repo of the set. 1 (an unknown line) when the set can't be read.
feature_prs() {
  local set repo slug base role eff root=none rn="" rs="" open="" merged="" what
  set=$(repo_set) || { set_unknown "$set"; return 1; }
  while IFS=$'\t' read -r repo slug base role; do
    [ -n "$repo" ] || continue
    [ "$slug" != - ] || { printf 'unknown\t%s: origin is not a github.com remote\n' "$repo"; return; }
    eff=$(repo_effective "$repo" "$slug" "$1" "$2")
    case "$eff" in
      unknown*) printf 'unknown\t%s\n' "${eff#unknown }"; return ;;
      stop*)    printf 'in-progress\t%s\n' "${eff#stop }"; return ;;
    esac
    if [ "$role" = root ]; then root=${eff%% *}; rn=${eff#* }; rs=$slug; continue; fi
    case "$eff" in
      OPEN*)   open="${open:+$open, }$slug#${eff#OPEN }" ;;
      MERGED*) merged="${merged:+$merged, }$slug#${eff#MERGED }" ;;
    esac
  done <<EOF
$set
EOF
  if [ "$root" = MERGED ]; then
    printf 'merged\t%s merged into %s\n' "${merged:+$merged, }$rs#$rn" "$2"; return
  fi
  if [ -z "$open" ] && [ -n "$merged" ]; then
    if [ "$root" = OPEN ]; then printf 'approved\tmember PRs merged (%s); the landing PR %s#%s into %s is open\n' "$merged" "$rs" "$rn" "$2"
    else printf 'approved\tmember PRs merged (%s); land them into %s (repos.sh land)\n' "$merged" "$2"; fi
    return
  fi
  if [ -n "$open" ]; then what="$open open"
  elif [ "$root" = OPEN ]; then what="$rs#$rn open"
  else printf 'in-progress\t%s, no PR yet\n' "$1"; return; fi
  case "$3" in
    approved) printf 'approved\t%s; the last verdict APPROVED\n' "$what" ;;
    changes)  printf 'in-review\t%s; the last verdict CHANGES REQUESTED\n' "$what" ;;
    *)        printf 'in-review\t%s\n' "$what" ;;
  esac
}

# story_prs <story-branch> — "<word>\t<reason>" for the story's own PRs into its base: none, open
# (some PR, none merged in the root), merged (the root's), unknown; 1 (an unknown line) when the set can't be read.
story_prs() {
  local set repo slug base role eff seen="" rbase
  rbase=$(git -C "$ROOT" config "branch.$1.parentbranch" 2>"$ERRF")   # git's 1: unset, the default base; else unknown (JSW-105)
  case $? in 0|1) ;; *) printf 'unknown	git can'"'"'t read branch.%s.parentbranch: %s\n' "$1" "$(awk 'NF{print; exit}' "$ERRF")"; return ;; esac
  rbase=${rbase:-$BASE_BRANCH}
  set=$(repo_set) || { set_unknown "$set"; return 1; }
  while IFS=$'\t' read -r repo slug base role; do
    [ -n "$repo" ] || continue
    [ "$role" = root ] && base=$rbase
    # a member's base (.gitmodules) that can't be read, or `branch = .`: its PRs can't be judged against it
    [ "$base" != error ] || { printf 'unknown\t%s: its base can'"'"'t be read from .gitmodules\n' "$repo"; return; }
    [ "$slug" != - ] || { printf 'unknown\t%s: origin is not a github.com remote\n' "$repo"; return; }
    eff=$(repo_effective "$repo" "$slug" "$1" "$base")
    case "$eff" in
      unknown*) printf 'unknown\t%s\n' "${eff#unknown }"; return ;;
      none) ;;
      stop*) seen="${seen:+$seen; }${eff#stop }" ;;
      MERGED*) [ "$role" = root ] && { printf 'merged\t%s#%s merged into %s\n' "$slug" "${eff#MERGED }" "$base"; return; }
               seen="${seen:+$seen; }$slug#${eff#MERGED } merged" ;;
      OPEN*) seen="${seen:+$seen; }$slug#${eff#OPEN } open" ;;
    esac
  done <<EOF
$set
EOF
  if [ -n "$seen" ]; then printf 'open\t%s\n' "$seen"; else printf 'none\t-\n'; fi
}

# topo <keys> <edges> — the keys in dependency order (Kahn), ties by issue number; a cycle's keys
# last, each line "<key>\t<in a cycle: yes|no>". <edges>: "blocker blocked" lines.
topo() {
  awk -v keys="$1" '
    function num(k) { sub(/^.*-/, "", k); return k + 0 }
    BEGIN { n = split(keys, K, " "); for (i = 1; i <= n; i++) { indeg[K[i]] = 0; left[K[i]] = 1 } }
    NF == 2 && ($1 in indeg) && ($2 in indeg) && !(($1 SUBSEP $2) in e) { e[$1, $2] = 1; indeg[$2]++ }
    END {
      while (1) {
        best = ""; for (k in left) if (indeg[k] == 0 && (best == "" || num(k) < num(best))) best = k
        if (best == "") break
        print best "\tno"; delete left[best]
        for (k in left) if ((best SUBSEP k) in e) indeg[k]--
      }
      m = 0; for (k in left) R[++m] = k
      for (i = 1; i <= m; i++) for (j = i + 1; j <= m; j++) if (num(R[j]) < num(R[i])) { t = R[i]; R[i] = R[j]; R[j] = t }
      for (i = 1; i <= m; i++) print R[i] "\tyes"
    }' <<EOF
$2
EOF
}

# plan_compute — STORY's plan into PLAN_OUT (the lines plan prints) and PLAN_RC (0, or 4 when a line is
# unknown); a refusal sets PLAN_ERR and PLAN_RC 1 (not a story) or 4 (Jira can't read it).
PLAN_OUT="" PLAN_RC=0 PLAN_ERR="" PLAN_SB=""
plan_compute() {
  local story="$1" js parent feats f fj blockers verdict edges="" keys="" heads sb order line k cyc
  local state reason unmerged n=0 m=0 sp
  declare -A FBL FVD FST FRS
  js=$(jira_read issue view "$story" --fields summary,issuetype,parent,subtasks) \
    || { PLAN_ERR="Jira can't read $story: $(awk 'NF{print; exit}' "$ERRF")"; PLAN_RC=4; return; }
  parent=$(printf '%s' "$js" | jq -r "$STORY_OF_JQ")
  [ -z "$parent" ] || { PLAN_ERR="$story is a feature of $parent — plan the story: repos.sh plan $parent"; PLAN_RC=1; return; }
  feats=$(printf '%s' "$js" | jq -r '.fields.subtasks[]?.key')
  for f in $feats; do
    keys="${keys:+$keys }$f"
    if ! fj=$(jira_read issue view "$f" --fields status,issuelinks,comment); then
      FST[$f]=unknown; FRS[$f]="Jira can't read it: $(awk 'NF{print; exit}' "$ERRF")"; continue
    fi
    blockers=$(printf '%s' "$fj" | jq -r '[.fields.issuelinks[]? | select(.type.name == "Blocks") | .inwardIssue.key // empty] | join(" ")')
    FBL[$f]=$blockers; FVD[$f]=$(printf '%s' "$fj" | jq -r "$VERDICT_JQ")
    for k in $blockers; do edges="$edges$k $f
"; done
  done
  heads=$($TMOUT_CMD git -C "$ROOT" ls-remote --heads origin 2>"$ERRF") \
    || { PLAN_ERR="can't read the branches on origin: $(awk 'NF{print; exit}' "$ERRF")"; PLAN_RC=4; return; }
  sb=$(origin_branch "$heads" "$story")
  [ "$sb" != several ] || { PLAN_ERR="$story has several branches on origin — keep one"; PLAN_RC=1; return; }
  PLAN_SB=$sb
  order=$(topo "$keys" "$edges")
  # States from PRs first: a blocker's state decides its dependents'.
  while IFS=$'\t' read -r f cyc; do
    [ -n "$f" ] && [ -z "${FST[$f]:-}" ] || continue
    k=$(origin_branch "$heads" "$f")
    if [ "$k" = several ]; then FST[$f]=unknown; FRS[$f]="several branches on origin"; continue; fi
    [ -n "$k" ] || continue
    if [ -z "$sb" ]; then FST[$f]=in-progress; FRS[$f]="$k, but the story has no branch on origin"; continue; fi
    line=$(feature_prs "$k" "$sb" "${FVD[$f]:--}") || line="unknown	${line#unknown	}"   # failed: unknown, whatever it said
    FST[$f]=${line%%	*}; FRS[$f]=${line#*	}
  done <<EOF
$order
EOF
  PLAN_OUT="story=$story
branch=${sb:--}
"
  while IFS=$'\t' read -r f cyc; do
    [ -n "$f" ] || continue
    n=$((n + 1))
    if [ -z "${FST[$f]:-}" ]; then
      unmerged=""
      for k in ${FBL[$f]:-}; do
        case " $keys " in *" $k "*) [ "${FST[$k]:-}" = merged ] || unmerged="${unmerged:+$unmerged }$k" ;; esac
      done
      if [ -n "$unmerged" ]; then
        FST[$f]=blocked; FRS[$f]="by $unmerged"
        [ "$cyc" = yes ] && FRS[$f]="${FRS[$f]} — a cycle: remove one of its links"
      else
        FST[$f]=ready; FRS[$f]="no branch yet: repos.sh cut $f"
      fi
    fi
    [ "${FST[$f]}" = merged ] && m=$((m + 1))
    [ "${FST[$f]}" = unknown ] && PLAN_RC=4
    PLAN_OUT="$PLAN_OUT$f ${FST[$f]} ${FRS[$f]}
"
  done <<EOF
$order
EOF
  if [ -z "$sb" ]; then
    state=collecting; reason="no branch on origin yet: repos.sh cut $story"
  else
    sp=$(story_prs "$sb") || sp="unknown	${sp#unknown	}"   # failed: unknown, whatever it said
    case "${sp%%	*}" in
      unknown) state=unknown; reason=${sp#*	}; PLAN_RC=4 ;;
      merged)  state=merged; reason=${sp#*	} ;;
      *)
        if [ "$n" -eq 0 ]; then state=collecting; reason="no features yet"
        elif [ "$m" -lt "$n" ]; then state=collecting; reason="$m of $n features merged"
        elif [ "${sp%%	*}" = open ]; then state=landing; reason=${sp#*	}
        else state=qa; reason="every feature merged; no PR into its base yet: QA the story in its worktree (repos.sh cut $story)"; fi ;;
    esac
  fi
  PLAN_OUT="$PLAN_OUT$story $state $reason
"
}

v_plan() {
  local set
  set=$(repo_set) || { printf '%s\n' "$set"; exit 2; }
  plan_compute "$OPT_KEY"
  [ -z "$PLAN_ERR" ] || { printf 'error=%s\n' "$PLAN_ERR"; exit "$PLAN_RC"; }
  printf '%s' "$PLAN_OUT"
  exit "$PLAN_RC"
}

# cut_worktree <branch> <KEY> — the worktree holding <branch>, added at <WORKTREES_DIR>/worktree-<KEY> when none does.
cut_worktree() {
  local wt dir
  wt=$(git -C "$ROOT" worktree list --porcelain | awk -v b="refs/heads/$1" '/^worktree / { w = substr($0, 10) } $0 == "branch " b { print w; exit }')
  if [ -n "$wt" ]; then printf '%s' "$wt"; return; fi
  dir=$(cfg WORKTREES_DIR || true)
  case "$dir" in /*) ;; *) fail "WORKTREES_DIR is unset or not an absolute path (.jst/jira-sdlc-tools.env) — nowhere to add the worktree" ;; esac
  [ -d "$dir" ] || fail "WORKTREES_DIR ($dir) doesn't exist — create it, then cut again"
  git -C "$ROOT" worktree add -q "$dir/worktree-$2" "$1" 2>"$ERRF" || fail "git worktree add failed: $(awk 'NF{print; exit}' "$ERRF")"
  printf '%s' "$dir/worktree-$2"
}

# cut_provision <worktree> [<members>] — repos.sh provision there (with --add); prints its provisioned= value.
cut_provision() {
  local out
  # A fresh worktree has no .jst/ when the project keeps it untracked: provide it as the executor's first step does.
  out=$(cd "$1" && bash "$SC_DIR/ensure_local_env.sh" 2>&1) || fail "ensure_local_env in $1: $(printf '%s\n' "$out" | awk 'NF{print; exit}')"
  out=$(cd "$1" && bash "$SC_DIR/repos.sh" provision ${2:+--add "$2"} 2>&1) || fail "provision in $1: $(printf '%s\n' "$out" | sed -n 's/^error=//p' | head -1)"
  printf '%s\n' "$out" | sed -n 's/^provisioned=//p'
}

# member_has <member> <branch> — the member's origin has <branch>, read without a checkout.
member_has() {
  local name url
  name=$(submodules | awk -F'\t' -v p="$1" '$2 == p { print $1; exit }')
  url=$(git config -f "$ROOT/.gitmodules" --get "submodule.$name.url" 2>/dev/null || true)
  url=$(resolve_url "$(git -C "$ROOT" config --get remote.origin.url 2>/dev/null)" "$url")

  $TMOUT_CMD git ls-remote --exit-code --heads "$url" "$2" >/dev/null 2>&1
}

v_cut() {
  local js summary parent set mem repo slug base role line state reason b sb heads wt members="" added="" a fbase
  set=$(repo_set) || { printf '%s\n' "$set"; exit 2; }
  js=$(jira_read issue view "$OPT_KEY" --fields summary,issuetype,parent) || { printf 'error=Jira can'"'"'t read %s: %s\n' "$OPT_KEY" "$(awk 'NF{print; exit}' "$ERRF")"; exit 4; }
  summary=$(printf '%s' "$js" | jq -r '.fields.summary // ""')
  parent=$(printf '%s' "$js" | jq -r "$STORY_OF_JQ")

  mem=$(members_of "$set")
  if [ -n "$parent" ]; then   # a feature
    [ -z "$OPT_ADD" ] || die_usage "--add is for a story's branch: a feature takes its story's members (provision --add grows them)"
    plan_compute "$parent"
    [ -z "$PLAN_ERR" ] || fail "$PLAN_ERR"
    sb=$PLAN_SB
    [ -n "$sb" ] || fail "the story $parent has no branch on origin yet — repos.sh cut $parent cuts it"
    line=$(printf '%s' "$PLAN_OUT" | awk -v k="$OPT_KEY" '$1 == k { sub(/^[^ ]+ /, ""); print; exit }')
    state=${line%% *}; reason=${line#* }
    case "$state" in
      blocked) fail "$OPT_KEY is blocked $reason — cut it once they merge" ;;
      merged)  fail "$OPT_KEY is merged into $sb — nothing to cut" ;;
      unknown) fail "plan can't read $OPT_KEY: $reason" ;;
      "")      fail "$OPT_KEY isn't a feature of $parent in Jira" ;;
    esac
    heads=$($TMOUT_CMD git -C "$ROOT" ls-remote --heads origin 2>"$ERRF") || fail "can't read the branches on origin: $(awk 'NF{print; exit}' "$ERRF")"
    b=$(origin_branch "$heads" "$OPT_KEY")
    if [ -z "$b" ]; then
      b="${sb%%/*}/$OPT_KEY-$(slugify "$summary")"
      git -C "$ROOT" fetch -q origin "+refs/heads/$sb:refs/remotes/origin/$sb" 2>"$ERRF" || fail "can't fetch origin/$sb: $(awk 'NF{print; exit}' "$ERRF")"
      git -C "$ROOT" rev-parse -q --verify "refs/heads/$b" >/dev/null || git -C "$ROOT" branch -q --no-track "$b" "refs/remotes/origin/$sb" 2>"$ERRF" \
        || fail "can't create $b: $(awk 'NF{print; exit}' "$ERRF")"
      git -C "$ROOT" push -q -u origin "$b" 2>"$ERRF" || fail "created $b, but the push failed: $(awk 'NF{print; exit}' "$ERRF")"
    elif ! git -C "$ROOT" rev-parse -q --verify "refs/heads/$b" >/dev/null; then
      git -C "$ROOT" fetch -q origin "+refs/heads/$b:refs/remotes/origin/$b" 2>/dev/null
      git -C "$ROOT" branch -q --track "$b" "refs/remotes/origin/$b" 2>"$ERRF" || fail "can't create $b: $(awk 'NF{print; exit}' "$ERRF")"
    fi
    git -C "$ROOT" config "branch.$b.parentbranch" "$sb"
    while IFS=$'\t' read -r repo slug base role; do
      [ -n "$repo" ] || continue
      member_has "$repo" "$sb" && members="${members:+$members }$repo"
    done <<EOF
$mem
EOF
    wt=$(cut_worktree "$b" "$OPT_KEY")
    [ -z "$mem" ] || members=$(cut_provision "$wt" "$members")
    printf 'cut=%s\nbranch=%s\nbase=%s\nworktree=%s\nmembers=%s\n' "$OPT_KEY" "$b" "$sb" "$wt" "$members"
    exit 0
  fi
  # a story
  heads=$($TMOUT_CMD git -C "$ROOT" ls-remote --heads origin 2>"$ERRF") || fail "can't read the branches on origin: $(awk 'NF{print; exit}' "$ERRF")"
  sb=$(origin_branch "$heads" "$OPT_KEY")
  [ "$sb" != several ] || fail "$OPT_KEY has several branches on origin — keep one"
  if [ -z "$sb" ]; then
    fbase=${OPT_BASE:-$BASE_BRANCH}
    [ -n "$fbase" ] || fail "no base: DEFAULT_BASE_BRANCH is unset — pass --base <b>"
    OPT_ADD=$(printf '%s' "$OPT_ADD" | tr ',' ' ')
    for a in $OPT_ADD; do
      printf '%s\n' "$mem" | awk -F'\t' -v p="$a" '$1 == p { f = 1 } END { exit !f }' || fail "--add $a: not a member (JST_MEMBERS lists the members)"
      [ "$(git -C "$ROOT/$a" rev-parse --show-toplevel 2>/dev/null)" = "$ROOT/$a" ] || fail "--add $a: not checked out here — cut the story from the main checkout"
    done
    sb="feature/$OPT_KEY-$(slugify "$summary")"
    git -C "$ROOT" fetch -q origin "+refs/heads/$fbase:refs/remotes/origin/$fbase" 2>"$ERRF" || fail "can't fetch origin/$fbase: $(awk 'NF{print; exit}' "$ERRF")"
    git -C "$ROOT" rev-parse -q --verify "refs/heads/$sb" >/dev/null || git -C "$ROOT" branch -q --no-track "$sb" "refs/remotes/origin/$fbase" 2>"$ERRF" \
      || fail "can't create $sb: $(awk 'NF{print; exit}' "$ERRF")"
    git -C "$ROOT" push -q -u origin "$sb" 2>"$ERRF" || fail "created $sb, but the push failed: $(awk 'NF{print; exit}' "$ERRF")"
    git -C "$ROOT" config "branch.$sb.parentbranch" "$fbase"
    for a in $OPT_ADD; do story_into_member "$a" "$sb"; added="${added:+$added }$a"; done
    printf 'cut=%s\nbranch=%s\nbase=%s\nworktree=\nmembers=%s\n' "$OPT_KEY" "$sb" "$fbase" "$added"
    exit 0
  fi
  [ -z "$OPT_ADD" ] || fail "$OPT_KEY already has its branch ($sb) — a feature's executor grows the story into a member (provision --add)"
  plan_compute "$OPT_KEY"
  [ -z "$PLAN_ERR" ] || fail "$PLAN_ERR"
  line=$(printf '%s' "$PLAN_OUT" | awk -v k="$OPT_KEY" '$1 == k { sub(/^[^ ]+ /, ""); print }' | tail -1)
  state=${line%% *}; reason=${line#* }
  case "$state" in
    qa|landing) ;;
    merged) fail "$OPT_KEY is merged — nothing to cut" ;;
    unknown) fail "plan can't read $OPT_KEY: $reason" ;;
    *) fail "$OPT_KEY is $state ($reason) — its worktree comes once every feature has merged" ;;
  esac
  if ! git -C "$ROOT" rev-parse -q --verify "refs/heads/$sb" >/dev/null; then
    git -C "$ROOT" fetch -q origin "+refs/heads/$sb:refs/remotes/origin/$sb" 2>/dev/null
    git -C "$ROOT" branch -q --track "$sb" "refs/remotes/origin/$sb" 2>"$ERRF" || fail "can't create $sb: $(awk 'NF{print; exit}' "$ERRF")"
  fi
  fbase=$(git -C "$ROOT" config "branch.$sb.parentbranch" 2>/dev/null || true)
  [ -n "$fbase" ] || { fbase=$BASE_BRANCH; git -C "$ROOT" config "branch.$sb.parentbranch" "$fbase"; }
  wt=$(cut_worktree "$sb" "$OPT_KEY")
  [ -z "$mem" ] || members=$(cut_provision "$wt" "")
  printf 'cut=%s\nbranch=%s\nbase=%s\nworktree=%s\nmembers=%s\n' "$OPT_KEY" "$sb" "$fbase" "$wt" "$members"
  exit 0
}

# --- the story machine (stories-spec.md): next, story, advance, lease ---------------------------------
. "$SC_DIR/machine/collect.sh"
. "$SC_DIR/machine/lock.sh"
. "$SC_DIR/machine/land.sh"
. "$SC_DIR/machine/refresh.sh"
. "$SC_DIR/machine/act.sh"
. "$SC_DIR/machine/qa.sh"
. "$SC_DIR/machine/merge.sh"

"s_${VERB//-/_}"
