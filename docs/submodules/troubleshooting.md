---
slug: /submodules/troubleshooting
sidebar_position: 6
sidebar_label: Troubleshooting
---

# Troubleshooting

## Healthcheck rows

| Row | Reading | Fix |
| -- | -- | -- |
| `repo_strategy` | FAIL `stack.d/stack.conf's MEMBERS lists 'x', which isn't a top-level submodule` (also: no `.gitmodules`, or no valid `stack.d/stack.conf`) | Fix `MEMBERS` in `stack.d/stack.conf` (or run `/stack:survey`): paths as `git submodule status` prints them |
| `repo_strategy` | INFO `single (N submodule(s) present, none in MEMBERS: …)` | Nothing, if they're vendored. Otherwise list the members ([Setup](./setup.md)) |
| `member_repo[<path>]` | FAIL `not checked out` | `git submodule update --init <path>` in the workspace |
| `member_repo[<path>]` | FAIL `the PAT authenticates but 404s on <slug>` | Add the repo to the PAT's repository access (Contents and Pull requests, read/write) |
| `member_repo[<path>]` | FAIL `base branch '<b>' isn't on <slug>` | Push the base to that repo, or correct `BASE_BRANCH` in `<path>/stack.d/stack.conf` |
| `member_repo[<path>]` | FAIL `no <path>/stack.d/stack.conf` (or a key missing or malformed) | Run `/stack:survey` in the workspace: it writes the member's own `stack.conf` (its base and production branch) on `stack/survey` in the member and moves the pointer; deliver the branches (members first: jira-sdlc's `repos.sh deliver`, or the Stack tab). Or run it in the member alone, merge it into the member's base and move the workspace's pointer |
| `member_repo[<path>]` | WARN `no '<production>' branch there` | Only matters for a hotfix that touches the member: push its production branch (the one its `stack.d/stack.conf` names), or keep the member out of the hotfix |
| `working_tree` | WARN `N uncommitted change(s)` in an issue worktree | Usually the members: on their issue branches they differ from the workspace's gitlinks, which is normal until landing |

## When a run stops

The story machine (`repos.sh next`) reads `state=stopped` (exit 5) for a case no rule covers, with `code=` saying
which and `reason=` the details; a skill relays them and asks. What each asks of you:

| `code=` | It means | Do |
| -- | -- | -- |
| `commits-no-pr` | A repo's branch has work but no PR, so no review can see it | Re-run the executor (it opens the PR), or open it by hand |
| `closed-pr` | A PR of the set was closed without merging | Decide: reopen it, or take the change out (a story's feature: take it out of the story in Jira) |
| `off-base` | A PR points at the wrong base | Retarget it on GitHub |
| `several-open` | Duplicate open PRs in one repo | Close the extra one |
| `half-merged` | Part of the set merged and a head moved since, or the root's PR merged before its members | Decide what the merged part means; nothing reaches the base without a landing PR |
| `merged-not-in-base` | A PR merged, but its merge commit isn't on the base's tip (the base was deleted or force-pushed) | Restore the base, or decide the change is gone |
| `record-invalid` | A `jsw/review` or `jsw/land` status that doesn't hold (a look-alike, a lander commit whose pointers aren't its PRs') | Review again, or land again |
| `refresh-broke-gates` | A kept approval no longer verifies over its refresh | Review again |
| `reopened-after-merge` | A PR reopened after its set merged | Close it; follow-up work is a new issue |
| `done-not-merged` | Done in Jira, nothing of the set merged, nothing open | Move it back, or take the feature out of its story |

`state=unknown` (exit 4) is a read that couldn't complete (a `gh` or Jira failure, a fetch, a member not checked
out): never read as "no PR" or "no conflict". Re-run; `repos.sh provision` for a member that isn't checked out, and
check `gh_auth`.

A story's cuts refuse with `error=`:

| `error=` says | It means | Do |
| -- | -- | -- |
| `<KEY> is blocked by <keys> — cut it once they merge` | A story's feature depends on features not yet merged into the story's branch | Wait; `repos.sh advance <STORY>` cuts it when they land (`repos.sh story <STORY>` shows the order) |
| `the story <KEY> has no branch on origin yet` | The story was never cut, or its branch was deleted | `repos.sh cut <STORY> --role <r> [--add <members>]` from the main checkout |
| `<STORY> is collecting (…) — its worktree comes once every feature has merged` | The story's own worktree was asked for early | Run the features; `repos.sh story <STORY>` says what's open |

A feature whose `reason=` (in `repos.sh story`) names a cycle depends on itself through other features: remove the
edge that's wrong, `jira.sh issue link remove <B> --blocked-by <A>`.

### When an issue is paused: `state=conflict`

`reason=` names the repo and files: `conflicts with origin/development in app: README.md`; `from=` the state it came
from. Nothing after it runs (no review, no landing, no Merge) until the branch merges clean. To resolve it by hand: in
the issue's worktree, merge the base in the repo it names (`git -C app merge origin/development`, after a fetch),
resolve, commit, and push. The machine reads the branch off origin, so the pause lifts at its next read once the push
is there.

**Member pointers aren't a pause.** When the only conflicted paths are member pointers that one side fast-forwards
(two landing PRs both moved `app`, P16), GitHub shows the later landing PR as CONFLICTING, but `conflicts` reads
`gitlink` and the machine reads `landing`: the lander re-lands it (`repos.sh land <KEY>` merges the base in, each
pointer the commit that contains both). A pointer whose two commits diverged (neither contains the other) is a real
`conflict`, in the root.

**The root's own PR open beside the member PRs** is normal since JSW-88: it is part of the set and merges last, after
the lander has put the pointers on it. Don't close it: a closed root PR reads `closed-pr`.

Other stops: the lander answers `result=refused` (exit 1) with its `reason=` (the landing lock held by another
landing, a push or a PR that failed), `result=unknown` (exit 4) on a read that wasn't complete; nothing is written
then. `provision`/`sync`/`push` stop with `error=` or `conflict=`. Each names the repo and the cause; nothing is
changed or retried behind your back.

## Gotchas found while building it

- **Each project's PAT travels with its own `gh` calls.** `gh.sh` passes the project's `GITHUB_PAT_TOKEN` to each
  command, and nothing logs `gh` in, so skills running at the same time in different projects can't pick up each
  other's token (JST-331; before it, statuscheck's machine-wide login made them race).
- **Running a skill from inside a member is fine.** Every script resolves the workspace as the project root, so
  `.jst/` and the credentials are found there, never inside the member.
- **Don't `git submodule update` by hand in an issue worktree.** It puts every member back on the workspace's gitlink,
  off its issue branch. Run `repos.sh provision`.
- **A worktree's members have no venv, `node_modules` or git-ignored env files.** Give the project a
  `.jst/bootstrap.sh` ([Setup](./setup.md#6-recommended-a-bootstrap-hook)). Without one, the executor improvises, for
  example by copying a member's `.env.local` or starting its Docker stack.
- **Removing a worktree:** `git worktree remove` refuses when submodules are inside. Run `repos.sh remove-check` in
  it first, then `git worktree remove --force`. A squash-merged branch reads `ok`; `unpushed` means real work would be
  lost.
- **The issue went to Done after the first member merge.** A merge → Done automation is reacting to member repos.
  Scope it to the workspace ([Setup](./setup.md#5-scope-merge--done-automation-to-the-workspace)).
