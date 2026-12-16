---
slug: /submodules/how-the-skills-work
sidebar_position: 3
sidebar_label: How the skills work
---

# How the skills work with member repos

Each skill keeps its usual steps. What changes is that "the repo" becomes **the repo set**: the workspace (`.`) plus
its members. A single-repo project is a set of one, so the same steps cover both. Everything that depends on the
layout goes through `repos.sh`, and the skills act on its output ([reference](./repos-sh.md)).

## The assigner

Run from the workspace's main checkout, as always.

1. **The healthcheck** shows `repo_strategy` and one `member_repo[…]` row per member. A FAIL there stops the run.
2. **Investigation** covers the members' code, under their folders, and the interfaces between them, which the
   project's docs list. **Repos are not pieces:** a change that has to land in one repo before another is still one
   issue.
3. **Scope (step 5D):** it decides which members the issue changes, and includes a member when unsure. An empty issue
   branch costs nothing; a missing one costs the executor a `provision --add` mid-run. For a story, the members any
   of its features changes. A hotfix's in-scope members are each cut from their own production branch (JSW-149).
4. **Branches:** the issue branch is created in the workspace, as always, and the worktree added. Then, in that
   worktree, `repos.sh provision` always runs, because `git worktree add` leaves every member folder empty and the
   executor's healthcheck fails on an unchecked-out member. It checks out every member at its recorded commit. With
   members in scope, `--add "<members>"` also cuts each one's issue branch from that member's base, pushes it, and puts
   the worktree's copy of the member on it. A workspace-only issue gets plain `provision`. A story instead gets its
   branch through `repos.sh cut <STORY> --add "<members>"` (pushed to each member's origin, no checkout), and
   `repos.sh advance <STORY>` cuts each ready feature its branch and worktree, provisioned with the story's members.
   The main checkout's members never move.
5. **The report** lists each member's branch and the likely merge order.

## The executor

Run from the issue's worktree, with no arguments, as always.

1. **`repos.sh provision`**, before the project's hook: every member whose issue branch exists on its origin is put
   on that branch, with its `parentbranch` recorded *inside the worktree's copy of the member*. The rest stay
   *pinned* at the commit the workspace records. The hook receives the members in `JST_MEMBERS`. On a story's feature,
   each member's base is the story's branch, so the refresh merges it and the PRs target it.

2. **Bring current:** `repos.sh refresh --at R3` merges a feature's story branch into it, members first, in plumbing
   (a single issue or a story is refreshed at gates, so R3 skips it); then the workspace and each member catch up
   with origin (`git merge --ff-only`). A conflict stops the run, naming the repo and files.

3. **Implement:** a member's files change in its folder. A pinned member isn't part of the issue yet:
   `repos.sh provision --add <path>` brings it in (scope growth), and the report says so.

4. **Test** each repo it changed, with that repo's own documented commands.

5. **Commit** in each member it changed. It **never stages a member's folder in the workspace**: that records a move
   of the member's pointer, and moving pointers is landing's job.

6. **`repos.sh push`:** the members first, the workspace last, under the push-order guard.

7. **PRs:** `repos.sh prs` finds what's already open in every repo; a fix summary goes to each open PR (`-R <slug>`);
   then `repos.sh open-prs`, every time, opens the missing ones. There's one PR per member with commits, and one for
   the workspace when it has commits of its own: it is part of the set, reviewed with it, and merges **last**, once the
   lander has put the members' pointers on it (it is the issue's landing PR). A **workspace-only** issue, where no
   member takes part (no commits ahead of its base, no PR), has the workspace's PR alone, as a single repo does, and
   there's nothing to land. Every PR's body ends with a **PR set** section
   listing the whole set, refreshed whenever the set changes. The body the executor writes says which repo merges
   first, and why.

8. **In Review** once every repo it committed in has a PR.

## The reviewer

Run from the issue's worktree, as always.

