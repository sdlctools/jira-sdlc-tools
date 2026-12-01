---
slug: /task-lifecycle
sidebar_position: 1
sidebar_label: Overview
---

# Task lifecycle

The three skills map to three phases of a task's life. The Jira states
below use the default Kanban board names (To Do / In Progress / In
Review) — these are configurable per project, so map them to your own
workflow's status names.

```mermaid
flowchart LR
    Kickoff([👤<br/>Phase 0 · Kickoff<br/>Human<br/>invokes /jira-task-assigner]) -->|feature · task · bug| Plan
    Plan([🤖<br/>Phase 1 · Plan<br/>jira-task-assigner<br/>To Do]) -->|create issues<br/>branches<br/>worktrees| Execute([🤖<br/>Phase 2 · Implement<br/>jira-task-executor<br/>In Progress])
    Execute -->|implement<br/>run tests<br/>open PRs| Review([🤖<br/>Phase 3 · Review<br/>jira-task-reviewer<br/>In Review])
    Execute -.->|QA plan| QA([🤖<br/>QA · optional<br/>jira-task-qa<br/>In Review])
    QA -.->|QA report| Review
    Review -->|changes requested<br/>back to In Progress| Execute
    Review -->|approved<br/>verdicts posted| Merge([👤<br/>Phase 4 · Merge<br/>Human<br/>Done])
```

0. **Phase 0 · Kickoff (done by Human)**\
   invokes `/jira-task-assigner`
   - the human entry point — invokes `/jira-task-assigner` with a feature, task, or bug
   - the single trigger that sets everything below in motion
1. **Phase 1 · Plan**\
   skill: `jira-task-assigner`\
   Jira state: **To Do**
   - runs the shared discovery healthcheck first (`statuscheck.sh --role assigner`) — any FAIL stops the run
   - investigates the codebase
   - asks clarifying questions
   - settles the scope — a single issue, or, when the request splits into logically different pieces and you say so, a **story**: features with "depends on" edges ([stories](https://github.com/kantorv/jira-sdlc-tools/blob/main/plugins/jira-sdlc/skills/_shared/stories.md))
   - files the Jira issues (and the story's edges as Jira `Blocks` links)
   - provisions a git branch and worktree for each issue that can start now — a story's blocked features get theirs later, cut from the story's branch once what they depend on has merged
   - records the PR target branch the later phases build on
2. **Phase 2 · Implement**\
   skill: `jira-task-executor`\
   Jira state: **In Progress**
   - runs once per worktree, in parallel — a story's feature first checks with `repos.sh plan` that it isn't still blocked
   - confirms the issue is assigned to it, then runs the same discovery healthcheck (`statuscheck.sh --role executor`)
   - runs the project's optional `.jst/bootstrap.sh` hook, and brings the branch up to date
   - implements the issue, runs the tests, commits, pushes, and opens a PR — or updates the existing one on a re-run after a rejection
   - writes a QA plan (`docs/qa/<KEY>.md`) when the change shows in a browser, or says why not
   - issue moves to *In Review*
   - **QA (optional)** — `jira-task-qa` follows the plan in Chrome on the issue's instance and writes a report for the reviewer: [QA](QA.md)
3. **Phase 3 · Review & landing**\
   skill: `jira-task-reviewer`\
   Jira state: **In Review**
   - runs the same discovery healthcheck (`statuscheck.sh --role reviewer`) before anything else
   - reviews each PR across six dimensions (correctness, patterns, scope, regressions, tests, hygiene), plus consistency across a set that spans member repos, and QA when a QA report is given
   - posts its verdict to GitHub and Jira
   - sends rejected issues back to *In Progress*
   - with member repos, lands the merged member PRs in the workspace and reviews that landing PR
   - for a story's merged feature, reports the story's state and cuts the features it unblocks; once every feature has merged, it opens and reviews the story's one landing into the base branch, from the story's own worktree
   - never merges — that stays a human call, and it ends by asking whether to close what it approved
4. **Phase 4 · Merge (done by Human)**\
   skill: skip\
   Jira state: **Done**
   - reviews the changes made
   - decides to merge into the base branch (a story's feature: into the story's branch), or return it to development
   - after the merge, automation moves the issue to *Done*

______________________________________________________________________

<!-- A markdown table, not the <table> this used to be: Docusaurus resolves a
relative `*.md` target only inside a *markdown* link. The same href in a raw
HTML <a> is left alone, then fails the build's broken-link check — which is how
`onBrokenLinks: 'throw'` reported this file three times. The <img> tags stay raw
so the 260px width survives. -->

| **Phase 1 · Plan**<br />`jira-task-assigner` | **Phase 2 · Implement**<br />`jira-task-executor` | **Phase 3 · Review & landing**<br />`jira-task-reviewer` |
| :-: | :-: | :-: |
| [Full diagram & notes →](TASK-LIFECYCLE-PHASE-1.md)<br /><br />[<img src="../assets/task-lifecycle-phase-1.svg" alt="Phase 1 (Plan) sequence diagram" width="260">](TASK-LIFECYCLE-PHASE-1.md) | [Full diagram & notes →](TASK-LIFECYCLE-PHASE-2.md)<br /><br />[<img src="../assets/task-lifecycle-phase-2.svg" alt="Phase 2 (Implement) sequence diagram" width="260">](TASK-LIFECYCLE-PHASE-2.md) | [Full diagram & notes →](TASK-LIFECYCLE-PHASE-3.md)<br /><br />[<img src="../assets/task-lifecycle-phase-3.svg" alt="Phase 3 (Review) sequence diagram" width="260">](TASK-LIFECYCLE-PHASE-3.md) |
