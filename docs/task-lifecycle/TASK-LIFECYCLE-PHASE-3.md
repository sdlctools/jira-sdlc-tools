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

**Scope is set by the worktree you stand in, and there is one track.** Step 1
reads what kind of issue the branch's key is, and every kind walks the same
phase check, review loop, landing and report:

- **A single issue** (no parent, no sub-tasks) — its PRs are reviewed against
  its base. Approved, it gets a final report: no re-run is needed, since
  GitHub-for-Jira moves it to `<STATUS_DONE>` on merge.
- **A story's feature** (it has a parent) — reviewed exactly like a single
  issue whose base is the **story's branch**. Every Jira comment lands on the
  feature. Once the feature's phase reads `merged`, the reviewer also reports
  the story's state (`repos.sh plan`), cuts the features that merge unblocked,
  and — when every feature has merged — the story's own worktree.
- **The story** (it has sub-tasks) — its worktree exists only once every
  feature has merged, for the final QA of everything together and the story's
  one landing into its base. The reviewer runs `repos.sh plan` first; when the
  story's PRs don't exist yet it opens them, then reviews them as a single
  issue's — a review of the whole, since each feature's diff was reviewed
  already.

Stories replaced the old "multistep" mode (a parent issue whose sub-task PRs
the reviewer collected into a parent PR): a multistep plan is a story without
edges. The story process is
[`_shared/stories.md`](https://github.com/kantorv/jira-sdlc-tools/blob/main/plugins/jira-sdlc/skills/_shared/stories.md).
With **member repos** (`repo_strategy` = `submodules`) an issue's PR set is
one PR per member it touches; once they have merged, the workspace's member
pointers are the lander's to move, never the reviewer's. The reviewer records
its verdict as the `jsw/review` commit status on each PR's head
(`repos.sh record review`) and never merges or lands
anything — that remains the user's deliberate step (or the web app's, under
its grant). When a run approved something, its last step (7) asks whether to
move the issue to `<STATUS_DONE>` and transitions it only on a yes.

The diagram surfaces the two systems the reviewer drives as their own
swimlanes — **GIT** (repo and PR state: `git fetch origin --prune`, resolving
this skill's own GitHub identity with `gh api user`, the phase check
`repos.sh gate`, the per-PR `3a` idempotency lookup and `repos.sh since`,
fetching PR diffs, `gh pr review --comment --body-file` with
`APPROVED —` / `CHANGES REQUESTED —` body-prefix verdicts, landing member PRs
with `repos.sh land`, opening a story's PRs with `repos.sh open-prs`, and
cutting branches and worktrees with `repos.sh cut`) and **JIRA** (issue state:
fetching the run's issue, the reject → In Progress transition, the one
run-level report comment, and the step-7 user-approved → Done transition) —
so the full interaction reads `User ↔ Reviewer ↔ GIT ↔ JIRA` left to right.
The two pre-flight scripts (`ensure_local_env`, `statuscheck`), `pr_base.sh`
and `repos.sh plan` are drawn as self-calls because they **neither mutate GIT
nor JIRA state** — not because they stay local. Only `ensure_local_env` does:
the healthcheck *probes* both credentials over the network (`GET /myself` for
Jira, `GET /repos/…` for GitHub), `pr_base.sh`'s second source is the issue's
own `PR target branch:` **Jira comment**, and `plan` reads Jira links and
GitHub PRs. None of them touches `gh`'s own login either: every `gh` call
goes through `gh.sh`, which hands the project's PAT to that one command
(JST-331), so `~/.config/gh` is the same after a run as before it.

## Sequence diagram

