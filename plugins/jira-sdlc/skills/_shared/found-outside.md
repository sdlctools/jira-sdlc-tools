# Found outside this issue — the report's last section

Read by `jira-task-executor` (step 12, and resolve mode's R7) and by
`jira-task-reviewer` (its report template's last section). An issue stays
narrow: what a run notices beyond it is reported here, never fixed in the diff,
and the lead files each entry afterwards. A run itself never files one (runs
can't add to the backlog).

## Shape

```text
### Found outside this issue
- <file:line> — <what> — <why it matters> — <read | reproduced>
```

One line per entry: where, what is wrong, why it matters, and how sure you are
(`read`: seen in the code; `reproduced`: made to happen). With nothing to list,
the section holds the one line `None`.

Name a pull request here as `<repo>#<N>` (`app#11`), never by its
URL: a PR outside the issue is no PR of this run's, and a link here reads as one
to anyone who scans the report for its PRs (the web app reads a run's PRs from
GitHub, by the issue's branch, JSW-128).

## What goes here

- A problem outside the issue's scope, **more of the same bug class in older
  code included**: the issue fixes the instance it names, and the others are
  listed here.
- Nothing listed here is fixed in the diff. Fixing it there is scope creep,
  and a reviewer reports it as such.
- It never blocks a review, unless it breaks the issue's own acceptance: then
  it is a finding of the review, not an entry here.

## On a story's feature: also a finding on the story

A run on a story's feature (an executor or a reviewer) that notices a problem
outside its feature also records it on the story, once (JSW-90,
`stories-spec.md` §9): `bash "${CLAUDE_PLUGIN_ROOT}/skills/_shared/scripts/posix/repos.sh" record finding <STORY-KEY> --text "<the problem, one line>" --role <its role>`. The story's QA checks it, and the
user takes it into a fixes feature or dismisses it; the run never fixes,
reopens or creates anything for it.

## Where it sits

It ends every report (the final chat message and the Jira report the run
posts, and each of the reviewer's GitHub verdict comments), with one exception:
the lines the app parses stay where they are.

- **Resolve mode**: the marker (`CONFLICT RESOLVED …` /
  `CONFLICT NOT RESOLVED: …`) stays the last non-empty line, so this section
  goes just above it.
- The reviewer's verdict header stays the body's first line.
- No entry starts with `QA plan:`, `QA: none, because` or `QA: owed, because`:
  the app reads the last such line anywhere in the report, list markers included.
