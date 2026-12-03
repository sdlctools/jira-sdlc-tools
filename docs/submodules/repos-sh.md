---
slug: /submodules/repos-sh
sidebar_position: 5
sidebar_label: repos.sh reference
---

# `repos.sh` reference

`plugins/jira-sdlc/skills/_shared/scripts/posix/repos.sh`, and its Windows twin `win/repos.ps1`, with the same
arguments, output and exit codes. It's the only script the skills call for repo work. Run it from anywhere inside the
project: it resolves the project root itself, including from inside a member. It takes no credentials of its own: its
`gh` calls go through `gh.sh`, which runs each one with the project's `GITHUB_PAT_TOKEN` and logs nothing in (JST-331).

```text
bash repos.sh <verb> [--branch <b>] [--state all|open] [--base <b>] [--check]
                     [--add <paths>] [--title <t>] [--body-file <f>] [--against <branch>…]
bash repos.sh plan|cut <KEY> --role <role> [--add <paths>] [--base <b>]
bash repos.sh next|story|advance <KEY> --role <role>
bash repos.sh refresh [<KEY>] --role <role> [--at R1|R2|R3|R4|R5|R6]
bash repos.sh lease take|clear|show [--holder <h>]
```

`--branch` defaults to the root's current branch. `--base` is the root PR's expected base, defaulting to
`DEFAULT_BASE_BRANCH`. A member's base is its own: its `.gitmodules` `branch`, else `DEFAULT_BASE_BRANCH` — except
for a story's feature (JSW-72): when `--base` names an issue branch (`feature/<KEY>-…`, a story's), or there is no
`--base` and the root's `branch.<branch>.parentbranch` names one (a feature's worktree, as `cut` leaves it), that
branch is the base of **every** repo in the set, since a story's branch has the same name in the workspace and each
member it touches. So a feature's member PRs target the story's branch, and `gate`, `sync` and `open-prs` need
nothing else to work on it (`land` reads the base from the story machine).

## Verbs

