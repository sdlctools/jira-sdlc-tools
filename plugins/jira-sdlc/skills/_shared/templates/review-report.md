# Canonical review report — template + outcome catalogue

<!-- contract: reviewer-report (contracts/reviewer-report.txt): the jira-sdlc web app parses it -->

Reference for `jira-task-reviewer`. Read this once per run, before the
first report-shaped output you emit (normally 3d; 6 when the run
skips the review loop). Everything the skill emits in report shape is
**one and the same report**, defined here and only referenced from
`SKILL.md`:

- the GitHub PR verdict comments (3d approve/reject), and
- the end-of-run chat + Jira report on the run's issue (6).

Someone following one review across GitHub, Jira, and chat therefore sees
one layout at one level of detail. An emission varies along exactly two
axes — the section structure never changes:

- **PR set in scope** — a *per-PR* emission (3d) fills the report
  for the single PR just reviewed; the *end-of-run* emission (6) fills it
  for every PR in the run's PR set.
- **Which outcome block is filled** — exactly one, from the catalogue
  below, chosen by phase and (for a per-PR emission) by *which* PR.
  It supplies the `<OUTCOME_TITLE>` and the `### Next step` wording;
  everything else is identical across outcomes.

## Template — fill every section

```text
## Review Status: <OUTCOME_TITLE>
Issue: <RUN-KEY> (<BRANCH> → <BASE_BRANCH>)

### Pull Request Summary
- <slug> PR #<n>: [✅ approved | ❌ changes requested | ⏳ skipped] <PR URL>
- ...   (one line per PR in scope — a single PR for 3d, every PR in the set for 6)

### What I reviewed
- Kind: <a single issue | a feature of <STORY-KEY> | the story>
- <KEY> PR #<n> — the six 3c dimensions, each ✅/❌ with a one-line note:
  Correctness · Pattern consistency · No scope creep · No obvious
  regressions · Test coverage · Build hygiene.
- Per-AC results, when the issue defines acceptance criteria:
  | # | Acceptance criterion | Result |
  |---|---|---|
  | 1 | <criterion> | ✅ / ❌ <note> |
- On the reject path, the `file:line` findings for each failed dimension
  (this is the detail the changes-requested verdict is made of — never drop it).

### Verdict recorded
- Record: <jsw/review success / failure on each head (record review's recorded= lines), or "— (step 4)" on a per-PR emission, or "—" when none was posted>
- GitHub: <review comment on PR #<n> (approved / changes requested), or "—" if none posted this emission>
- Jira: <note posted on <KEY>; whether status moved to <STATUS_IN_PROGRESS>>

### Story            (only when the run read repos.sh story — step 6, run-level)
<repos.sh story's state= line and its feature rows, verbatim>
<what advance did (its did= lines: each feature cut, with its worktree and the
executor command for it; at qa, the story's worktree and "QA it there, then run
the reviewer from it") — or its error= line>

### Next step
<the chosen outcome block's `Next step` wording, below; then `repos.sh next`'s state, action and who (step 4)>

### Found outside this issue
- <file:line> — <what> — <why it matters> — <read | reproduced>
- ...   (every emission: the PR just reviewed for 3d, the whole run for 6; "None" when empty)
```

`### Found outside this issue` is always the last section, defined in
[`../found-outside.md`](../found-outside.md): what the review noticed beyond
the issue (more of the same bug class in older code included), never a reason
to reject unless it breaks the issue's own acceptance (3c, dimension 3).

### No verdict line

The report has no verdict line to match (the old first line that spelled the
verdict was deleted in JSW-93): the verdict is the record, step 4's
`jsw/review` status on each head, which 3a, the story machine and the web app
read. `## Review Status` and `### Verdict recorded` say it for a person. The
heading `## Review Status: <OUTCOME_TITLE>` is the report's own line
(`contracts/reviewer-report.txt`): the web app tells the report from a later
reply by it, so keep it verbatim, the run's last message included.

### One run-level render per run

A run posts **one** run-level report (step 6), on `<RUN-KEY>` — for a
feature, on the feature, never on its story. The per-PR reports live on
GitHub; the verdicts are the `jsw/review` records, where 3a finds them.

