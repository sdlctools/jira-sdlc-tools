---
slug: /task-lifecycle-phase-2
sidebar_position: 3
sidebar_label: Phase 2 · Implement
---

# Task Lifecycle — Phase 2: Implement

Phase 2 of the task lifecycle, run by the **`jira-task-executor`** skill.
Triggered **once per leaf issue** — a single issue, or one feature of a story
— from inside its own worktree. Multiple executors run in parallel against
the worktrees that exist: the ones the assigner set up, and a story's
features that the story machine (`repos.sh advance`) cut later, once what
they depend on had merged into the story's branch
([`_shared/stories-spec.md`](https://github.com/sdlctools/plugins/blob/main/plugins/jira-sdlc/skills/_shared/stories-spec.md)).
A feature is a leaf whose base is the story's branch: its PRs target that
branch, in every repo it touches.

The diagram surfaces the two systems the executor drives as their own
swimlanes — **GIT** (repo and PR state: merging the parent branch current,
committing, pushing, and the `gh` calls that list, comment on, or open the
PR) and
**JIRA** (issue state: the ownership check, fetching
the issue and its prior comments, the *In Progress* / *In Review*
transitions, any `Task memory` comments posted along the way, and the final
run-report comment) — so the full interaction reads
`User ↔ Executor ↔ GIT ↔ JIRA` left to right. The split is by **what a call
is about**, not by whether it writes: read-only calls sit on both lanes
(`gh pr list`, the issue fetch, the ownership probe). What is drawn as a
**self-call** instead is the executor's own tooling — `ensure_local_env`,
`statuscheck` and `pr_base.sh`, whose subject is the executor's *own*
context (is my config here, is my environment sound, which base do I
target) — and **not** because they stay local. Two of them reach the
network to answer it: the healthcheck *probes* both credentials
(`GET /myself` for Jira, `GET /repos/…` for GitHub), and `pr_base.sh`'s
second source is the issue's own `PR target branch:` **Jira comment** — the
durable one, which survives a fresh clone where the git config it tries
first isn't there. `ensure_local_env` is the only genuinely local one, and
it does write: it copies `.jst/jira-sdlc-tools.local.env` in from the main
checkout when the worktree lacks it.

## Sequence diagram

```mermaid
sequenceDiagram
    actor User
    participant Executor
    participant GIT
    participant JIRA

    Note over User,JIRA: Phase 2 — Implement<br/>(one Executor per leaf)

    par every leaf — own worktree (truly parallel)
        User->>Executor: cd worktree-<KEY-A>, invoke /jira-task-executor (no key arg, optional free-form notes)
        activate Executor
        Executor->>Executor: Pre-step — ensure_local_env.sh<br/>(worktree gets .jst local.env if it is missing — no login step)
        Executor->>JIRA: Pre-step — check_assignee.sh --role executor<br/>(is <KEY-A> assigned to me? compares accountId, not email)
        JIRA-->>Executor: assignee
        Note right of Executor: NOT mine → STOP, exit. No transition, no branch, no commit, no comment.<br/>unassigned · assigned to someone else → the stop prints the assign command.<br/>unreadable (no access · API timeout) → stops earlier, without it
        Executor->>Executor: Pre-step — Discovery & healthcheck<br/>statuscheck.sh --role executor<br/>(worktree · branch · issue_key · parent_branch · production_branch ·<br/>bootstrap · jira_account_url · gh_auth · gh_repo_access · current_pr — any FAIL → stop)
        Note right of Executor: not a linked worktree, or not a feature/ or hotfix/ issue branch → stop.<br/>issue_key comes off the branch name — it is the only source of <KEY-A>.<br/>gh rows are checked HERE so step 10 never discovers a logged-out gh
        opt Step 1a — bootstrap row read "present"
            Executor->>Executor: .jst/bootstrap.sh with the JST_* contract<br/>(fail-soft — report a non-zero exit and carry on)
        end
        Executor->>JIRA: Step 1b — fetch issue <KEY-A><br/>(summary, description, issuetype, status, parent, subtasks, comment)
        JIRA-->>Executor: issue (summary, AC, parent family, prior comments)
        Note right of Executor: subtasks non-empty → <KEY-A> is a STORY, not an implementation<br/>surface (its features are) → confirm with the user before continuing
        opt Step 1b — <KEY-A> has a parent: a feature of the story <PARENT_KEY>
            Executor->>Executor: repos.sh next <KEY-A> --role executor<br/>(the story machine: the feature's state, read from Jira links and GitHub)
            Note right of Executor: exit 3, state=blocked → STOP, quoting its reason<br/>(a feature it depends on hasn't merged into the story's branch yet) ·<br/>any other state → carry on
        end
        Executor->>GIT: Step 2 — repos.sh refresh --at R3 --role executor<br/>(a feature: its story's branch merged in, members first, pushed ·<br/>a single issue or a story: skipped, refreshed at gates)<br/>then git merge --ff-only origin/<branch> in the root and each member
        GIT-->>Executor: working branch ready
        Note right of Executor: result=conflict → stop & ask (resolving is resolve mode's) ·<br/>held → another run holds the worktree, stop · unknown twice → stop
        Executor->>JIRA: Step 3 — transition → In Progress<br/>(skipped when the issue already reads it — the normal state<br/>on a re-run after a reject, and asking anyway exits 8)
        Executor->>Executor: Step 4 — investigate<br/>reads the prior comments in authority order — the reviewer's<br/>report that requested changes first, then the Assignment report,<br/>then prior Task memory, then the last run report
        opt Step 5 — something material is still ambiguous
            Executor->>User: ask before writing code<br/>(an implementation choice that would change the result — never guessed at)
            User-->>Executor: answer
            Note right of Executor: step 3's transition stands while waiting — someone HAS picked<br/>the issue up, so it is not rolled back to To Do even if no answer comes
        end
        Executor->>Executor: Step 6 — implement
        opt memory-worthy finding or decision
            Executor->>JIRA: post Task memory comment
        end
        Executor->>Executor: Step 7a — find this project's test commands<br/>(CLAUDE.md · AGENTS.md · README — recovered from package.json,<br/>Makefile or CI when only half of them are written down)
        opt the repo has no test layer at all
            Executor->>User: install a runner and the test deps now?<br/>(its own task — not the executor's call to make for them)
            User-->>Executor: yes → fold both commands into CLAUDE.md · AGENTS.md<br/>no → skip testing
            Note right of Executor: declined → skip 7b–7c, say so in the report,<br/>and go on to 7d (the QA plan). This is the one path that commits untested
        end
        Executor->>Executor: Step 7b — run each affected test alone, then the whole suite<br/>Step 7c — a suite failure is re-run individually before it counts
        Note right of Executor: still failing on the individual re-run → stop & ask, no commit/push/PR
        Executor->>Executor: Step 7d — write the QA plan, docs/qa/<KEY-A>.md (exact steps, a coverage row per criterion)<br/>or nothing when no browser shows the change (the report says why)
        Executor->>GIT: Step 8 — commit (staged explicitly) • Step 9 — push -u origin
        GIT-->>Executor: branch pushed
        Executor->>GIT: Step 10 — repos.sh prs --branch <branch><br/>(every repo at once — not the healthcheck's current_pr, which sees the root only,<br/>and never a hand-typed gh pr list: a filter that misses returns [], not an error)
        GIT-->>Executor: one row per PR, with its repo's slug<br/>(a row in state error is unknown, never none → stop, naming the repo)
        opt an open PR already exists (the re-run after a reject)
            Executor->>GIT: gh pr comment on each OPEN PR — what this run fixed in its repo<br/>(step 9's push already updated it — no second PR)
        end
        Executor->>Executor: pr_base.sh --role executor --parent-key <PARENT_KEY><br/>git config → Jira "PR target branch:" comment →<br/>parent-branch search (a feature) → stack.d/STACK.md base (top-level issues only)
        Note right of Executor: source=unresolved → stop & ask · source=branch-search → proceed,<br/>naming the branch in the report · source=stack-default → proceed, say so ·<br/>prefix and base disagreeing — a hotfix/ off production, or a feature/ on it<br/>(top-level only — a feature is exempt, its base is the story's branch) → stop & ask
        Executor->>GIT: repos.sh open-prs --title --body-file --base PR_BASE — every run<br/>(creates the missing PRs, leaves the open ones alone, keeps the PR-set section current ·<br/>body links https://<JIRA_ACCOUNT_URL>/browse/<KEY-A>)
        GIT-->>Executor: one row per PR — created | exists, with its URL
        Note right of Executor: error= (repo permissions · network) → report the error and still<br/>hand back the compare URL per repo so the user can open the PR by hand
        Executor->>JIRA: Step 11 — transition → In Review<br/>(likewise skipped when already there — by now the work is<br/>committed and pushed, so a hard stop here would be the worst place to take one)
        Executor->>JIRA: Step 12 — post the one run-report comment (PR URL, branch, status, QA line)
        Executor-->>User: Step 12 — report (PR URL, branch, status, "QA plan: path" or "QA: none, because …")
        Note right of Executor: Done is never set here — a single issue waits for the merge into its base,<br/>a feature for its merge into the story's branch, after which the machine<br/>(repos.sh advance) cuts the features it unblocks. A reject sends the issue back to In Progress<br/>and this whole flow re-runs
        deactivate Executor
    and additional leaf (same flow, in parallel)
        User->>Executor: cd worktree-<KEY-B>, invoke /jira-task-executor (no key arg)
        activate Executor
        Executor->>Executor: same flow as KEY-A (in parallel)
        deactivate Executor
    end
```

## What the diagram shows

- **Step labelling** — every node carries the step number
  `jira-task-executor`'s own `SKILL.md` gives it (its steps are the bold
  `01.`–`12.` list, written here as 1–12 — the leading zero is a
  markdown-list artifact, not part of the step id). The credential block and
  **Discovery & healthcheck run before step 1 and are unnumbered in the
  skill**, so they are labelled `Pre-step` here. Phase 1 runs the same
  healthcheck but numbers it *its* step 1, so its diagram reads `Step 1 — Discovery & healthcheck`. The step name and the `statuscheck.sh` call are
  identical across all three phases — only each skill's own numbering
  differs, and the diagrams follow the skill rather than renumbering it.
- **Three pre-flight steps, in a fixed order** — `ensure_local_env.sh`
  (sync the worktree's `.jst/` from the main checkout, and refuse to place
  the credentials file unless git ignores it there), then
  `check_assignee.sh --role executor` (the ownership gate), then the
  `statuscheck.sh` healthcheck. The healthcheck is what turns the branch
  name into `<KEY>`, confirms this is a *linked worktree* on a
  `feature/`/`hotfix/` issue branch, and reads `gh_auth` + `gh_repo_access`
  up front — the whole point of running it before any work is that step 10
  never discovers a logged-out `gh` after the implementation is already
  written and pushed.
- **Participant routing** — the executor orchestrates between three
  parties. **GIT** owns repo and PR state (merging the parent branch
  current, the commit, the push, and the `gh` calls that list, comment on,
  or open the
  PR). **JIRA** owns issue state (the `check_assignee` ownership probe, the
  issue fetch that carries the parent family *and prior comments*, the *In
  Progress* and *In Review* transitions, any `Task memory` comments posted
  along the way, and the final run-report comment). Everything else stays
  off both lanes: the pre-flight scripts, the bootstrap hook, `pr_base.sh`, a
  feature's `repos.sh next` (it reads Jira links and GitHub PRs, and writes
  neither), investigating, implementing and testing are the executor's own
  **self-calls**, while the two questions it asks — step 5's clarify and
  step 7a's install-a-runner — go to **User**.
