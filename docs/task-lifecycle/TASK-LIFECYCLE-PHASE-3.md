---
slug: /task-lifecycle-phase-3
sidebar_position: 4
sidebar_label: Phase 3 · Review
---

# Task Lifecycle — Phase 3: Review & landing

Phase 3 of the task lifecycle, run by the **`jira-task-reviewer`** skill.
Triggered from an issue's own worktree (branch-derived key, no key
argument) once its executor has opened the PRs and moved the issue to
`<STATUS_IN_REVIEW>`.

**The reviewer only reviews and records.** Its verdict is the `jsw/review`
commit status it posts on the exact head commits it read
(`repos.sh record review`); the review report it writes on the PR and on the
Jira issue is the readable narrative, and nothing parses it. It never merges,
never lands and never moves an issue to `<STATUS_DONE>`, nor asks to: one merge
decision, the user's (or the web app's, under the user's grant), covers the
set, and Done is the user's click (or their automation's).

**Scope is set by the worktree you stand in, and there is one track.** Step 1
reads what kind of issue the branch's key is; every kind then asks the story
machine where it stands (`repos.sh next <RUN-KEY>`) and does what its answer
says:

- **A single issue** (no parent, no sub-tasks) — its PRs are reviewed against
  its base. Approved, it needs no re-run: the user merges it, and once it has
  merged the machine says it is ready for Done.
- **A story's feature** (it has a parent) — reviewed exactly like a single
  issue whose base is the **story's branch**. Every Jira comment lands on the
  feature. Its merge into the story's branch is what unblocks the features
  that depend on it, and the machine's `advance` cuts them.
- **The story** (it has sub-tasks) — its own branch is reviewed only once
  every feature has merged and the story has passed its QA gate. Then the
  reviewer opens the story's PRs into its base and reviews them as a single
  issue's: a review of the whole, since each feature's diff was reviewed
  already. Landing it is the user's **Land**.