Using this template changes shape only. The record (step 4), 3a's re-run
check and the workflow steps (the reject transition to `<STATUS_IN_PROGRESS>`,
the "never merge" and "never land" rules, and that nothing moves an issue to
`<STATUS_DONE>`: Done is the user's) are untouched — nothing here adds, removes, or reorders a side-effect.

## Outcome catalogue

Pick **exactly one**. Never emit two.

The `S-*` blocks and the run-level `R-*` blocks are what the **run-level**
step-6 report chooses from; the two `R-MEMBER-*` blocks are for **per-PR**
emissions only (the 3d verdict comment on a member repo's PR). They fit every
kind of issue: a single issue merges into its base, a story's feature into the
story's branch (`<BASE_BRANCH>` names it), the story into its own base. For a
feature, "done" means merged into the story's branch: the story itself lands
later, once, from its own worktree.

### The issue's own PR

- **S-APPROVED** — the issue's PR approved, awaiting manual merge. Title: `PR approved — merge manually`. Next step:
  ```
  PR #<n>: ✅ reviewed and approved. Merging is yours — merge it on GitHub when ready (into <BASE_BRANCH>): <PR URL>, or tell the session "you merge" and it runs `user.sh merge <RUN-KEY>` behind your permission prompt (only what this approval covers, pinned to its head).
  Once merged, `repos.sh advance <RUN-KEY>` says it is ready for Done; moving it to <STATUS_DONE> is yours (or your project's automation). A single issue needs no re-run; a story's feature does — re-run /jira-sdlc:jira-task-reviewer (bare, from its worktree) after the merge, to cut the features it unblocks.
  ```
- **S-CHANGES-REQUESTED** — the issue's PR rejected. Title: `PR changes requested — see findings`. (The `file:line` findings live in the report's `### What I reviewed` section.) Next step:
  ```
  Fix the findings above, push, then re-run /jira-sdlc:jira-task-reviewer (bare, from the issue's worktree).
  ```
- **S-MERGED** — the issue's PR already merged (detected by the phase check). Title: `PR merged — complete`. Next step:
  ```
  PR #<n>: ✅ merged into <BASE_BRANCH>: ready for Done (moving it to <STATUS_DONE> is yours, or your project's automation's). No re-run needed — for a feature, the ### Story section says what comes next.
  The issue's worktree can go: jira-sdlc's `repos.sh remove-check`, run in it, says whether that's safe (a squash-merged branch reads safe). If the project has a stack (`# stack-contract: 3`) and the worktree ran an instance, run `./stack stop --instance auto` then `./stack teardown --instance auto` in it first (they stop and remove the instance and free its number; removing the worktree alone leaves its containers and ports behind); a project with no stack: its own `.jst/teardown.sh`, if it has one. Then `git worktree remove` it (with `--force` when it holds member repos).
  ```

### Across member repos (run-level)

When the project holds its repos as submodules (`repo_strategy`), an issue's
PR set is one PR per member repo; once they merge, the lander moves the
workspace's member pointers (SKILL.md step 5: never this skill). Approving a
member PR is not the end: nothing is done until the set lands, so these blocks
never say "final update" before it has.

- **R-MEMBERS-APPROVED** — every member PR approved, some still open. Title: `Member PRs approved — merge them in order`. Next step:
  ```
  Every member PR is approved (jsw/review on each head). Merging is yours — merge them in this order: <ORDER, e.g. server-repo#3 → app-repo#7, with one line on why (what depends on what)>, then the workspace's member pointers are landed by the lander (repos.sh next names it: landing, land, script), not by this skill, and the landing PR merges last; or tell the session "you merge" and it runs `user.sh merge <RUN-KEY>` behind your permission prompt, which does all of it in that order. This is not the final update.
  ```
- **R-SOME-BLOCKED** — some PRs approved, some rejected. Title: `Some PRs approved, some blocked — see below`. The approved-vs-blocked split is already visible in `### Pull Request Summary` (✅ vs. ❌ per PR, with URLs) and the per-PR `file:line` findings in `### What I reviewed` — no separate breakdown section. Next step:
  ```
  Fix the findings above in each blocked repo's branch, push, then re-run /jira-sdlc:jira-task-reviewer (bare, from the issue's worktree).
  ```
- **R-MEMBERS-MERGED** — every member PR merged, the workspace's pointers not landed yet (the phase check's `land` / `review-landing`). Title: `Member PRs merged — the lander's turn`. Next step:
  ```
  Every member PR is merged. Moving the workspace's member pointers is the lander's (repos.sh next: landing, land, script), never this skill's: no review is due until then. <repos.sh next's reason line>
  ```
- **R-COMPLETE** — the landing PR is merged: the lander's pointers are on the base (detected by the phase check). Title: `Fully complete — landing PR merged`. Next step:
  ```
  Landing PR #<n>: ✅ merged into <BASE_BRANCH>, so every member's change is in the workspace. No re-run needed — for a feature, the ### Story section says what comes next.
  The issue's worktree can go: jira-sdlc's `repos.sh remove-check`, run in it, says whether that's safe (a squash-merged branch reads safe). If the project has a stack (`# stack-contract: 3`) and the worktree ran an instance, run `./stack stop --instance auto` then `./stack teardown --instance auto` in it first (they stop and remove the instance and free its number; removing the worktree alone leaves its containers and ports behind); a project with no stack: its own `.jst/teardown.sh`, if it has one. Then `git worktree remove` it (with `--force` when it holds member repos).
  ```

### Per member PR (3d emissions only)

- **R-MEMBER-APPROVED** — a member repo's PR approved. Title: `Member PR approved — awaiting the rest of the set`. Next step:
  ```
  Member PR <slug>#<n>: ✅ reviewed and approved. It merges into that member's <BASE_BRANCH> — merging is manual, and the order matters (the run-level report states it). Once every member PR is merged, the lander moves the workspace's pointers. This is not the final update.
  ```
- **R-MEMBER-CHANGES-REQUESTED** — a member repo's PR rejected. Title: `Member PR changes requested — see findings`. (The `file:line` findings live in the report's `### What I reviewed` section.) Next step:
  ```
  Fix the findings above in that member's branch and push; the executor re-run moves the issue back to <STATUS_IN_REVIEW>. Then re-run /jira-sdlc:jira-task-reviewer (bare, from the issue's worktree).
  ```
