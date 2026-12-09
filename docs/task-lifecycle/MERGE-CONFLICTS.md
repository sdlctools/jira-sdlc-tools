---
slug: /task-lifecycle-merge-conflicts
sidebar_position: 5
sidebar_label: Merge conflicts
---

# Task lifecycle: a merge conflict pauses the issue

When issues run in parallel, one landing can move the base under another issue's
branch so that the two no longer merge. The skills treat that as a state of the
issue's flow, not as a dead end in a run's prose: the flow **pauses**, someone
resolves the conflict, the resolution is **reviewed**, and the step that was
waiting resumes.

```mermaid
flowchart LR
    Landed([a landing moves the base]) --> Next{repos.sh next<br/>a refresh's dry run}
    Next -->|state=conflict| Paused([paused<br/>no review · no landing · no Merge])
    Paused -->|by hand: merge, resolve, push| Review
    Paused -->|resolve mode<br/>jira-task-executor| Review([resolution review<br/>jira-task-reviewer])
    Review -->|approved| Resume([the waiting step resumes])
    Review -->|changes requested| Paused
```

## Detecting it: the machine's `conflict`

The story machine, `repos.sh next <KEY>`, reads `state=conflict` (action
`resolve`) when bringing the branch's parent in (a refresh: a feature's story
branch, a single issue's `development`) conflicts in a repo whose merge is
still ahead. It takes precedence over `in-progress`, `in-review` and
`approved`, each of which would start a review or a merge, and `from=`
remembers which one it replaced. Its `reason=` names the repo and the files;
`repos.sh refresh` pushes nothing anywhere on a conflict, and its `sensitive=`
line lists the files a human must resolve, whatever is granted. A story whose
branch conflicts with `development` doesn't pause: the machine creates a
**refresh feature** ("Refresh: development into the story"), resolved like any
feature's conflict and merged into the story's branch
([stories-spec.md §8](https://github.com/kantorv/jira-sdlc-tools/blob/main/plugins/jira-sdlc/skills/_shared/stories-spec.md)).

`repos.sh conflicts` gives the rows behind it, one per repo and base (or another
issue's branch): `repo against result files sensitive recipe`.

- `sensitive` marks the project's own machinery (`.jst/`, `stack`, `stack.d/`,
  `.github/workflows/`) and database migrations.
- `recipe` marks the files a mechanical recipe resolves:
  - `gitlink:<path>`: a member pointer where one side's commit contains the
    other's;
  - `migration-number:<path>`: both sides added a numbered migration at the same
    path.

A read that can't complete (a failed fetch, a `gh` error) says
`state=unknown` (exit 4). That is unknown, not a lifted pause.

While paused, the reviewer stops on `conflict` (the machine's action is
`resolve`, not `review`), and nothing lands.

## Resolving it: the executor's resolve mode

A run of `jira-task-executor` whose notes' first line is `mode=resolve-conflicts`
resolves the pause instead of implementing the issue. Its procedure is
`plugins/jira-sdlc/skills/_shared/resolve-conflicts.md`:

1. Read the machine's answer and the `conflicts` rows: the files to resolve, which are
   sensitive, which a recipe covers.
2. Read both intents: this issue's description, and the description and diff of
   the issue whose landing moved the base (its key is on the landing commit).
3. Merge the base: the root's merge, and `repos.sh sync` for members.
4. Resolve only the files the machine named, keeping both sides' intent hunk by
   hunk, recipes first. A sensitive file needs the notes' `sensitive=yes`, which
   means a human chose the agent for it.
5. Add tests for any semantic overlap, and run the project's gates on the
   merge result.
6. Push one merge commit per repo, with a `Conflict-Resolved: <files>` trailer.
7. Check that `repos.sh next` no longer reads `conflict`, and report each hunk: what
   it kept from each side, and the recipes it used.

It stops and asks on anything else: a file the machine didn't name, a gate it can't
fix within the resolution, a conflict whose two intents it can't read. It ends
with a marker line:

```
CONFLICT RESOLVED <repo>@<sha> [<repo>@<sha> …]
CONFLICT NOT RESOLVED: <reason>
```

Every other executor run keeps its rule: it never resolves a merge conflict on
its own.

## Reviewing it: the resolution review

A merge that resolved a conflict is code no review saw. `repos.sh resolutions`
lists those merges on the branch, newest first: `repo commit by files`, where
`by` is `agent` (the trailer) or `hand`.

When a PR's last verdict is an approval (a `jsw/review` success on an
earlier head), the reviewer reads what was pushed since with `repos.sh since`. When the only new commits are such
merges (and clean merges of the base), it runs the **resolution review** (`plugins/jira-sdlc/skills/_shared/resolution-review.md`).
It doesn't review the whole diff again. It checks the merge's resolution
(`git show --remerge-diff`) against both sides:

- each hunk keeps both intents;
- nothing beyond the conflict changed;
- the overlap is tested;
- the gates pass;
- recipes were applied correctly.

Its verdict is recorded like any other, as the `jsw/review` commit status on
the new head (`repos.sh record review approved|changes-requested`). A run whose notes start
`mode=resolution-review` asks for this same check. Anything else pushed since
the approval is code no review read, so it gets a full re-review, whatever the
notes say: a plain commit, a rebase or force push (the head no longer contains
the approved commit), or a clean merge carrying edits of its own.

## In the web app

The web control plane drives this flow. It reads the machine's `conflict` as
the pause and shows it as a question:

- resolve it myself (the worktree, then Refresh);
- let the agent resolve it (resolve mode);
- standing **grants** per project, overridden per issue, which answer the
  question ahead of time. A sensitive path always asks.

After either resolution it runs the resolution review as a fresh run, then
resumes a landing that was waiting, or offers Merge again.

What it reads is in contract files, each with its error forms: the machine and
`conflicts` ([`repos-next.txt`](https://github.com/kantorv/jira-sdlc-tools/blob/main/plugins/jira-sdlc/skills/_shared/contracts/repos-next.txt),
[`repos-conflicts.txt`](https://github.com/kantorv/jira-sdlc-tools/blob/main/plugins/jira-sdlc/skills/_shared/contracts/repos-conflicts.txt)), the merge screen's `sync`
and `push` ([`repos-sync.txt`](https://github.com/kantorv/jira-sdlc-tools/blob/main/plugins/jira-sdlc/skills/_shared/contracts/repos-sync.txt)), resolve mode's note and
markers ([`resolve-markers.txt`](https://github.com/kantorv/jira-sdlc-tools/blob/main/plugins/jira-sdlc/skills/_shared/contracts/resolve-markers.txt)) and the resolution
review's note ([`reviewer-note.txt`](https://github.com/kantorv/jira-sdlc-tools/blob/main/plugins/jira-sdlc/skills/_shared/contracts/reviewer-note.txt)) and its verdict
([`record-review.txt`](https://github.com/kantorv/jira-sdlc-tools/blob/main/plugins/jira-sdlc/skills/_shared/contracts/record-review.txt)).