```mermaid
sequenceDiagram
    actor User
    participant Reviewer
    participant GIT
    participant JIRA

    Note over User,JIRA: Phase 3 — Review & landing<br/>(one track — scope follows the worktree: a single issue, a story's feature, or the story itself)
    User->>Reviewer: cd worktree-<RUN-KEY>, invoke /jira-task-reviewer (no key arg, optional free-form notes)

    activate Reviewer
    Reviewer->>Reviewer: Pre-step — ensure_local_env.sh<br/>(credentials file exists — there is no login step)
    Reviewer->>Reviewer: Pre-step — Discovery & healthcheck<br/>statuscheck.sh --role reviewer<br/>(worktree · branch · issue_key · parent_branch · repo_strategy · gh_auth ·<br/>jira_auth probes the reviewer credential — any FAIL → stop)
    Note right of Reviewer: not a linked worktree, or not a feature/ or hotfix/ issue branch → stop.<br/>Every verdict comment + reject transition below<br/>authenticates per-request as the reviewer
    Reviewer->>GIT: Step 1 — git fetch origin --prune
    Reviewer->>JIRA: Step 1 — fetch <RUN-KEY> from the branch key<br/>(summary, description, issuetype, status, parent, subtasks — never comment)
    JIRA-->>Reviewer: issue fields
    Reviewer->>Reviewer: Step 1 — resolve <BASE_BRANCH><br/>pr_base.sh --role reviewer --parent-key <fields.parent.key, empty when none>
    Note right of Reviewer: git-config · jira-comment → proceed · branch-search · env-default → proceed, flag it ·<br/>unresolved → ask · a hotfix/ branch resolving to the default base →<br/>the env default fired on a production fix → stop and ask which base is right
    Note over Reviewer: Step 1 — what kind of issue it is<br/>no parent, no subtasks → a single issue ·<br/>a parent → a feature of that story, <BASE_BRANCH> = the story's branch ·<br/>subtasks → the story itself

    opt the story's own worktree — stories.md § Reviewing
        Reviewer->>Reviewer: repos.sh plan <RUN-KEY> --role reviewer<br/>(story= · branch= · one line per feature · the story's own state)
        alt collecting — features still open
            Reviewer->>GIT: repos.sh cut <FEATURE> --role reviewer, per feature plan calls ready
            Reviewer->>JIRA: plan's lines and what was cut, a plain comment on the story (no verdict)
            Reviewer-->>User: the same — the run STOPS here<br/>(features are reviewed from their own worktrees)
        else qa — every feature merged, no PR into the story's base yet
            Reviewer->>GIT: repos.sh open-prs --title "<STORY-KEY>: <summary>" --base <BASE_BRANCH><br/>(the story's PRs — one per repo with commits, the workspace's pointers<br/>riding the landing PR · the body links the story and lists its features)
            GIT-->>Reviewer: one row per PR — created, with its URL
            Note over Reviewer: then on as landing
        else landing · merged — the story's PRs exist
            Note over Reviewer: on to the phase check, like a single issue
        end
    end

    Reviewer->>GIT: Phase check — repos.sh gate --branch <BRANCH> --base <BASE_BRANCH>
    GIT-->>Reviewer: phase= · reason= · root= · members= + one row per PR, each with its slug<br/>(a row in state error is unknown, never none → stop, naming the repo)

    alt none — no PR in any repo yet
        Reviewer-->>User: "<RUN-KEY> has no PR yet — the reviewer runs once the executor opens one"
    else conflict — the branch conflicts with its base
        Reviewer-->>User: reason= (the repo and its files) as the finding — no review, no landing<br/>(resolving is a human's or an executor run's, never this run's)
    else stop — a CLOSED PR · an off-base one · a branch pushed with no PR · a gh error
        Reviewer-->>User: relay reason= and ask — never read as "no PR", never open a second one
    else review — the issue's PR is open (with members, the member PRs are)
        Reviewer->>GIT: Step 3 — gh.sh api user --jq .login → <SELF><br/>(resolved once, before the loop — not per PR)
        GIT-->>Reviewer: login
        Note right of Reviewer: gh missing, or its PAT missing or rejected →<br/>report the error and hand back the PR URLs
        loop Step 3 — per OPEN PR (sequential, one pass — the issue's own, or each member's)
            Reviewer->>GIT: Step 3a — my prior verdict comment on this PR? (author <SELF> + body prefix)
            GIT-->>Reviewer: none | "APPROVED —" | "CHANGES REQUESTED —"<br/>(the MOST RECENT verdict wins — a later one supersedes an earlier)
            opt most recent is "APPROVED —"
                Reviewer->>GIT: Step 3a — repos.sh since --branch <BRANCH> --repo <repo> --commit <its commit>
                GIT-->>Reviewer: verdict= approved | resolution-review | full | error
            end
            alt approved (nothing since, or only clean base merges) and no re-review asked
                Note over Reviewer: "already approved — waiting for manual merge" → next PR
            else resolution-review (conflict-resolving merges since)
                Note over Reviewer: the resolution review (resolution-review.md) in place of 3b–3d:<br/>each resolved hunk, against both sides' intent
            else none · "CHANGES REQUESTED —" · full · error · or the notes ask for a re-review
                Reviewer->>GIT: Step 3b — gh.sh pr diff <n> -R <slug>
                GIT-->>Reviewer: diff
                Reviewer->>Reviewer: Step 3c — six dimensions (correctness • patterns • scope •<br/>regressions • tests • hygiene) + 7 consistency across member repos<br/>+ 8 QA, when a QA report is given
                alt APPROVE
                    Reviewer->>GIT: Step 3d — gh pr review --comment --body-file<br/>"APPROVED — <summary>" (S-APPROVED · R-MEMBER-APPROVED on a member PR)
                else REQUEST_CHANGES
                    Reviewer->>GIT: Step 3d — gh pr review --comment --body-file<br/>"CHANGES REQUESTED — <summary>"<br/>(S-CHANGES-REQUESTED · R-MEMBER-CHANGES-REQUESTED on a member PR)
                    Reviewer->>JIRA: Step 3d — transition <RUN-KEY> → <STATUS_IN_PROGRESS><br/>(the actual workflow gate — the GitHub comment only records the verdict)
                    Note over Reviewer: remember the PR as blocked, continue to the next one
                end
            end
        end
        Note over Reviewer: Step 4 — the run's outcome: S-APPROVED · S-CHANGES-REQUESTED ·<br/>with member PRs, R-MEMBERS-APPROVED (with the merge order) · R-SOME-BLOCKED
    else land · review-landing — every member PR merged, the landing PR missing · open
        Reviewer->>GIT: Step 5 — repos.sh land --branch <BRANCH> --base <BASE_BRANCH> --title "<RUN-KEY>: <summary>"<br/>(moves each gitlink to its PR's merged commit, commits, pushes,<br/>opens the landing PR — or reuses the open one)
        GIT-->>Reviewer: pr= · base_merged= when it merged the base over pointer-only conflicts ·<br/>error= → relay it and stop
        Reviewer->>GIT: Step 5 — 3a idempotency on the landing PR, then repos.sh land --check
        GIT-->>Reviewer: one row per gitlink — ok, or failing
        alt every row ok
            Reviewer->>GIT: gh pr review --comment --body-file "APPROVED — <summary>"<br/>(R-LANDING-READY)
        else a failing row — that row is the finding
            Reviewer->>GIT: gh pr review --comment --body-file "CHANGES REQUESTED — <summary>"<br/>(R-LANDING-CHANGES-REQUESTED)
        end
    else merged — the issue's PR (or the landing PR) is merged
        Note over Reviewer: S-MERGED (R-COMPLETE for a landing PR) —<br/>GitHub-for-Jira already handled Done, no review
        opt a feature — stories.md § Reviewing
            Reviewer->>Reviewer: repos.sh plan <STORY-KEY> --role reviewer
            Reviewer->>GIT: repos.sh cut <FEATURE> --role reviewer, per feature that became ready<br/>(its branch from the story's branch as it is now + push, its worktree)
            opt the story's state reads qa — every feature merged
                Reviewer->>GIT: repos.sh cut <STORY-KEY> --role reviewer — the story's worktree
            end
            Note right of Reviewer: a cut refused → relay its error= line instead
        end
    end

    Note over Reviewer,JIRA: none · conflict · stop ended at their chat line above, a collecting story at its plain comment<br/>(plan's lines, no verdict) — every other arm goes on to step 6
    Reviewer->>JIRA: Step 6 — the one run-level report, on <RUN-KEY> (a feature's on the feature, never the story)<br/>exactly one outcome + the Story section when the run read plan (plan's lines, what was cut)
    Reviewer-->>User: Step 6 — the same report in chat, with its Next step

    opt Step 7 — S-APPROVED, or R-LANDING-READY (never R-MEMBERS-APPROVED, never the merged exits)
        Reviewer->>User: move <RUN-KEY> to <STATUS_DONE>? (asked once)
        User-->>Reviewer: yes | no
        Reviewer->>JIRA: transition <RUN-KEY> → <STATUS_DONE> — on a yes only
        Note over Reviewer,JIRA: declined or no answer → nothing moves, merge automation closes it later ·<br/>no extra Jira comment · a feature's Done never moves its story
    end
    deactivate Reviewer
```