The story process is
[`_shared/stories.md`](https://github.com/kantorv/jira-sdlc-tools/blob/main/plugins/jira-sdlc/skills/_shared/stories.md),
and the machine it runs on is
[`_shared/stories-spec.md`](https://github.com/kantorv/jira-sdlc-tools/blob/main/plugins/jira-sdlc/skills/_shared/stories-spec.md).
With **member repos** (`repo_strategy` = `submodules`) an issue's PR set is
one PR per member it touches, plus the workspace's own PR when it has commits
of its own; once the member PRs have merged, moving the workspace's member
pointers is the lander's, never the reviewer's
([Submodules](../submodules/SUBMODULES.md)).

The diagram surfaces the two systems the reviewer drives as their own
swimlanes — **GIT** (repo and PR state: `git fetch origin --prune`,
`repos.sh since` for a PR whose approval is on an older commit, fetching PR
diffs, the review report as a `gh pr review --comment --body-file` comment,
opening a story's PRs with `repos.sh open-prs`, a merged feature's
`repos.sh advance` (the cuts it makes), and the verdict itself,
`repos.sh record review`) and **JIRA** (issue state: fetching the run's issue,
the reject → In Progress transition and the one run-level report comment) —
so the full interaction reads `User ↔ Reviewer ↔ GIT ↔ JIRA` left to right.
The two pre-flight scripts (`ensure_local_env`, `statuscheck`), `pr_base.sh`
and the story machine's reads (`repos.sh next`, `repos.sh story`) are drawn as
self-calls because they **neither mutate GIT nor JIRA state** — not because
they stay local. Only `ensure_local_env` does: the healthcheck *probes* both
credentials over the network (`GET /myself` for Jira, `GET /repos/…` for
GitHub), `pr_base.sh`'s second source is the issue's own `PR target branch:`
**Jira comment**, and `next` reads one Jira search and one GraphQL query per
repo. None of them touches `gh`'s own login either: every `gh` call goes
through `gh.sh`, which hands the project's PAT to that one command (JST-331),
so `~/.config/gh` is the same after a run as before it.

## Sequence diagram

```mermaid
sequenceDiagram
    actor User
    participant Reviewer
    participant GIT
    participant JIRA

    Note over User,JIRA: Phase 3 — Review<br/>(one track — scope follows the worktree: a single issue, a story's feature, or the story itself)
    User->>Reviewer: cd worktree-<RUN-KEY>, invoke /jira-task-reviewer (no key arg, optional free-form notes)

    activate Reviewer
    Reviewer->>Reviewer: Pre-step — ensure_local_env.sh<br/>(credentials file exists — there is no login step)
    Reviewer->>Reviewer: Pre-step — Discovery & healthcheck<br/>statuscheck.sh --role reviewer<br/>(worktree · branch · issue_key · parent_branch · repo_strategy · gh_auth ·<br/>jira_auth probes the reviewer credential — any FAIL → stop)
    Note right of Reviewer: not a linked worktree, or not a feature/ or hotfix/ issue branch → stop.<br/>Every Jira write below authenticates per-request as the reviewer
    Reviewer->>GIT: Step 1 — git fetch origin --prune
    Reviewer->>JIRA: Step 1 — fetch <RUN-KEY> from the branch key<br/>(summary, description, issuetype, status, parent, subtasks)
    JIRA-->>Reviewer: issue fields
    Reviewer->>Reviewer: Step 1 — resolve <BASE_BRANCH><br/>pr_base.sh --role reviewer --parent-key <PARENT_KEY, empty when none>
    Note right of Reviewer: git-config · jira-comment → proceed · branch-search · env-default → proceed, flag it ·<br/>unresolved → ask · a hotfix/ branch resolving to the default base →<br/>the env default fired on a production fix → stop and ask which base is right
    Note over Reviewer: Step 1 — what kind of issue it is<br/>no parent, no subtasks → a single issue ·<br/>a parent → a feature of that story, <BASE_BRANCH> = the story's branch ·<br/>subtasks → the story itself

    Reviewer->>Reviewer: Phase check — repos.sh next <RUN-KEY> --role reviewer<br/>(the story machine: one Jira search, one GraphQL query and one fetch per repo)
    Note right of Reviewer: state= · action= · who= · code= · reason= + one row per repo:<br/>its PR, the PR's state, its head, the jsw/review status on that head, CI

    alt unknown — Jira or GitHub couldn't answer completely
        Reviewer-->>User: read again — never read as "no PR"
    else stopped · blocked · ready — a case for the user, a feature still waiting, or no branch yet
        Reviewer-->>User: relay code= and reason= — no review, never open a second PR
    else in-progress — no PR yet, or changes requested and no head moved since
        Reviewer-->>User: "the executor's turn" — the reviewer runs once the executor has pushed and opened the PRs
    else conflict — a refresh found a real conflict with the base
        Reviewer-->>User: reason= (the repo and its files) as the finding — no review<br/>(resolving is the executor's or a human's, then a resolution review)
    else a story before its QA gate — collecting · refresh · qa · failed
        Reviewer-->>User: the story's state and its next action, by whom — nothing to review yet<br/>(features are reviewed from their own worktrees)
    else action review — in-review, or a story past its QA gate with no PRs yet
        opt a story past its QA gate, no PRs yet
            Reviewer->>GIT: repos.sh open-prs --title "<STORY-KEY>: <summary>" --base <BASE_BRANCH><br/>(the story's PRs — one per repo with commits · the body links the story and lists its features)
            GIT-->>Reviewer: one row per PR — created, with its URL
        end
        loop Step 3 — per OPEN PR of the set (sequential, one pass — the issue's own, or each member's)
            Note over Reviewer: Step 3a — its row's review column: success on its head, no re-review asked →<br/>"already approved", next PR (in an app run, only a record naming an app run counts)
            alt an approval on an older commit, only conflict-resolving merges since
                Reviewer->>GIT: Step 3a — repos.sh since --branch <BRANCH> --repo <repo> --commit <the approved commit>
                GIT-->>Reviewer: verdict=resolution-review
                Note over Reviewer: the resolution review (resolution-review.md) in place of 3b–3d:<br/>each resolved hunk, against both sides' intent
            else no record · a failure · other commits since · or the notes ask for a re-review
                Reviewer->>GIT: Step 3b — gh.sh pr diff <n> -R <slug>
                GIT-->>Reviewer: diff
                Reviewer->>Reviewer: Step 3c — six dimensions (correctness • patterns • scope •<br/>regressions • tests • hygiene) + 7 consistency across member repos<br/>+ 8 QA, when a QA report is given
                alt APPROVE
                    Reviewer->>GIT: Step 3d — gh.sh pr review --comment --body-file — the report<br/>(S-APPROVED · R-MEMBER-APPROVED on a member PR)
                else REQUEST_CHANGES
                    Reviewer->>GIT: Step 3d — gh.sh pr review --comment --body-file — the report with its file:line findings<br/>(S-CHANGES-REQUESTED · R-MEMBER-CHANGES-REQUESTED on a member PR)
                    Reviewer->>JIRA: Step 3d — transition <RUN-KEY> → <STATUS_IN_PROGRESS>
                    Note over Reviewer: remember the PR as blocked, continue to the next one
                end
            end
        end
        Reviewer->>GIT: Step 4 — repos.sh record review approved|changes-requested --role reviewer<br/>(jsw/review success or failure on each head this worktree has checked out —<br/>approved only when every PR of the set was)
        GIT-->>Reviewer: recorded= per head · record= (error= → relay it and stop:<br/>code pushed since the review is code no review read)
        Reviewer->>Reviewer: Step 4 — repos.sh next <RUN-KEY> again → the next step<br/>(unknown right after the record is GitHub catching up — read again)
        Note over Reviewer: Step 4 — the run's outcome: S-APPROVED · S-CHANGES-REQUESTED ·<br/>with member PRs, R-MEMBERS-APPROVED (with the merge order) · R-SOME-BLOCKED
    else approved · merging — a jsw/review success covers the heads, the merge is the user's
        Note over Reviewer: already approved — no review unless the notes ask for one<br/>(then as action review) · the report lists the PRs to merge, in order
    else landing — every member PR merged, the workspace's pointers not landed yet
        Note over Reviewer: Step 5 — the lander's (repos.sh next: landing, land, script), never this run's:<br/>R-MEMBERS-MERGED with next's reason
    else merged — the set merged and reachable from its base
        Note over Reviewer: S-MERGED (R-COMPLETE with members) — notice=ready-for-done, no review
        opt a feature
            Reviewer->>Reviewer: repos.sh story <STORY-KEY> --role reviewer<br/>(the story's state · its features · what still waits)
            Reviewer->>GIT: repos.sh advance <STORY-KEY> — what is due by script, if the merge's own advance left any<br/>(did= lines: each feature that became ready cut, from the story's branch as it is now · at qa, the story's worktree)
        end
    end

    Note over Reviewer,JIRA: unknown · stopped · blocked · ready · in-progress · conflict · a story before its QA gate ended at their chat line above —<br/>every other arm goes on to step 6
    Reviewer->>JIRA: Step 6 — the one run-level report, on <RUN-KEY> (a feature's on the feature, never the story)<br/>exactly one outcome + next's state and action (+ the Story section for a merged feature)
    Reviewer-->>User: Step 6 — the same report in chat, with its Next step
    Note over Reviewer,User: Step 7 — merging and Done are the user's: no question asked ·<br/>headless, approved: the PRs listed in order · "you merge" → user.sh merge <RUN-KEY>, behind the permission prompt
    deactivate Reviewer

    Note over User,JIRA: After the run — one merge decision covers the set, never the reviewer's:<br/>the app's landing queue (Merge, or jsw merge) or headless user.sh merge <RUN-KEY> (a story: user.sh land <STORY-KEY>) runs repos.sh merge —<br/>the member PRs a jsw/review success covers · the lander (repos.sh land: the pointers as one commit, jsw/land, the landing PR) ·<br/>the landing PR's checks · the landing PR, merged last · a single repo: the PR's merge is the landing · then "ready for Done", the user's click
```

## What the diagram shows

- **Step labelling** — every node carries the step number
  `jira-task-reviewer`'s own `SKILL.md` gives it, sub-steps included
  (`Step 3a`, `Step 3d`). `ensure_local_env.sh` and **Discovery &
  healthcheck run before step 1 and are unnumbered in the skill**, so they
  are labelled `Pre-step` here, exactly as in phase 2; the **phase check** is a
  section of its own after step 1, labelled as such. Phase 1 runs the same
  healthcheck but numbers it *its* step 1, so its diagram reads
  `Step 1 — Discovery & healthcheck`. The step and its name are identical
  across all three phases, and so is the `statuscheck.sh` call apart from its
  required `--role` — `assigner`, `executor` and `reviewer` respectively,
  since auth is role-scoped and the script has no default credential.
- **One track, three kinds of issue** — step 1 reads `fields.parent` and
  `fields.subtasks`: neither → **a single issue**; a parent → **a feature**,
  whose `<BASE_BRANCH>` is the story's branch; sub-tasks → **the story**. All
  three run the same phase check, review loop (step 3, 3a included), record
  (step 4) and report (step 6). Nothing here collects several issues' PRs into
  one review: each feature is reviewed from its own worktree, and the story's
  PRs, into its base, are the only thing reviewed from the story's.
- **Participant routing** — the reviewer orchestrates three parties.
  **GIT** owns repo/PR state: the opening fetch, `repos.sh since`, fetching
  PR diffs, the report comment (`gh pr review --comment --body-file`), the
  story's PRs (`repos.sh open-prs`), `repos.sh advance`'s cuts after a
  feature merged, and the verdict, `repos.sh record review`, a commit status
  on each head. **JIRA** owns issue state: fetching
  `<RUN-KEY>`, the reject → `<STATUS_IN_PROGRESS>` transition and the one
  step-6 report; never a `<STATUS_DONE>` move. The story machine's reads
  (`repos.sh next`, `repos.sh story`) read both and change neither, so they
  are self-calls.
- **Resolving the base** — `pr_base.sh` (a self-call) gets `<PARENT_KEY>`,
  empty for a top-level issue. Its sources, in order: the `parentbranch` git
  config the assigner (or `repos.sh cut`) wrote — the phase-1 → phase-3
  thread, and for a feature the story's branch — then the issue's
  `PR target branch:` Jira comment, then, for a feature only, a search for the
  story's branch, then the env default, reachable only for a top-level issue
  (a single issue, or the story itself). `branch-search` and `env-default`
  proceed but are flagged in the report; `unresolved` is a question. A
  top-level `hotfix/` branch that resolves to the default base means the env
  default fired on a production fix, so the run stops and asks which base is
  right.
- **The phase check is the story machine's answer, `repos.sh next`** — one
  answer for every kind of issue, read in full every time (one Jira search,
  one GraphQL query and one fetch per repo, an Actions read per head a
  declared CI gate rules on), with the state and the next action as fields
  (`state=`, `action=`, `who=`, `code=`, `reason=`) and one row per repo of
  the set: its PR, the PR's state, its head and the `jsw/review` status on
  that head. The reviewer routes on those fields and never re-derives them;
  the contract is
  [`contracts/repos-next.txt`](https://github.com/kantorv/jira-sdlc-tools/blob/main/plugins/jira-sdlc/skills/_shared/contracts/repos-next.txt).
  It replaced `repos.sh gate` and `repos.sh plan`, two machines over the same
  branches that could disagree. It covers every repo of the set — a single
  repo is a set of one — which statuscheck's `current_pr` row (the root repo
  only) can't, and a hand-typed `gh pr list` is no better, because `gh`
  answers a filter that misses with `[]`, not an error. Its answer decides the
  run: `unknown` → read again, never "no PR"; `stopped` (a closed PR, an
  off-base one, commits with no PR, a half-merged set whose head moved, an
  invalid record, …: `code=` says which), `blocked` (a feature waiting on
  what it depends on) and `ready` (no branch yet) → relayed, no review;
  `in-progress` → the executor's turn (no PR yet, or changes requested and
  no head moved since); `conflict` → `reason=` is reported as the finding, with no
  review, and resolving it is the executor's or a human's; a story before its
  QA gate (`collecting`, `refresh`, `qa`, `failed`) → its state and action,
  nothing to review; action `review` → the step-3 loop on the open PRs;
  `approved` / `merging` → already approved, the merge is the user's;
  `landing` → the lander's (step 5); `merged` → the step-6 report with
  S-MERGED (R-COMPLETE with members).
- **The reviewer carries its own Jira identity on every call** — there is no
  login step to run first. `jira.sh` / `jira.ps1` authenticates
  **per-request** as `--role reviewer`, picking that role's `email:token`
  pair for the one call, so every canonical report and every reject-path
  transition is attributed to the reviewer's Jira account. Nothing is stored
  and no account is "active", which is why a reviewer run can overlap a
  phase-2 executor run without either one displacing the other's
  credentials. See
  [`plugins/jira-sdlc/skills/_shared/project-config.md`](https://github.com/kantorv/jira-sdlc-tools/blob/main/plugins/jira-sdlc/skills/_shared/project-config.md)
  and
  [`plugins/jira-sdlc/skills/_shared/jira-api-reference.md`](https://github.com/kantorv/jira-sdlc-tools/blob/main/plugins/jira-sdlc/skills/_shared/jira-api-reference.md)
  §9.
- **The verdict is a record, not a line of text (step 4)** — once the loop is
  done, the reviewer records the set's verdict with
  `repos.sh record review <approved|changes-requested>`: `approved` only when
  every PR of the set was approved, else `changes-requested`. The script posts
  the `jsw/review` commit status on each open PR's head, each the head this
  worktree has checked out: `success` for approved, `failure` for changes
  requested, its description naming the run
  (`v1 approved · reviewer · run app:<id>` in a web-app run,
  `run session:<id>` headless). GitHub binds a status to its commit, so new
  code has none: an approval never covers commits pushed after it. A status
  counts only when its version is known, its state agrees with its
  description and the project's bot account posted it; anything else reads
  invalid (`stopped code=record-invalid`), and the web app also checks that
  an `app:` record names a reviewer run it started for that issue. The script
  refuses a head this worktree hasn't checked out (code pushed since the
  review is code no review read), and right after it posts, `next` can still
  read the old status: `unknown`, read again. The contract is
  [`contracts/record-review.txt`](https://github.com/kantorv/jira-sdlc-tools/blob/main/plugins/jira-sdlc/skills/_shared/contracts/record-review.txt).
  The story machine, the web app and `user.sh merge` all read this record;
  none of them reads the report.
- **Idempotent review (step 3a)** — before reviewing a PR, the reviewer reads
  its row of `next`: a `jsw/review` success on the PR's current head is an
  approval that still covers it, so the PR is reported as already approved
  and skipped, *unless* the run's notes ask for a re-review, the manual
  override. In a run the web app started, only a record naming an app run
  counts: a headless (`session:`) one is reviewed and recorded again. A head
  with no record, or a failure, is reviewed. When an approval sits on an
  older commit of the PR, `repos.sh since` reads every commit pushed since:
  only conflict-resolving merges (the rest clean merges of the base) → the
  **resolution review** (`_shared/resolution-review.md`), which checks what
  each merge did against both sides' intent instead of re-reading the whole
  diff; a plain commit, a rebase or force push, or a merge carrying edits of
  its own → a full re-review, since calling those approved would let code no
  review read merge. A verified clean refresh needs neither: the machine
  re-posts the approval on the refreshed head itself (`kept over a clean refresh of <the old head>`).
- **The report goes through `--comment --body-file`** — in this plugin's
  default deployment the executor and reviewer share one `gh` account, and
  GitHub blocks an author from approving *or* requesting changes on their own
  PR, so the report is a review comment, never a review state. It is the
  readable account of the review — the findings, the dimensions, the merge
  order — for the people and the executor that read it; it decides nothing.
- **Single pass, continue on rejection** — the PRs in the set are reviewed
  **in order, one at a time**, and each report is posted immediately. A
  rejected PR is recorded as blocked, its issue goes back to
  `<STATUS_IN_PROGRESS>`, and the loop goes on to the next PR, so the step-6
  report shows the whole set's state. The one record (step 4) comes after the
  loop.
- **The review criteria** — six dimensions on every diff (correctness,
  pattern consistency, no scope creep, no obvious regressions, test coverage,
  build hygiene), all of which must pass to approve, except where a dimension
  carves out its own exception (trivial scope creep is flagged, not
  blocking). Two more apply when they can: **consistency across the set**
  when it spans member repos — an interface one PR changes is matched on the
  other side, and the report states the merge order — and **QA** when a QA
  report is given (a `qa-report=` line in the notes), judging the plan as
  well as the report, where a `fail` is a finding to weigh rather than an
  automatic rejection.
- **A rejection goes back to the executor** — the reviewer records
  `jsw/review` failure on the heads, the issue goes back to
  `<STATUS_IN_PROGRESS>` (3d's transition; `repos.sh advance` reconciles it
  too, so a run that stopped between the two leaves nothing stale), and `next`
  reads `in-progress`, action `execute`, the model's. The executor re-runs
  from the same worktree, reads the findings in the reviewer's report, fixes
  and pushes; a head that moved carries no record, so `next` reads
  `in-review` again as soon as one head of the set moved (a fix rarely
  touches every repo: the others keep the failure until the next review
  records on every head), and the reviewer re-runs.
- **A single issue is one-and-done** — approval posts the final report
  (S-APPROVED, step 6) and needs no reviewer re-run; merging and
  `<STATUS_DONE>` are the user's (step 7). Only a rejection
  (S-CHANGES-REQUESTED) needs a re-run after fixes.
- **Landing is the lander's, never the reviewer's (step 5)** — one merge
  decision covers the set: the web app's landing queue (Merge, or `jsw merge`)
  or, headless, the user's `user.sh merge <KEY>` (`user.sh land <STORY>` for a
  story) runs `repos.sh merge`. With member repos it merges the member PRs a
  `jsw/review` success covers, each pinned to its head, in the project's
  member order; runs the lander, `repos.sh land <KEY>`, which writes the
  members' new pointers as one commit on the workspace's issue branch (no
  checkout), posts `jsw/land` on it and opens the landing PR (the workspace's
  own PR when it has one); waits for the landing PR's checks (the landing
  queue waits; headless, a pending check stops the command, to run again once
  it passes); and merges the landing PR last. The lander's commit needs no
  review: `repos.sh land --check` proves it by its rule
  ([the lander](../submodules/repos-sh.md#the-lander)). In a single repo
  there is no lander: the PR's merge is the landing. A reviewer run that finds
  the set at `landing` (member PRs merged, pointers not landed yet) reports
  **R-MEMBERS-MERGED** with `next`'s reason and exits.
- **A story's feature** — reviewed, recorded and merged like a single issue
  against the story's branch; with members, the lander lands its pointers on
  the story's branch. Its merge (`user.sh merge`, or the landing queue) runs
  the machine's `advance` at once: it cuts the features that became ready —
  each from the story's branch **as it is now**, with the merged feature in
  it — and, once every feature has merged, moves the story on (its refresh,
  then QA). A reviewer run that finds the feature `merged` reads the story
  (`repos.sh story <STORY-KEY>`), runs `repos.sh advance` for whatever is
  still due by script, and puts both in the report's `### Story` section: the
  story's state and features, each feature cut with its worktree and the
  executor command for it (at `qa`, the story's worktree), or `advance`'s
  `error=` line. The step-6 report lands on the feature, never on the story.
- **The story's own worktree** — the story reads its layer-2 state until it
  has passed its QA gate: `collecting` (features still open), `refresh`
  (`development` not in yet), `qa` (the story's QA, one run per feature's QA
  plan, in the story's worktree; [QA](QA.md)) or `failed` (a failed round
  waiting for the user's fixes feature). None is the reviewer's: it reports
  the state and its next action, and stops. Past the gate, the story is its
  own branch's layer-1 state, and with no PRs yet its action is `review`: the
  reviewer opens the story's PRs with `repos.sh open-prs` against the story's
  base — one PR in a single repo; with members, one per member with commits,
  the workspace's own PR being the story's landing PR — with a body that links
  the story and lists its features, then reviews them. That review is of the
  **whole**: integration across the features, anything that only shows when
  they combine, and the story's QA report (dimension 8) when there is one —
  each feature's own diff was reviewed already. Approved, the story's merge is
  its **Land**, the user's: the app's Land button (or its `land-story` grant),
  or headless `user.sh land <STORY>`.
- **One report body, posted where it is needed** — 3d and 6 emit *the same*
  canonical review report, filled from `_shared/templates/review-report.md`.
  A per-PR emission (3d) goes to GitHub as a review comment, scoped to that
  PR; Jira gets no per-PR comment. Step 6 is the run-level render — the whole
  set in its `### Pull Request Summary`, the record it posted in its
  `### Verdict recorded`, `next`'s state and action in its `### Next step` —
  posted to chat and as the single Jira comment on `<RUN-KEY>`, with a
  `### Story` section for a merged feature.
- **No automatic status transitions** — the only transition the reviewer
  performs is 3d's reject: the run's issue → `<STATUS_IN_PROGRESS>`, on a
  rejected PR of its own or a rejected member PR. `repos.sh advance`
  reconciles In Progress and In Review with what the machine reads; nothing
  moves an issue to Done.
- **Merging and Done are the user's (step 7)** — the reviewer never merges
  and never moves an issue to `<STATUS_DONE>`, and asks about neither
  (stories-spec D9). Headless, approved, its report lists the PRs in their
  merge order (the member PRs first, the workspace's landing PR last); the
  user merges on GitHub, or says "you merge" and the session runs
  `user.sh merge <RUN-KEY>`, which asks the user's permission (the project's
  "always ask" rule) and merges only what a `jsw/review` success covers, in
  that order. Inside a web-app run it refuses: there the landing queue merges.
  Once merged, the machine says the issue is ready for Done
  (`notice=<KEY> ready-for-done`); moving it there is the user's click, or
  their project's automation.
- **A Jira report is posted exactly when an outcome block is rendered** —
  step 6 picks exactly one outcome from the catalogue in
  `_shared/templates/review-report.md`: the issue's own PR — S-APPROVED,
  S-CHANGES-REQUESTED, S-MERGED; across member repos, run-level —
  R-MEMBERS-APPROVED, R-SOME-BLOCKED, R-MEMBERS-MERGED, R-COMPLETE; and the
  two per-PR blocks for a member PR's 3d comment, R-MEMBER-APPROVED and
  R-MEMBER-CHANGES-REQUESTED. They fit every kind of issue: a single issue
  merges into its base, a feature into the story's branch, the story into its
  own base. The exits that review nothing surface their state to the user in
  chat and post no outcome to Jira: `next`'s `unknown`, `stopped`, `blocked`,
  `ready`, `in-progress` and `conflict` (a story before its QA gate gets a
  plain Jira comment with `repos.sh story`'s lines, no outcome block), step 1's
  stop-and-asks (`source=unresolved`, a `hotfix/` branch on the default
  base), an `error=` from `repos.sh record review`, and a `gh` that is missing
  or whose PAT is rejected, which hands back the PR URLs instead.

## Related

- [Phase 1 — Plan](TASK-LIFECYCLE-PHASE-1.md)
- [Phase 2 — Implement](TASK-LIFECYCLE-PHASE-2.md)
- [Submodules — how one issue flows](../submodules/SUBMODULES.md)
- [jira-task-reviewer SKILL.md](https://github.com/kantorv/jira-sdlc-tools/blob/main/plugins/jira-sdlc/skills/jira-task-reviewer/SKILL.md)