1. **`repos.sh next`**, the story machine, gives the issue's state across the whole PR set, every repo. The
   statuscheck `current_pr` row is not used: it sees the workspace only.

   | `state` | The reviewer |
   | -- | -- |
   | `ready`, `in-progress` | Reports the executor's turn (no PR yet, changes requested and no head moved since, or CI red on an approval) and exits; a fix pushed in any one repo of the set reads `in-review` |
   | `in-review`, `approved` | Reviews each open PR (step 3), the workspace's own included |
   | `merging`, `landing` | Reports that merging is yours and landing the lander's, not the reviewer's, and exits (step 5) |
   | `conflict` | Reports the conflict (`reason=`) and exits: the issue is paused |
   | `merged` | Reports the issue complete |
   | `stopped`, `unknown` | Relays the reason and asks, never treating it as "no PR" ([stop reasons](./troubleshooting.md#when-a-run-stops)) |

2. **Each member PR** is reviewed on its own, with `-R <slug>` on every `gh pr` command, and gets its own report
   comment; the verdict is the set's record (step 4).

3. **Dimension 7, consistency across the set:** an interface one PR changes (an API field, a CLI flag, an event
   name) is matched on the other side, and no repo the change needs is missing. The reviewer decides the **merge
   order**, what's depended on merging first, and states it.

4. **Outcomes:**

   - every PR approved → **R-MEMBERS-APPROVED**, which tells you the order to merge them in; the verdict is recorded
     as the `jsw/review` commit status on each head (`repos.sh record review`)
   - any rejected → **M-SOME-BLOCKED**, and the issue goes back to In Progress
   - no Done offer: Done is yours, once the set has landed

5. **Landing is never the reviewer's** (JSW-87, JSW-88). After the member PRs merge, **the lander**
   (`repos.sh land <KEY>`, [the lander](./repos-sh.md#the-lander)) moves each member's pointer to the commit its PR merged as,
   in one commit on the workspace's issue branch (no checkout), posts `jsw/land` on it, and opens the **landing PR**
   (the workspace's own PR, when it has one). That commit needs no review: `repos.sh land --check` proves it by its
   rule. The web app's landing queue runs the lander as part of the one merge decision (member PRs, the lander, the
   landing PR last); headless, `user.sh merge <KEY>` does the same, and `repos.sh advance <KEY>` runs the lander
   once the member PRs have merged.

6. **Never sources secrets** to run a project's tests; it reports what it couldn't run instead.

## What you do

1. **Merge the member PRs** in the order the reviewer gives (any merge method), or let the web app's landing queue
   merge the set (headless: `user.sh merge <KEY>`, which also does steps 2 and 3).
2. **Land:** the landing queue runs the lander; by hand, `repos.sh land <KEY> --role reviewer` (or `repos.sh advance <KEY>`) from any checkout of the project.
3. **Merge the landing PR**, last, once its checks are green. The issue is done: moving it to Done is yours.
4. **Remove the worktree** when you're finished with it: run `repos.sh remove-check` inside it, then
   `git worktree remove --force` (git refuses without `--force` when a worktree holds submodules). A squash-merged
   branch reads `safe`.

## A hotfix with members, end to end

A hotfix (JSW-149) runs the same skills with each repo's production branch as its base: the workspace's, and each
member's own (its `stack.d/stack.conf`'s `BASE_BRANCH` and `PRODUCTION_BRANCH`, so a member's may be called `live` while the workspace's is
`main`). A dry run on a scratch workspace, with local bare repos for its origins and the plugin's fakes of GitHub and
Jira, goes like this; `scripts/check-repos.sh` (section 7b) and `scripts/check-machine.sh` (section 5b,
`CHECK_MACHINE_ONLY=5b`) run exactly these steps and check what each prints:

1. **The workspace:** members `app` (production `main`) and `server` (production `live`), each production branch at
   what was released, then sprint work pushed on each member's `development`, so a wrong base shows.
2. **The assigner's cut** (its 5C, 6A): `hotfix/<KEY>-<slug>` in the workspace from `origin/main`, its `parentbranch`
   `main`; in the worktree, `repos.sh provision --add "app server"` prints `provisioned=app server`, each member's hotfix
   branch cut from its own production (`app` at `main`'s tip, `server` at `live`'s, neither with the sprint work), and
   its `parentbranch` that production.
3. **The executor:** a commit in each member, `repos.sh push` (`pushed=app server`), then `repos.sh open-prs`: `app`'s PR
   into `main`, `server`'s into `live`; a root `--base development` is refused (`error=… is a hotfix: …`), nothing
   opened. `repos.sh prs` and `repos.sh sync` read each member's production too.
4. **The machine:** with both PRs approved, `repos.sh next <KEY>` reads `approved`, `base=main`, each row on its own
   production; a second PR into a member's `development` stops it (`several-open`).
5. **The lander:** both PRs merged, `next` reads `landing`; `repos.sh land <KEY>` makes one commit on the workspace's
   hotfix branch, on `main`'s tip, moving only the two pointers to the PRs' merge commits, and opens its landing PR into
   `main`. `repos.sh land --check --commit <sha> --base main` proves it (`check=lander`); without `--base main` the
   same commit is refused, its pins being production's.
6. **The landing PR** merged: `next` reads `merged` with `notice=<KEY> ready-for-done`; the workspace's `main` records
   each member's merge commit, `development` none of them. Each member's release workflow tags its merge commit, the
   workspace's tags the landing, and each back-merges production into `development` (the workspace's keeping
   `development`'s own pins).