## What the diagram shows

- **Step labelling** — every node carries the step number
  `jira-task-reviewer`'s own `SKILL.md` gives it, sub-steps included
  (`Step 3a`, `Step 3d`). `ensure_local_env.sh` and **Discovery &
  healthcheck run before step 1 and are unnumbered in the skill**, so they
  are labelled `Pre-step` here, exactly as in phase 2; the **phase check** is a
  section of its own after step 1, labelled as such. The story-only steps come
  from `_shared/stories.md` § *Reviewing*, which the skill reads when step 1
  meets a feature or a story, and are labelled with that section. Phase 1
  runs the same healthcheck but numbers it *its* step 1, so its diagram reads
  `Step 1 — Discovery & healthcheck`. The step and its name are identical
  across all three phases, and so is the `statuscheck.sh` call apart from its
  required `--role` — `assigner`, `executor` and `reviewer` respectively,
  since auth is role-scoped and the script has no default credential.
- **One track, three kinds of issue** — step 1 reads `fields.parent` and
  `fields.subtasks`: neither → **a single issue**; a parent → **a feature**,
  whose `<BASE_BRANCH>` is the story's branch; sub-tasks → **the story**. All
  three run the same phase check, review loop (step 3, 3a included), landing
  (step 5) and report (step 6). A feature adds the story steps once its phase
  reads `merged`; the story runs `repos.sh plan` before everything else.
  Nothing here collects several issues' PRs into one review: each feature is
  reviewed from its own worktree, and the story's PRs, into its base, are the
  only thing reviewed from the story's.