- **The bootstrap hook (step 1a)** — a worktree is a source tree, not a
  running instance. When the healthcheck's `bootstrap` row reads *present*,
  the executor runs the project's optional `.jst/bootstrap.sh` (or
  `.jst/bootstrap.ps1`) from the worktree root, automatically and with no
  confirmation prompt, passing the `JST_*` contract. It is **fail-soft**: a
  non-zero exit is reported in the final report and the run carries on, since
  a broken hook is the project's environment problem, not a reason to
  abandon work the executor can still do. Most projects ship no hook at all,
  which is why it is drawn as an `opt`.
- **Parallel lanes** — the `par / and / end` block encodes the
  worktree-level parallelism the assigner's phase 1 setup makes
  possible. **Every leaf has its own worktree** and can run concurrently —
  for a story, every feature that has been cut: the ones with no edge from the
  start, the others as what they depend on merges.
- **Two of the executor's questions are drawn as round-trips, because the
  run continues down either arm** — step 5, when the description or
  acceptance criteria leaves an implementation choice that would change the
  result (it asks rather than guesses, and step 3's transition deliberately
  *stands* while it waits — someone has picked the issue up, so the issue is
  not rolled back to *To Do* even if no answer comes); and step 7a, when the
  repo has no test layer at all. Both are `opt` blocks with a real `User`
  round-trip, the same way phase 1 draws its clarify loop and hotfix gate.
  The skill's other user-facing questions are drawn as **notes** rather than
  round-trips, because they gate the run instead of branching it: step 1b's
  confirmation when `<KEY>` turns out to be a story, and the stop-and-ask
  guards at step 2 (a refresh conflict), step 7c (a test that still fails when
  re-run individually) and step 10 (`source=unresolved`, or a prefix
  disagreeing with the resolved base).