| Verb | Prints | Exit |
| -- | -- | -- |
| `strategy` | `strategy=single\|submodules`, `root=`, `members=`, `pinned=` (key=value) | 0; 2 + `error=` if `JST_MEMBERS` is invalid |
| `list` | TSV `repo role initialized slug base branch dirty ahead`, root first. Local only, no network | 0; 2 + `error=` |
| `prs` | TSV `repo slug pr state base url`: one row per PR, `none` for a repo without one, `error` for one that couldn't be read. `--state open` keeps only OPEN | 0; 4 if any row is `error` |
| `gate` | `phase=`, `reason=`, `root=`, `members=`, then the `prs` table. With `conflict`, a `sensitive=` line after `members=`; with a `stop` that couldn't read the state, `unknown=prs` or `unknown=conflicts` | 0 for every phase (a `stop` is a decision) |
| `conflicts [--against <branch>…]` | TSV `repo against result files sensitive recipe`: per repo, the branch's dry-run merge with its base, then with each `--against` branch ([below](#conflicts)). Only git runs, no GitHub API | 0; 4 if any row is `error` |
| `resolutions` | TSV `repo commit by files`: the conflict-resolving merges on `origin/<branch>` that its base lacks, newest first ([below](#resolutions)) | 0; 4 if any row is `error` |
| `since --repo <repo> --commit <sha>` | `verdict=`, `reason=`, then TSV `commit kind`: does an approval at `<sha>` still cover `origin/<branch>` in `<repo>` ([below](#since)) | 0; 4 with `verdict=error` |
| `land <KEY> --role <r>` | the lander ([below](#the-lander)): `result=` (`landed`, `nothing`, `refused`, `unknown`), `key=`, `branch=`, `commit=`, `members=`, `pr=`, `record=` (landed), `reason=` ([the contract](https://github.com/sdlctools/jira-sdlc-tools/blob/main/plugins/jira-sdlc/skills/_shared/contracts/repos-land.txt)). POSIX only | 0 landed or nothing; 1 refused; 4 unknown |
| `land --check --commit <sha> [--base <b>]` | is `<sha>` a lander commit, by the rule: `commit=`, `record=` (its `jsw/land` status: `landed`, `invalid`, `none`), `covers=` (what a review must cover; `base` when nothing of the root's own), TSV `repo gitlink pr result`, then `check=` | 0 a lander commit; 1 not; 4 unknown |
| `provision` | `provisioned=` (members now on the issue branch), `pinned=`. Checks out every member first, so it is what makes a fresh worktree's empty member folders usable, even with nothing in scope | 0; 1 + `error=` |
| `provision --add <paths>` | Same, after creating and pushing the issue branch in each listed member, from `origin/<base>` (space- or comma-separated; every path must be a member) | 0; 1 + `error=` |
| `sync` | `synced=`; or `conflict=`, `files=` with the merge left for the user | 0; 1 on conflict |
| `push` | `pushed=` (members first, `.` = the root, last) | 0; 1 + `error=` |
| `open-prs` | TSV `repo slug pr action url`, `action` = `created` or `exists` | 0; 1 + `error=` |
| `remove-check` | TSV `repo result detail` (`ok`, `dirty`, `unpushed`, `unknown`), then `safe=yes\|no` | 0 safe; 1 not |
| `plan <STORY> --role <r>` | `story=`, `branch=`, then `<KEY> <state> <reason>` per feature in dependency order, then the story's own line ([below](#plan-and-cut)) | 0; 1 + `error=` for a feature's key; 4 when a line is `unknown` (or `error=` when Jira can't read the story) |
| `cut <KEY> --role <r> [--add <paths>]` | `cut=`, `branch=`, `base=`, `worktree=`, `members=` — a ready feature's branch and worktree, a story's branch, or the story's worktree once every feature merged ([below](#plan-and-cut)) | 0; 1 + `error=` when refused |

| `next <KEY> --role <r>` | the story machine (JSW-86): one issue's state and next action as key=value fields, then TSV `repo slug pr state base head review ci` ([the contract](https://github.com/sdlctools/jira-sdlc-tools/blob/main/plugins/jira-sdlc/skills/_shared/contracts/repos-next.txt)). POSIX only | 0; 3 blocked; 5 stopped; 4 unknown; 1 + `error=` |
| `story <STORY> --role <r>` | a story, its waits (`waiting=`), open findings (`finding=`), then TSV `key kind state action who code by reason` ([the contract](https://github.com/sdlctools/jira-sdlc-tools/blob/main/plugins/jira-sdlc/skills/_shared/contracts/repos-story.txt)) | 0; 4 unknown; 1 + `error=` |
| `advance <KEY> --role <r>` | `did=` per action taken under the story's lock (`refs/jsw/lock/<STORY>` on origin), `remains=` per action left, `state=` | 0; 4 unknown (nothing written); 1 + `error=` (locked, or refused) |
| `refresh [<KEY>] --role <r> [--at R1…R6]` | merges the branch's parent into it (JSW-89, the spec's §7, §8): a feature's story branch, else development; members first, each from the commit its parent's workspace records for it; in plumbing, each push leased on the tip it read; a branch with nothing of its own moved, never merged; the verdict re-posted on the new head (`… · kept over a clean refresh of <sha12>`, an approval or changes requested). `result=` (refreshed, current, conflict, refresh-feature, waits, skipped, held), `refreshed=<repo> <old12> <new12>`, `kept=<repo>#<pr> <sha12> <state>`, `feature=` (a story's refresh feature, created once: the machine records it in `refs/jsw/created/<STORY>` and the next search reconciles it), `files=` and `sensitive=` (a conflict: nothing pushed anywhere), `reason=`. `advance` runs it at R1, R2, R4, `land` at R5, the executor's step 2 at R3. POSIX only | 0; 1 + `error=` (`held`: a run's lease, or refused); 4 unknown |
| `lease take\|clear\|show [--holder <h>]` | a run's lease on the worktree it works in (`jsw-lease` in the worktree's git dir); `advance` never acts in a leased one | 0; 1 + `error=` when another run holds it |
| `record review approved\|changes-requested [<KEY>] --role <r>` | the reviewer's verdict as the `jsw/review` commit status on every open PR head of the set, each the HEAD checked out in this worktree (JSW-87, [the contract](https://github.com/sdlctools/jira-sdlc-tools/blob/main/plugins/jira-sdlc/skills/_shared/contracts/record-review.txt)): `recorded=<repo>#<pr> <sha12> <state> <createdAt>` per status, then `record=<description>`; the run named from `JSW_RUN` (the web app's) or `CLAUDE_CODE_SESSION_ID`. The lock's release keeps what it posted (`refs/jsw/posted/<STORY>`), so a read that doesn't show it yet is `unknown`. POSIX only | 0; 4 unknown (nothing posted); 1 + `error=` (refused, or a post failed) |
Usage errors print to stderr only, and exit 2.

### `gate` phases

| `phase` | When |
| -- | -- |
| `none` | No PR on the branch in any repo |
| `review` | A leaf PR is OPEN: the root's in a single repo, a member's otherwise (the root's own PR may be open beside them: it merges last) |
| `land` | Every member PR is MERGED and their pointers are neither on the root's base nor on its branch: the lander's turn. Also when another landing moved a pointer the root's PR moves too (a `gitlink` conflict): the lander re-lands it |
| `review-landing` | Every member PR is MERGED, their pointers on the root PR's branch, the root's PR OPEN: merge it, last |
| `conflict` | It would be `review`, `land` or `review-landing`, but the branch conflicts with its base in the root, or in a member whose PR is open: the issue is paused, since each of those starts a review or a merge. `reason=` names each repo and its files: `conflicts with origin/development in app: core/landing.py` |
| `merged` | In a single repo, the issue's PR is MERGED; with members, every member PR is MERGED, their pointers are on the root's base, and no root PR is open |
| `stop` | Anything else; `reason=` says what ([Troubleshooting](./troubleshooting.md#when-a-run-stops)) |

`root=` is the root's PR state (`none`, `open`, `merged`). `members=` is `n/a` (no members), `none`, `open`, `merged`
or `mixed`. (The old `--multistep` flag is gone: a story's feature is gated like any issue, against the story's
branch.)

`conflict` comes from the same dry run as `conflicts`, against the base only. It never replaces `none`, `merged` or
`stop`. Two results are not a pause: `gitlink` (the lander fixes it), and a conflict between two open issue branches,
since neither base has moved yet (the gate takes no `--against`; that warning is the `conflicts` verb's). A check that
can't be read (a failed fetch, a member not checked out) is `stop`, because unknown is not none, and it says so with
`unknown=conflicts` (`unknown=prs` when `gh` failed), so a caller that last read `conflict` keeps it rather than
reading the pause as lifted. A git older than 2.38 can't dry-run a merge at all: the phase then stands, and `reason=`
ends `(conflicts not checked: …)`.

With `conflict`, `sensitive=` lists the base rows' `sensitive` files as `<repo>:<path>` (space-separated, empty when
none): those always go to a human, whatever a grant says.

### `conflicts`

Each row is one dry-run merge, `git merge-tree --write-tree` of `origin/<branch>` with `origin/<base>` (or with
`origin/<against>`), after one `ls-remote` and one fetch per repo. Nothing in a worktree or an index moves, and the
branch is read off origin, so unpushed work doesn't count. Needs git 2.38 or later.

| `result` | Means |
| -- | -- |
| `clean` | Merges clean. Against the base, the branch also contains it already |
| `behind` | Against the base only: merges clean, but the branch lacks it |
| `conflict` | Real conflicts; `files` names them |
| `gitlink` | The only conflicted paths are member pointers, and in each one side's commit contains the other's: git fast-forwards the submodule, but GitHub, which doesn't look inside submodules, calls it a conflict |
| `error` | It couldn't be read; `files` is the reason: git too old, a fetch failure, a branch missing from the root's origin, a member not checked out. Never `clean` |

Two more columns mark the conflicted files (`-` when none), the plugin's reading so a caller keeps no list of its own:

| Column | Means |
| -- | -- |
| `sensitive` | The files a human resolves, grant or not: `.jst/`, `stack`, `stack.d/`, `.github/workflows/` and migrations |
| `recipe` | `<recipe>:<path>` for the files a mechanical recipe resolves, never also sensitive: `gitlink` (a member pointer one side's commit contains) and `migration-number` (a numbered migration this branch added shares its number with one the other side added in the same folder since the merge base, at the same path or under another name: renumber this branch's onto the other's leaf). Two names merge clean in git, so the row lists both files and reads `conflict` though git saw none |

A member whose origin has no `--branch` takes no part, and gets no rows; likewise a member whose origin lacks an
`--against` branch (that other issue doesn't touch it). `--against` may be repeated, or list several branches, space-
or comma-separated. The web app runs it for every live issue worktree of a project, each against the others.

### `resolutions`

Each row is a merge on `origin/<branch>` that its base lacks and whose parents, merged again, conflict: a merge that
resolved a conflict. `by` is `agent` when its message carries a `Conflict-Resolved:` trailer (the executor's resolve
mode), else `hand`; `files` is what it resolved; newest first. The reviewer's resolution review keys on it: a merge
the PR's last approval didn't contain is code no review saw. `git show --remerge-diff <commit>` shows the resolution.
A repo that can't be read is an `error` row (`by` = `error`, its reason in `files`) and exit 4.

### `since`

The reviewer's step 3a: its latest verdict on a PR is an approval, of the commit `--commit`, and the PR's head may have
moved since. Each commit on `origin/<branch>` since `<sha>` that the base lacks, oldest first, has a `kind`:
`resolution` (a merge whose parents, merged again, conflict: a `resolutions` row), `base-merge` (only base commits
merged in, and its tree is git's clean merge), `merge` (another branch, an octopus, or a clean merge carrying edits of
its own) or `commit`. `verdict=approved` when nothing or only base merges came since; `resolution-review` when the
rest are resolutions (the resolution review reads only those); `full` on any `merge` or `commit`, and when the branch
doesn't contain `<sha>` at all (a rebase, a force push). `--repo` is `.` for the root.

### The lander

`repos.sh land <KEY> --role <r>` (JSW-88, stories-spec.md §13) acts only when `next` reads `landing`: every member PR of
the set merged, their pointers not on the root's base nor on its branch yet. In plumbing (a scratch index, no worktree,
no checkout), it writes one commit on the root's issue branch moving each pointer to its PR's merge commit, pushes it
with a lease on the tip it read, posts `jsw/land` on it, and opens the landing PR (the root's own PR when it has one:
it merges last). Two landings that move the same member pointer conflict on GitHub, though `git merge` fast-forwards
the pointer: when the root's branch is behind its base that way, the commit merges the base in and keeps, for each
pointer, the commit that contains both sides; a landing PR the other landing overtook is re-landed the same way. When
the root's PR merged before its members, it refuses (`next` reads `stopped half-merged`): nothing reaches the base without a landing PR and its checks. A refused push reads everything again
and lands again (three rounds). One landing at a time per project (`refs/jsw/lock/landing`). `advance` runs it too, so
a crash between the member merges and the pointers is finished by the next `advance`.

`land --check --commit <sha>` is its rule: the commit's subject is `<KEY>: land …`; with one parent it changes nothing
but member pointers, with two (the branch, then its base) nothing that differs from their merge but member pointers;
each pointer it moves goes forward, to the merge commit of a PR of `<KEY>` merged into that member's base for the set
(the story's branch for a feature, else the member's own base) and still on it (or, merging the base in, to the base's
own pointer); a second parent must be on the base, merging the two may conflict on member pointers only, and no
pointer may stay behind the second parent's (a merge keeping an old pointer would roll another landing back). These
are checked against the commit's own parents, which is what the lander had when it wrote it. That is why a lander commit needs no review, and why a landing PR whose head is one is
covered by the review of the commit under it (`covers=`). A hand-made pointer commit (`./stack land`'s) is refused.
Each pointer's PR is the one the commit's body names (`(<member>#<n>, merged)`, the lander's line), read by number:
GitHub answers that consistently the moment the PR merges, while its commit-to-PR index (`commits/<sha>/pulls`) fills a
minute or more later, and the landing queue checks seconds after the merge (JSW-102). A commit naming no PR falls back
on that index, whose empty answer is `check=unknown` (exit 4: read again), never `not-lander`: only a complete read
says no.

### `plan` and `cut`

A story (JSW-72) is a Jira `Story` whose features are its `Subtask`s, ordered by `Blocks` links ("B depends on A": A
blocks B). The process is in [`skills/_shared/stories.md`](https://github.com/kantorv/jira-sdlc-tools/blob/main/plugins/jira-sdlc/skills/_shared/stories.md);
these two verbs are its machinery, and need `--role` because they read Jira (through `jira.sh`, which has no default
credential).

`plan` is the one place readiness is computed. Per feature: its "Blocks" links to the story's other features (links
to issues outside the story are no edges), its branch among the root's origin heads, its PRs from that branch in every
repo (the one rule for reading PRs, expected base the story's branch) and the reviewer's last verdict in its Jira
comments. A feature is `blocked` (by the unmerged features it depends on; a cycle says so), `ready`, `in-progress`,
`in-review`, `approved`, `merged` (its root PR, the landing PR with members) or `unknown`; the story `collecting`,
`qa`, `landing`, `merged` or `unknown`. Lines come in dependency order, ties by issue number.

`cut` brings a node to what `plan` says is due, from the main checkout or any worktree, never moving the checkout it
runs in: a ready (or in-progress) feature gets its branch from the latest `origin/<story branch>` (pushed), its
`parentbranch`, its worktree `<WORKTREES_DIR>/worktree-<KEY>` and `provision --add` with the members the story's branch
is on; a story with no branch gets one from `origin/<--base or DEFAULT_BASE_BRANCH>`, and with `--add` in those members
too, pushed to each one's origin from its own base without a checkout; a story in `qa` or `landing` gets its worktree.
It refuses a blocked or merged feature, a story still collecting, and `--add` anywhere but a new story's branch.

`provision --add` on a feature grows the story into a member that lacks its branch: it pushes the story's branch there
from the member's own base first, then cuts the feature's from it.

## Which repos a verb touches

- **single** (no `JST_MEMBERS`): the root only. `provision` and `sync` do nothing; `push` always pushes; `open-prs`
  opens the root's PR into `--base`, with no PR-set section; `land` has nothing to land (`result=nothing`).
- **submodules:** the root plus every member, in `JST_MEMBERS` order. `provision` puts a member on the issue branch
  when that branch exists on its origin. The member **takes part**, for `gate` and `open-prs` alike, only once it has
  commits ahead of its base or a PR on the branch; an empty issue branch doesn't count. `open-prs` opens a root PR
  when the root has commits of its own (it merges last, after the lander), and always when no member takes part (a
  workspace-only issue, whose PR goes into `--base` like a single repo's).

## What the web app reads

The jira-sdlc web app runs `gate`, `conflicts`, `sync`, `push`, `remove-check` and `plan` and parses what they print
(`resolutions` and `since` are the reviewer's). Each verb's output, its error and exit-code forms included, is a
contract file in [`skills/_shared/contracts/`](https://github.com/kantorv/jira-sdlc-tools/blob/main/plugins/jira-sdlc/skills/_shared/contracts/README.md) (`repos-gate.txt`,
`repos-conflicts.txt`, `repos-sync.txt`, `repos-remove-check.txt`, `repos-resolutions.txt`, `repos-plan.txt`): `check-repos.sh`
compares the real output with it, and the web app's tests parse it. A change to an output is a change to both
members, made in one issue, with its contract file.

## Contributing

- **Tests:** `bash scripts/check-repos.sh [--ports]` (which also checks the contract files above), plus
  `scripts/check-ensure-local-env.sh` for the credentials rule.
  Both build throwaway repos with local bare remotes, behind GitHub-shaped URLs (`url.*.insteadOf`), and a fake `gh`;
  `plan` and `cut` also get a fake Jira (a fake `curl` under `jira.sh`, and for the win port a fake `jira.ps1` that
  `JST_JIRA_PS` names: `jira.ps1` speaks HTTPS to Atlassian's host, which nothing local can stand in for).

  Run them after any change to `repos.sh`, the strategies, `_jst_root` or statuscheck.

- **Two ports, one contract.** Edit `posix/` and `win/` together, and diff them under `STATUSCHECK_FORCE_OS=windows`
  (AGENTS.md). In PowerShell, an in-process function that calls `exit` ends the whole script and drops output still
  being captured, so the PowerShell verbs compute first and exit only at the top.

- **A new layout is a new strategy:** `strategies/<name>.sh` (and `.ps1`), defining `s_<verb>` for every verb, usually
  by delegating to the shared `v_<verb>` functions. Only the strategy selection in `repos.sh` changes; the skills
  don't.