- **Participant routing** — the reviewer orchestrates three parties.
  **GIT** owns repo/PR state: the opening fetch, the phase check
  (`repos.sh gate`), the 3a lookup and `repos.sh since`, fetching PR diffs,
  the verdict comment (`gh pr review --comment --body-file`), and the
  `repos.sh` verbs that change repos — `land` (the workspace's member
  pointers and its landing PR), `open-prs` (a story's PRs) and `cut` (a
  feature's branch and worktree, or the story's worktree). **JIRA** owns
  issue state: fetching `<RUN-KEY>`, the reject → `<STATUS_IN_PROGRESS>`
  transition, the one step-6 report, and step 7's confirmed `<STATUS_DONE>`
  move.
- **Resolving the base** — `pr_base.sh` (a self-call) gets
  `fields.parent.key`, empty for a top-level issue. Its sources, in order: the
  `parentbranch` git config the assigner (or `repos.sh cut`) wrote — the
  phase-1 → phase-3 thread, and for a feature the story's branch — then the
  issue's `PR target branch:` Jira comment, then, for a feature only, a
  search for the story's branch, then the env default, reachable only for a
  top-level issue (a single issue, or the story itself). `branch-search` and
  `env-default` proceed but are flagged in the report; `unresolved` is a
  question. A top-level `hotfix/` branch that resolves to the default base
  means the env default fired on a production fix, so the run stops and asks
  which base is right — the phase check would otherwise look for the PR on
  the wrong base.
