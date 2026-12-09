---
slug: /task-lifecycle-phase-1
sidebar_position: 2
sidebar_label: Phase 1 · Plan
---

# Task Lifecycle — Phase 1: Plan

Phase 1 of the task lifecycle, run by the **`jira-task-assigner`** skill.
Triggered once per task, **from the main repo checkout** — never a linked
worktree, the opposite reading from phases 2 and 3, because this is the skill
that *creates* the worktrees — and **on the default base branch** (or on the
production branch, which is accepted only for an emergency hotfix). The
assigner refuses to run on an existing `feature/`/`hotfix/` issue branch or
from a detached HEAD (which gives the new branches nothing nameable to be
cut from), and asks the user how to proceed on any other branch.

The assigner plans one of two shapes, and the user picks which: a **single
issue** (`Task` or `Bug`) — one cohesive change, however many files or repos
it touches — or a **story** (a Jira `Story`) when the request splits into
logically different pieces. A story's pieces are its **features** (`Subtask`s),
ordered by one kind of edge, "depends on" (Jira's `Blocks` link: B depends on
A ⇔ A blocks B). Features with no edge between them run in parallel; a feature
with an edge waits until what it depends on has merged into the story's
branch. Features with no edges at all are simply a story whose features all
run in parallel. Every state and next step of a story, and of a single issue,
is the story machine's (`repos.sh next`, `repos.sh story`, `repos.sh advance`):
[`_shared/stories-spec.md`](https://github.com/kantorv/jira-sdlc-tools/blob/main/plugins/jira-sdlc/skills/_shared/stories-spec.md).

This phase ends when the assigner reports back: issues exist, branches
and worktrees are ready for whatever can start now, a
`"PR target branch: ..."` comment is posted on every issue it created (a
story's blocked features included) for the next phase to read, and the
report itself is posted as a Jira comment on the top-level issue — the single
issue, or the story — in addition to the chat reply.

The diagram surfaces the two systems the assigner actually drives as
their own swimlanes — **GIT** (anything that mutates repo state:
the pre-branch fetch/pull, creating branches, setting
`parentbranch` config, pushing, adding worktrees — for a story, through
`repos.sh cut`) and **JIRA**
(anything that mutates issue state: creating the issue, the story or a
feature, linking the edges, posting comments) — so the full interaction reads
`User ↔ Assigner ↔ GIT ↔ JIRA` left to right. The healthcheck and
`get_assignee_email.sh` are drawn as self-calls because they **gather facts
rather than mutate** either system — not because they stay local.
`get_assignee_email.sh` genuinely only reads `.jst/` config, but the
healthcheck also *probes* both credentials over the network
(`GET /myself` for Jira, `GET /repos/…` for GitHub). Both reads, neither a
write.

## Sequence diagram

```mermaid
sequenceDiagram
    actor User
    participant Assigner
    participant GIT
    participant JIRA

    Note over User,JIRA: Phase 1 — Plan<br/>(runs once, from the base branch — or production, hotfix only)
    User->>Assigner: invoke /jira-task-assigner "<task description>"

    activate Assigner
    Note right of Assigner: there is no login step — every call below authenticates<br/>per-request as --role assigner, so everything is filed BY the assigner<br/>(Jira sets creator + reporter from it)
    Assigner->>Assigner: Step 1 — Discovery & healthcheck<br/>statuscheck.sh --role assigner<br/>(worktree · branch · worktrees_dir · env_local · jira_auth ·<br/>gh_auth · gh_repo_access · jira_account_url — any FAIL → stop)
    Note right of Assigner: main checkout required — a linked worktree → stop (this skill CREATES worktrees).<br/>worktrees_dir missing reads WARN, not FAIL → stop and ask, never mkdir it.<br/>the healthcheck already read the current branch —<br/>step 2 judges that row rather than asking GIT again
    Assigner->>Assigner: Step 2 — branch context, from the healthcheck's branch row
    Note right of Assigner: base → continue · production → continue, hotfix only (step 5C decides)<br/>feature/hotfix → stop · detached HEAD → stop (nothing nameable to cut from)<br/>other → ask user
    Assigner->>Assigner: Step 3 — investigate codebase

    loop Step 4 — clarify until scope/types settled
        Assigner->>User: ask clarifying questions (scope, AC, priority...)
        User-->>Assigner: answers
    end

    Assigner->>Assigner: Step 5 — decide scope (a single issue or a story)<br/>+ issue type (Task / Bug — or a Story with Subtask features)<br/>+ base — planned work (default) or explicit hotfix<br/>+ member repos in scope (5D)

    opt Step 5A — the request splits into logically different pieces
        Assigner->>User: a single issue, or a story with these features in this order?<br/>(each feature and its repos · each edge "B depends on A" and why · what runs in parallel)
        User-->>Assigner: single issue | story
        Note right of Assigner: the user's call — never a story without that answer,<br/>never a cohesive change split to offer one
    end

    opt Step 5C — the base decision needs the user
        Assigner->>User: emergency production fix? name the path and get a yes<br/>(only deliberate wording counts — "urgent" or "asap" is not the signal)
        User-->>Assigner: confirm | decline
        Note right of Assigner: no yes → create nothing · hotfix with production_branch unset → stop and ask ·<br/>standing on production but the decision is planned work → stop and say to<br/>checkout the base branch, or tomorrow's feature is cut from production ·<br/>a hotfix is always a single issue — and with member repos in scope, unsupported
    end

    Assigner->>GIT: Step 6 — git fetch origin<br/>+ git pull --ff-only origin BRANCH_FROM (planned work only)
    GIT-->>Assigner: refs up to date
    Assigner->>Assigner: Step 6A — get_assignee_email.sh → ASSIGNEE_EMAIL<br/>(reads .jst config, no Jira call — no email configured → stop)
    Note right of Assigner: every create below carries<br/>--assignee ASSIGNEE_EMAIL

    alt A story (features with "depends on" edges — planned work only)
        Assigner->>JIRA: stories-spec §19 1 — create <STORY-KEY> (Story)<br/>--desc-file (the request, acceptance criteria, the plan)
        JIRA-->>Assigner: <STORY-KEY>
        Assigner->>GIT: stories-spec §19 2 — repos.sh cut <STORY-KEY> --role assigner [--add "<members>"]<br/>cuts + pushes feature/<STORY-KEY>-<slug> from development<br/>(and in each in-scope member) — no worktree yet, none is due
        GIT-->>Assigner: story branch
        loop stories-spec §19 3 — per feature
            Assigner->>JIRA: create <FEATURE-KEY> (Subtask, --parent <STORY-KEY>)<br/>--desc-file (its own scope and acceptance criteria)
            JIRA-->>Assigner: feature key
        end
        loop stories-spec §19 4 — per edge
            Assigner->>JIRA: issue link add <B> --blocked-by <A> (B depends on A)
        end
        Assigner->>Assigner: repos.sh story <STORY-KEY> --role assigner<br/>(every feature listed, in the order meant — a cycle is a mistake to fix now)
        Assigner->>JIRA: stories-spec §19 5 — "PR target branch: <story branch>. Worktree: ..." on every feature<br/>(blocked ones too) + "PR target branch: development. Story branch: ..." on the story
        Assigner->>GIT: stories-spec §19 6 — repos.sh advance <STORY-KEY> --role assigner<br/>cuts every feature the machine calls ready — branch from origin/<story branch> + push,<br/>parentbranch = story branch, worktree, provisioned with the story's members
        GIT-->>Assigner: did=cut … per feature (branch + worktree ready)
        Note right of Assigner: a blocked feature gets no branch yet — it is cut later,<br/>from the story's branch as it is then, once what it depends on has merged
    else A single issue (one cohesive change, and every hotfix)
        Assigner->>JIRA: Step 6A.1 — create the Task / Bug<br/>--desc-file (step 3 findings + step 4 acceptance criteria)
        JIRA-->>Assigner: issue key
        Assigner->>GIT: Step 6A.2-4 — create branch from the chosen base + git push -u origin<br/>(feature/ off development — hotfix/ off origin/main),<br/>set parentbranch config = BASE_BRANCH, add worktree
        GIT-->>Assigner: branch + worktree ready
        opt Step 6A.5 — member repos (repo_strategy = submodules)
            Assigner->>GIT: repos.sh provision in the new worktree<br/>(--add the in-scope members: cuts and pushes their issue branches)
        end
        Assigner->>JIRA: Step 6B — post "PR target branch: ... Worktree: ..." comment
    end
    Assigner->>JIRA: Step 7 — post report comment (on the issue, or the story)<br/>first line is the "Assignment report" marker the executor greps for
    deactivate Assigner

    Assigner-->>User: Step 7 — report (keys + links, scope and base path with reasons,<br/>branches, worktrees — for a story, its edges, repos.sh story's output and which features wait —<br/>plus the back-merge reminder on the hotfix path)
    Note over User,JIRA: Step 8 — no code, no commits, no PRs.<br/>Hand-off: cd into each worktree and run /jira-sdlc:jira-task-executor<br/>with no key argument (optionally with free-form notes) — phase 2 starts there
```

## What the diagram shows

- **Step labelling** — every node carries the step number
  `jira-task-assigner`'s own `SKILL.md` gives it, so the diagram and the
  skill can be read side by side. The assigner numbers **Discovery &
  healthcheck as its step 1**; phases 2 and 3 run the same check as an
  *unnumbered pre-step*, so their diagrams label it `Pre-step — Discovery & healthcheck` instead. The step, its name, and the `statuscheck.sh` call
  are identical in all three — only the `--role` argument, the rerun-hint
  override (the assigner and reviewer wrap the call in `STATUSCHECK_RERUN`,
  the executor doesn't) and each skill's own numbering differ, and the
  diagrams follow the skill rather than renumbering it.
- **Two preconditions step 1 judges for itself** — the `worktree` row never
  FAILs, and `worktrees_dir` FAILs only when the path isn't absolute, so the
  skill decides both rather than the script. The assigner requires the **main
  checkout**, stopping on a linked-worktree reading because it *creates*
  worktrees rather than running inside one, and it requires `<WORKTREES_DIR>`
  to already exist — a missing one reads WARN, and the skill stops to ask
  rather than `mkdir`ing it, since the convention may have changed.
- **Participant routing** — the assigner is the orchestrator between
  three parties. **GIT** owns repo state (the pre-branch
  `fetch`/`pull --ff-only`, branch creation, the
  `branch.<branch>.parentbranch` git config entry, the push, and
  `git worktree add` — for a story, all of it through `repos.sh cut`). **JIRA**
  owns issue state (creating the single issue, or the story and its features —
  each feature carries its parent link — linking a story's edges, and posting
  the durable `PR target branch` comment). Everything else (the healthcheck,
  reading the branch context off its rows, investigating the codebase,
  deciding scope, resolving `ASSIGNEE_EMAIL`, and reading a story's state with
  `repos.sh story`) stays inside the assigner.
- **The branch context is read once, by the healthcheck** — step 2 judges
  the `branch` row step 1 already produced rather than asking GIT again;
  `SKILL.md` says so explicitly ("the script already ran
  `git branch --show-current`; don't re-run it"). The same is true of
  `get_assignee_email.sh` (step 6A), which only reads `.jst/` config — it
  makes no Jira call, so it is drawn as a self-call, not a JIRA arrow.
- **Refresh before branching (step 6)** — both paths `git fetch origin`
  first; only planned work also runs `git pull --ff-only origin <BRANCH_FROM>`,
  because the hotfix path cuts from the freshly fetched
  `origin/<PRODUCTION_BRANCH>` and a pull there would only move whichever
  branch happens to be checked out.
- **Two identities, and they are not the same one** — there is no login
  step: every Jira call carries `--role assigner` and authenticates on that
  credential per request, so Jira records the assigner as the `creator` and
  `reporter` of every issue
  here — both are derived from the authenticated account, no flag needed.
  But each issue is **assigned to the executor** (`get_assignee_email.sh`
  → `--assignee` on every create, the issue or story *and* each feature), because the
  executor is who will pick it up — and phase 2 *refuses* an issue that
  isn't assigned to it. So the board reads correctly end to end: filed by
  the assigner, owned by the executor. Both identities come from that role's
  own required credential pair — there is no default account either can fall
  back to. See
  [`plugins/jira-sdlc/skills/_shared/project-config.md`](https://github.com/kantorv/jira-sdlc-tools/blob/main/plugins/jira-sdlc/skills/_shared/project-config.md).
- **Investigate + clarify loop** — the main place the user is asked
  anything by `jira-task-assigner`; questions persist until scope,
  acceptance criteria, and priority are settled, and the answers are then
  written into the issue description at step 6A.1 rather than left in chat.
  It is not the only place, though. Six other points can put a question to
  the user, none of them drawn as this loop: an empty `$ARGUMENTS` (asked for
  before anything runs, the healthcheck included), a `worktrees_dir` row that
  read WARN, the branch-context "ask otherwise" path, the single-issue-or-story
  question below, a `git pull --ff-only` that exits on real divergence at
  step 6, and the hotfix confirmation below — which carries a seventh of its
  own, the `production_branch`-unset stop.
- **A story is the user's call (step 5A)** — the first `opt` after step 5.
  When the investigation finds *logically different* pieces, the assigner
  shows the proposal — each feature and the repos it touches, each edge
  ("B depends on A", and why B needs A's code to start), and which features
  run in parallel — and asks one closed question (`AskUserQuestion`; a
  headless run ends on the question and the reply comes back as a revision):
  a single issue, or that story. Pieces that must run in sequence can be
  split now, because the edge carries the order; a single cohesive change is
  never split just to offer a story. An edge is proposed only when B needs A's
  result to start — two features that merely *might* touch the same files run
  in parallel and meet in the story's branch, where a conflict goes through
  the usual conflict handling. Only a **certain** overlap (both add a database
  migration, both add strings to the same catalog) may be offered as a
  suggestion to wait.
- **The hotfix path has an explicit user gate (step 5C)** — the second `opt`
  after step 5. The assigner takes it *only* when the user deliberately asked for
  an emergency production fix; urgency wording ("urgent", "asap",
  "blocking") is not that signal, and even on deliberate wording it names
  the path and waits for a yes before creating anything. A false positive
  points a PR at production, shipping code that never sat in staging — which
  is why this is a gate rather than an inference. The `opt`'s note carries
  all three of 5C's stop conditions — the gate itself (no yes → create
  nothing) plus two that fire independently of the answer: a hotfix whose
  `production_branch` row read `unset` (don't invent the name of the branch
  you're about to target), and standing on the production branch when the
  decision turns out to be planned work (continuing would cut tomorrow's
  feature from production). The note adds the two scope limits: a hotfix is
  always a single issue — splitting an emergency into a story serializes the
  fix behind a set of PRs, and work too big for one branch isn't a patch — and
  with member repos in scope the hotfix path isn't supported yet (each
  member's production branch isn't modelled). Two more hotfix-only obligations land later and
  aren't drawn as nodes: step 6 confirms the `PR target branch` comment
  actually posted (the base resolver's last fallback is
  `<DEFAULT_BASE_BRANCH>`, so a hotfix that lost its comment reads as
  ordinary planned work to a later session), and step 7's report has to say
  the fix still needs to reach `<DEFAULT_BASE_BRANCH>` after it lands on
  production, or the bug returns with the next sprint release.
- **Scope decision first** — the assigner settles scope and the issue type
  (`alt A story / else A single issue`). The type follows the scope: a story
  is a `Story` whose features are `Subtask`s — `Story` means that container,
  never a size label — and a single issue is a `Bug` for a defect, a `Task`
  for anything else, whatever its size.
- **The base decision rides along with scope** — planned work (the
  default) branches `feature/` off `development`, while an *explicitly
  requested* emergency production fix branches a single `hotfix/` off
  `origin/main` ([SDLC.md](../process/SDLC.md) §4). Because it cuts from the
  fetched remote ref rather than checking production out, the hotfix works
  the same whether you invoke it from `development` or from `main` — `main`
  is a permitted start state, never a required one, and step 5C stops if it
  turns out to be planned work. Either way the story arm is always the
  planned path, and the two never mix within a run.
- **A single issue: the steps by hand** — step 6A creates the issue, cuts its
  branch from `<BRANCH_FROM>` and pushes it, records
  `branch.<branch>.parentbranch` = `<BASE_BRANCH>` (never `<BRANCH_FROM>` — on
  the hotfix path `gh` can target `main` but not `origin/main`), and adds its
  worktree; with member repos it then runs `repos.sh provision` inside the new
  worktree, which checks every member out (and, with `--add`, cuts each
  in-scope member's issue branch). Step 6B posts the
  `PR target branch: ... Worktree: ...` comment — the durable source of truth
  the executor and reviewer read later, and on the hotfix path a load-bearing
  one: the step confirms it posted.
- **A story: the steps in `stories-spec.md` §19, through `repos.sh`** — after
  the same fetch and pull, step 6 follows `_shared/stories-spec.md` §19
  (*Planning a story*, *Creating it*) in place of 6A–6C. `repos.sh cut` on the
  story cuts and pushes its branch, `feature/<STORY-KEY>-<slug>`, from
  `development` — in the workspace and in every in-scope member — and gives it
  no worktree: the story's worktree comes only when every feature has merged,
  for its QA and its one landing. Each edge becomes a Jira `Blocks` link
  (`issue link add <B> --blocked-by <A>`), and `repos.sh story` must then list
  every feature in the order meant — the story machine is the one place
  readiness is computed, never re-derived by hand. Every feature, blocked ones
  included, gets a `PR target branch: <story branch>.` comment, and the story
  one naming `development` and its own branch. Then `repos.sh advance` on the
  story cuts each feature the machine calls `ready`: a branch from the latest
  `origin/<story branch>`, pushed, `parentbranch` = the story's branch, and a
  worktree provisioned with the story's members. A **blocked** feature gets
  nothing yet — its branch is cut later, from the story's branch as it is
  then, when what it depends on has merged (`advance` again: the web app's
  read, the reviewer once a feature merges, or by hand), so it never starts on
  code that lacks its blockers and is never stacked on another feature's
  branch.
- **The final report is durable too** — before `deactivate Assigner`,
  the report goes to JIRA as a comment on the top-level issue (the single
  issue, or the story) in addition
  to the chat reply to the user, so a later phase (or a fresh session)
  can recover it without relying on chat history. Its first line is the
  literal `Assignment report` marker, which is how phase 2's step 4 finds
  it among the issue's other comments.
- **Step 8 is the hand-off, and it is a real step** — the assigner
  deliberately stops short of writing any code, commits, or PRs, and ends
  by pointing the user (or one subagent per worktree) at
  `/jira-sdlc:jira-task-executor`, run from inside each worktree with **no
  key argument** — optionally with free-form prose notes for that run. Also
  out of scope here: a story's blocked features, its worktree and its landing,
  which come later through the story machine (`repos.sh advance`), the
  reviewer and the user's **Land**. That closing note
  is where phase 2's diagram picks up.

## Related

- [Phase 2 — Implement](TASK-LIFECYCLE-PHASE-2.md)
- [Phase 3 — Review & landing](TASK-LIFECYCLE-PHASE-3.md)
- [jira-task-assigner SKILL.md](https://github.com/kantorv/jira-sdlc-tools/blob/main/plugins/jira-sdlc/skills/jira-task-assigner/SKILL.md)
