---
slug: /task-lifecycle-qa
sidebar_position: 6
sidebar_label: QA
---

# Task lifecycle: QA between the executor and the reviewer

An issue whose change shows in a browser gets a **QA plan** from its executor and a
**QA run** that follows it, before the reviewer reads the code. The QA run is
`jira-task-qa`: it performs the plan's steps in Chrome through Claude in Chrome, on the
issue's own instance, and writes a report the reviewer reads with the diff.

```mermaid
flowchart LR
    Exec([jira-task-executor<br/>writes docs/qa/KEY.md]) -->|QA plan: path| QA([jira-task-qa<br/>follows it in Chrome])
    Exec -->|QA: none, because …| Review
    QA -->|report.md · marker| Review([jira-task-reviewer<br/>diff + report])
    Review -->|changes requested| Exec
```

Why a run of its own: an executor checks a frontend with unit tests (a machine without a
browser can't do more), and a reviewer that clicks through a UI does it at its strong
model's price. The QA run follows exact steps on a cheaper model (Sonnet is enough) and
never judges the change, so the reviewer spends its model on the diff, the design and the
risks.

## The plan (the executor, step 7d)

Before it opens the PR, the executor writes `docs/qa/<KEY>.md` (with member repos, in the
member whose UI it checks) and commits it with the change: the instance's URLs, the data
to set up, numbered steps with exact URLs, clicks and expected text, the evidence to keep,
the files each step touches, and a coverage table with a row for every "Done when"
criterion of the issue. A change with nothing to check in a browser gets no plan. Either
way, the executor's run report carries one line of its own: `QA plan: <path>` or
`QA: none, because <reason>`. A run that stops before writing its plan (out of time, or on
failing tests) on work a browser would show says `QA: owed, because <reason>` instead:
QA is still owed, so it never clears "QA required" as a `QA: none` does.

The executor isn't the only judge of its own plan: the QA run checks the coverage before
it starts, and the reviewer judges the plan as well as the code.

## The QA run (`jira-task-qa`)

Run it from the issue's worktree, after the executor, by hand:

```bash
claude -p --chrome --allowedTools 'mcp__claude-in-chrome__*' --model sonnet '/jira-sdlc:jira-task-qa'
```

or as `/jira-sdlc:jira-task-qa` in an interactive Claude Code session started with
`--chrome`. It needs Chrome running with the Claude in Chrome extension connected; it opens
a tab of its own and closes it at the end. In order, it:

1. runs the healthcheck (`statuscheck.sh --role reviewer`: it reads the issue, as the
   reviewer it reports to does, and writes nothing to Jira or GitHub);
2. reads the issue's "Done when" criteria and the plan;
3. checks the coverage: a criterion with no step is a **gap**, reported, never filled with
   steps of its own;
4. makes sure the instance is up (`./stack status --instance N`, else `./stack start`),
   and runs the plan's setup;
5. follows each step, recording `pass`, `fail` (the page showed something else) or
   `couldn't perform` (the step couldn't be done: a weak model on a flaky UI is not a bug
   in the change), with its evidence;
6. builds a GIF from the screenshots (ImageMagick, when installed) and writes the report.

The note takes four optional `key=value` lines: `plan=` (another plan path), `evidence=`
(where the evidence goes; by default `${TMPDIR:-/tmp}/jira-task-qa/<KEY>-<stamp>/`), and
`previous=` with `since=` for a rerun after a revision, which repeats only the steps the
diff since that commit touches and the ones that didn't pass, and carries the rest over.

The report is the run's final message and `report.md` in the evidence folder, the same
text, on every ending: the folder is made first, so an early stop (a failed healthcheck, no
plan, nothing to check) leaves a `report.md` too. Its last line is its marker, which a
caller (the jira-sdlc web app runs QA headless) reads as the outcome:

| marker | means |
| -- | -- |
| `QA PASSED <n>/<n>` | every step passed and every criterion is covered |
| `QA FAILED <failed>/<n>: <first failure>` | a step failed |
| `QA INCOMPLETE <done>/<n>: <reason>` | no failure, but a step couldn't be performed, a criterion has no step, or the instance didn't come up |
| `QA NOT NEEDED: <reason>` | the executor said `QA: none, because …` |

QA never edits code, commits, pushes or posts to Jira or GitHub, and its evidence never
holds a secret: a step that would show a token or a secrets form's value is
`couldn't perform`.

## The reviewer

Given `qa-report=<path to report.md>` in its note (or a report you point it at), the
reviewer adds an eighth dimension, QA: does the plan cover the criteria, were its steps the
right ones, is a `QA: none` right; a `fail` is a finding to weigh against the diff, not an
automatic rejection, and a `couldn't perform` is no failure. It doesn't redo the clicking.
Without a report it reviews as before.

## The contract

The plan's format, the note's lines, the report and its markers, the evidence rules and
the reviewer's reading are in one file the three skills share:
[`skills/_shared/qa-plan.md`](https://github.com/kantorv/jira-sdlc-tools/blob/main/plugins/jira-sdlc/skills/_shared/qa-plan.md).
A caller that parses them (the jira-sdlc web app's `qa` run kind) depends on its exact
lines, which are contract files: [`qa-plan-line.txt`](https://github.com/kantorv/jira-sdlc-tools/blob/main/plugins/jira-sdlc/skills/_shared/contracts/qa-plan-line.txt) (the executor's
`QA plan:` / `QA: none, because` line), [`qa-markers.txt`](https://github.com/kantorv/jira-sdlc-tools/blob/main/plugins/jira-sdlc/skills/_shared/contracts/qa-markers.txt) (the QA run's note and
markers) and [`reviewer-verdict.txt`](https://github.com/kantorv/jira-sdlc-tools/blob/main/plugins/jira-sdlc/skills/_shared/contracts/reviewer-verdict.txt) (the reviewer's `qa-report=` note).
`scripts/check-contracts.sh` checks the skills against them, and the web app's tests parse them.