- **The phase check is `repos.sh gate`, never `current_pr`** — the
  healthcheck's `current_pr` row sees the root repo only, so with member
  repos it misses every member PR; and a hand-typed `gh pr list` is no
  better, because `gh` answers a filter that misses with `[]`, not an error
  (the script asks its one exact query twice before it says `none`). `gate`
  covers every repo of the set — a single repo is a set of one — and its
  `phase=` decides the run: `none` → nothing to review yet, exit; `review` →
  the step-3 loop on the OPEN rows; `land` / `review-landing` → step 5;
  `conflict` → the branch conflicts with its base, so the issue is paused —
  `reason=` is reported as the finding, with no review and no landing, and
  resolving it is a human's or an executor run's; `merged` → the step-6
  report with S-MERGED (R-COMPLETE for a landing PR); `stop` → anything else
  (a CLOSED PR, an off-base one, a branch pushed with no PR, a `gh` error),
  relayed and asked about, never read as "no PR" and never answered by
  opening a second one.
- **The reviewer carries its own Jira identity on every call** — there is no
  login step to run first. `jira.sh` / `jira.ps1` authenticates
  **per-request** as `--role reviewer`, picking that role's `email:token`
  pair for the one call, so every canonical report and every reject-path
  transition is attributed to the reviewer's Jira account. Nothing is stored
  and no account is "active", which is why a reviewer run can overlap a
  phase-2 executor run without either one displacing the other's
  credentials. Note this is the reviewer's **Jira** identity; its **GitHub**
  identity is a separate thing, and the one that matters for the idempotency
  check below. See
  [`plugins/jira-sdlc/skills/_shared/project-config.md`](https://github.com/kantorv/jira-sdlc-tools/blob/main/plugins/jira-sdlc/skills/_shared/project-config.md)
  and
  [`plugins/jira-sdlc/skills/_shared/jira-api-reference.md`](https://github.com/kantorv/jira-sdlc-tools/blob/main/plugins/jira-sdlc/skills/_shared/jira-api-reference.md)
  §9.
- **`<SELF>` is resolved once per run — but only where a review happens** —
  `gh api user --jq .login` runs at the top of step 3, before the loop, and
  its value is substituted literally into every 3a check (an unexpanded
  shell variable would make the filter match nothing, and 3a would report
  "not reviewed yet" forever). The exits that review nothing — `none`,
  `conflict`, `stop`, `merged` — never resolve it. Step 5 reviews the landing
  PR without entering step 3, so it resolves `<SELF>` itself when step 3
  never ran. If that call errors, `gh` is missing or its PAT is missing or
  rejected: the run reports the error and hands the user the PR URLs.
- **Idempotent review (step 3a)** — before every PR review, the issue's own
  PR, each member PR and the landing PR alike, the reviewer checks whether
  *its own* GitHub identity already left a verdict comment, matched on author
  and body prefix, never on review `state` (both verdicts land as comments, so
  this identity leaves no review state to key on). The **most recent**
  verdict wins: a later one supersedes an earlier, which is what makes an
  approve → regression → reject sequence readable. A most recent
  `CHANGES REQUESTED —`, or none, → a full review. A most recent
  `APPROVED —` asks one more question — does it still cover the PR's head? —
  and `repos.sh since` answers it from every commit pushed since the
  approval: `approved` (nothing, or only clean merges of the base) → report
  the PR as already approved and move on, *unless* the run's notes ask for a
  re-review, the manual override; `resolution-review` (conflict-resolving
  merges, the rest clean base merges) → the **resolution review**
  (`_shared/resolution-review.md`), which checks what each merge did against
  both sides' intent instead of re-reading the whole diff; `full` or `error`
  (a plain commit, a rebase or force push, a merge carrying edits of its own)
  → a full re-review, since calling those approved would let code no review
  read merge.
- **Both verdicts go through `--comment --body-file`** — in this plugin's
  default deployment the executor and reviewer share one `gh` account, and
  GitHub blocks an author from approving *or* requesting changes on their
  own PR. Both verdicts are recorded as review comments with the decision
  in their body prefix (`APPROVED — …` / `CHANGES REQUESTED — …`). The
  Jira transition to `<STATUS_IN_PROGRESS>` (reject path) is the actual
  workflow gate; the GitHub comment records findings and makes the verdict
  machine-detectable by the idempotency check (step 3a).
- **Single pass, continue on rejection** — the PRs in the set are reviewed
  **in order, one at a time**, and each verdict is posted immediately. A
  rejected PR is recorded as blocked, its issue goes back to
  `<STATUS_IN_PROGRESS>`, and the loop goes on to the next PR, so the step-6
  report shows the whole set's state. There is no batch-merge step: approved
  PRs are left for the human to merge.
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
- **A single issue is one-and-done** — approval posts the final report
  (S-APPROVED, step 6), then step 7 offers to close the issue. Decline and
  GitHub-for-Jira auto-transitions it to `<STATUS_DONE>` when the user
  merges instead; either way no reviewer re-run is required. Only a reject
  (S-CHANGES-REQUESTED) needs a re-run after fixes.
- **Member repos land in the workspace (step 5)** — with member repos, an
  approved set is **R-MEMBERS-APPROVED**: the user merges the member PRs in
  the order the report states, then re-runs the reviewer, because nothing is
  done until the set lands. The re-run's phase reads `land` (or
  `review-landing`, when the landing PR is already open): `repos.sh land`
  moves each of the workspace's gitlinks to its member PR's merged commit,
  commits, pushes and opens the landing PR (or reuses the open one), checking
  everything first. When the only conflict with the base is member pointers
  another landing also moved, it merges the base in itself
  (`base_merged=`), which is no finding. The landing PR's diff is gitlinks
  only, so its review is `land --check`: every row `ok` →
  **R-LANDING-READY**; a failing row → **R-LANDING-CHANGES-REQUESTED**, that
  row being the finding. For a feature, `land --base` is the story's branch:
  the member PRs merged into the story's branch in each member, and the
  landing PR targets the story's branch too.
- **A story's feature: the story steps after `merged`** — a feature is
  reviewed and landed like a single issue against the story's branch, and its
  approval waits for the user (or the app, under its grant) to merge it there.
  The re-run after that merge reads `merged`, and then also runs
  `repos.sh plan <STORY-KEY>` — the one place readiness is computed, never
  re-derived from Jira links by hand — puts its lines in the report's
  `### Story` section, and runs `repos.sh cut` for each feature that became
  `ready`: a branch from the story's branch **as it is now**, with the merged
  feature in it, pushed, and its worktree, named in the report with the
  executor command to run there. When `plan` reads the story as `qa` (every
  feature merged), it cuts the story's own worktree too, and tells the user to
  QA the story there — every feature's QA plan, together — then run the
  reviewer from it. A `cut` that refuses is relayed as its `error=` line. The
  step-6 report lands on the feature, never on the story, because `plan`
  reads a feature's last verdict from its own comments.
- **The story's own worktree: `plan` first** — run from the story's
  worktree, the reviewer starts with `repos.sh plan <RUN-KEY>`, and the
  story's state decides: `collecting` (features still open) → it cuts what
  is `ready`, reports `plan`'s lines and those cuts in chat and as a plain
  Jira comment on the story (no verdict line, no outcome block), and stops, since features are
  reviewed from their own worktrees; `qa` → the story's PRs don't exist yet,
  so it opens them with `repos.sh open-prs` against the story's base — one PR
  in a single repo; with members, one per member with commits, the
  workspace's pointers riding the landing PR as for a single issue — with a
  body that links the story and lists its features, and goes on as
  `landing`; `landing` or `merged` → the single-issue walk on the story's
  branch, against its base. That review is of the **whole**: integration
  across the features, anything that only shows when they combine, and the
  story's QA report (dimension 8) when there is one — each feature's own diff
  was reviewed already.
- **One report body, posted where it is needed** — 3d, 5 and 6 all emit
  *the same* canonical review report, filled from
  `_shared/templates/review-report.md`. A per-PR emission (3d, and step 5's
  landing-PR verdict) goes to GitHub as the verdict comment, scoped to that
  PR; Jira gets no per-PR comment. Step 6 is the run-level render — the whole
  set in its `### Pull Request Summary`, the run's overall verdict in its
  header (`CHANGES REQUESTED — …` if any PR was rejected) — posted to chat and
  as the single Jira comment on `<RUN-KEY>`, with a `### Story` section for a
  feature or the story.
- **No automatic status transitions** — the reviewer never moves an issue
  to Done on its own. The only transition it performs unprompted is 3d's
  reject: the run's issue → `<STATUS_IN_PROGRESS>`, on a rejected PR of its
  own or a rejected member PR.
- **Done is offered, never assumed (step 7)** — after a run that approved
  something, the reviewer asks once whether to move `<RUN-KEY>` to
  `<STATUS_DONE>` — on S-APPROVED, or with member repos on R-LANDING-READY —
  and moves it only on a yes. It asks because an approval is not a merge:
  the reviewer never merges, so the PR is still open, and on boards where
  Done means merged the card would be jumping ahead of the automation that
  really closes it. Boards that close at approval want the opposite, and
  nothing in the repo says which kind this project is. On
  **R-MEMBERS-APPROVED** it doesn't ask at all: approved member PRs haven't
  landed, so Done would be false. The already-merged exits (S-MERGED,
  R-COMPLETE) skip the question — those issues are Done already. A
  feature's Done never moves its story: the story is Done when its own
  landing merges. No extra Jira comment is posted either way.
- **A Jira report is posted exactly when an outcome block is rendered** —
  step 6 must pick exactly one outcome from the catalogue in
  `_shared/templates/review-report.md`, which has **ten** blocks: the issue's
  own PR — S-APPROVED, S-CHANGES-REQUESTED, S-MERGED; across member repos,
  run-level — R-MEMBERS-APPROVED, R-SOME-BLOCKED, R-LANDING-READY,
  R-LANDING-CHANGES-REQUESTED, R-COMPLETE; and the two per-PR blocks for a
  member PR's 3d verdict comment, R-MEMBER-APPROVED and
  R-MEMBER-CHANGES-REQUESTED. They fit every kind of issue: a single issue
  merges into its base, a feature into the story's branch, the story into its
  own base. A story still `collecting` gets the plain comment above. Every
  **other** exit surfaces its state to the user in chat and posts nothing to
  Jira, because no block exists for it to fill: the phase
  check's `none`, `conflict` and `stop`, step 1's
  stop-and-asks (`source=unresolved`, a `hotfix/` branch on the default
  base), an `error=` from `repos.sh land`, and the failure to resolve
  `<SELF>`, which hands back the PR URLs instead.

## Related

- [Phase 1 — Plan](TASK-LIFECYCLE-PHASE-1.md)
- [Phase 2 — Implement](TASK-LIFECYCLE-PHASE-2.md)
- [jira-task-reviewer SKILL.md](https://github.com/kantorv/jira-sdlc-tools/blob/main/plugins/jira-sdlc/skills/jira-task-reviewer/SKILL.md)