- **Finding the test commands is its own step (7a)** — which runner a
  project uses, how it selects one test, and how it runs the suite vary too
  much to ship a plugin default, so the executor reads `CLAUDE.md`,
  `AGENTS.md` or the README first, and recovers whatever is missing from
  `package.json` scripts, `Makefile` targets or CI config when only half of
  it is written down. If the repo has **no test layer at all**, installing
  one is its own task and not the executor's call: it asks. Declining is a
  real path with a real consequence — 7b and 7c are skipped, the report
  has to say testing was skipped and why, and the run commits untested.
  That is the only path here that reaches 7d (the QA plan, which still
  applies) and step 8 without 7b/7c.
- **The QA plan is its own step (7d)** — when the change shows in a browser,
  the executor writes `docs/qa/<KEY>.md` for `jira-task-qa`, a cheaper model
  that has never seen the code: exact URLs, clicks and expected text, the data
  each step needs, and a coverage row for every acceptance criterion. It is
  committed with the change, and the run report names it on a line of its own
  (`QA plan: <path>`, or `QA: none, because <reason>`). See [QA](QA.md).
- **Uniform path** — the healthcheck confirms the worktree, then the
  executor brings its branch current (`repos.sh refresh --at R3`, the
  machine's refresh, never a hand merge), commits, pushes, opens (or updates) its
  PRs (GIT), transitions to *In Review* (JIRA), and posts its run-report
  comment (JIRA). The PRs are the thing phase 3 reviews. A single issue and a
  story's feature walk the same steps; what differs is the base — a feature's
  is the story's branch, which step 2's refresh merges in and every one of
  its PRs targets, in each repo.
- **Step 10 reads every repo's PRs, then always runs `open-prs`** — a single
  repo has one PR; with member repos, each member the run committed in gets
  its own (the workspace's own commits, if any, ride the landing PR the
  reviewer opens later). The executor first reads the existing PRs with
  `repos.sh prs --branch <branch>`, covering every repo at once — not the
  healthcheck's `current_pr` row, which sees the root repo only, and never a
  hand-typed `gh pr list`, because `gh` answers a filter that misses with
  `[]` rather than an error. An **open PR** means this is the re-run after a
  rejection: step 9's push has already updated it, so the executor posts a
  `gh pr comment` saying what it fixed in that repo — for the reviewer's next
  pass. Then it resolves the base with `pr_base.sh`, which tries git config →
  the Jira `PR target branch:` comment → a parent-branch search (a feature,
  whose base is its story's branch) → the project's base from
  `stack.d/STACK.md` (top-level issues only, never a feature), and runs `repos.sh open-prs` **every time**: it creates
  the missing PRs, leaves the open ones alone, and keeps the PR-set section
  current in all of them. `source=unresolved` stops the run and asks, as does
  a prefix that disagrees with the resolved base — a `hotfix/` branch not
  targeting the production branch, or a `feature/` branch that is. That check
  is **top-level-only** (a feature is exempt — its base is the story's
  branch), and the first case is the one that actually happens: a hotfix that
  fell through to `stack-default`, where retargeting a production fix at
  staging neither ships it nor gets it versioned. The two sources that *do*
  proceed still owe the report a sentence: `branch-search` names the branch it
  recovered, `stack-default` says that it fell through to the project's base.
- **Status transitions the executor owns** — to *In Progress* on start,
  to *In Review* on PR open (both JIRA). Each is **skipped when the issue
  already reads that status**: workflows generally offer no transition into
  the status an issue already occupies, so asking anyway exits 8, and a
  non-zero `jira.sh` result is a stop condition. That matters most on a
  re-run after a reject — the reviewer has already put the issue back to
  *In Progress*, and aborting there would end the run before it ever read
  the reviewer's findings.
- **Task memory is a first-class JIRA interaction, not a single comment
  invariant** — step 1b's fetch carries the issue's comments, and step 4
  reads them in a fixed order of authority: the reviewer's latest report
  when it requested changes first (the verdict itself is the `jsw/review`
  commit status on the PR's head; on a re-run the report's findings *are* the
  spec for that pass), then phase 1's `Assignment report`, then prior
  `Task memory (jira-task-executor)` notes, then the previous run report.
  The executor may then post its own memory notes as
  investigation/implementation turns up findings worth
  preserving (the `opt` block — zero or more per run, not fixed). These
  are expected companions to the **one** comprehensive run report posted
  after the *In Review* transition (PR URL, branch, final status) — the
  invariant is "one run report per run," not "one Jira comment per run."
- **Identity is per-request, and ownership is a gate** — there is no login
  step. Every Jira call carries `--role executor` and authenticates on that
  credential for the one request, so every Jira write in the run — the *In
  Progress* and *In Review* transitions, the task-memory notes, the run
  report — is attributed to the executor account rather than to whoever
  happened to be logged in. Ownership is then **confirmed, not assumed**
  (`check_assignee.sh`): `<KEY>` must be assigned to that account. Anything
  else — unassigned, assigned to someone else, unreadable — stops the run
  *before* it has touched anything. The first two stop with the
  `jira issue assign …` command ready to paste; the unreadable case (no
  access to the project, or a Jira timeout) stops earlier than that message
  is built, so it reports the read failure instead. This is the counterpart to phase 1
  assigning every issue to the executor on create: the assigner says who owns
  the work, and the executor refuses to work anything it doesn't own.
  (Ownership is compared by `accountId`, not by email — Jira only exposes an
  assignee's `emailAddress` to that user themselves, so an email comparison
  cannot tell "someone else's" from "unassigned". See
  [`plugins/jira-sdlc/skills/_shared/jira-api-reference.md` §10](https://github.com/sdlctools/plugins/blob/main/plugins/jira-sdlc/skills/_shared/jira-api-reference.md).)
- **Guards before work starts, and along the way** — the worktree and
  branch are validated by the **healthcheck**, not by a separate read: its
  `worktree`, `branch` and `issue_key` rows are what establish that this is
  `<KEY>`'s own linked worktree, and `SKILL.md`'s step 2 leans on that
  ("Discovery already guaranteed you're on `<KEY>`'s own issue branch"). One
  ownership question survives into step 1b: if the fetched issue has
  **sub-tasks**, `<KEY>` is a story — its features are the implementation
  surface, and its own worktree exists for the final QA and the landing — so
  the executor asks the user to confirm rather than silently implementing on
  it and bypassing the features' PRs and their order. And a **feature** asks
  the story machine first, `repos.sh next <KEY>`: exit 3 (`state=blocked`)
  means its branch was cut by hand ahead of what it depends on, and the run
  stops, quoting the reason — building on code that lacks its blockers is
  what the order exists to prevent. Two more guards can stop the run
  *before it commits anything*: a conflict while bringing the branch current
  (step 2's refresh reads `conflict`, and resolving it is the resolve mode's,
  only when a run asks for it), and a test that still fails when re-run individually after
  the suite run (both leave the run stopped, with no commit/push/PR). Step
  10 can stop it too — `source=unresolved`, or a prefix disagreeing with the
  resolved base — but by then the commit and the push have already landed,
  so what is missing there is the PR, not the work.
- **Phase 2 never sets Done** — step 11 transitions to *In Review* and
  stops there. A single issue reaches `<STATUS_DONE>` after its PR is merged
  into the base branch, by hand or by the project's automation (the machine
  only says it is ready for Done). A feature's PRs merge into the story's
  branch through the same one merge decision (the app's landing queue or
  `jsw merge`; headless, the user's `user.sh merge <KEY>`): the lander lands
  its pointers (with member repos), and the machine's `repos.sh advance` cuts
  the features it unblocks; the story itself lands once, by the user's
  **Land** (`user.sh land <STORY>` headless), and is Done only by the user's
  click. The other exit is a rejection (`repos.sh record review changes-requested`), which sends the issue back to *In Progress* and re-runs
  this whole flow: step 4 reads the reviewer's report as the specification
  for that pass, and step 10's first arm updates the PR that already exists.

## Related

- [Phase 1 — Plan](TASK-LIFECYCLE-PHASE-1.md)
- [Phase 3 — Review & landing](TASK-LIFECYCLE-PHASE-3.md)
- [jira-task-executor SKILL.md](https://github.com/sdlctools/plugins/blob/main/plugins/jira-sdlc/skills/jira-task-executor/SKILL.md)
