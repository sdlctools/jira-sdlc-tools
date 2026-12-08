# Stories — features, their order, one landing

Reference for `jira-task-assigner`, `jira-task-executor` and `jira-task-reviewer`
(JSW-72). Each skill reads it only when its run meets a story; the parts below
are marked with the skill that needs them. Stories replace the old "multistep"
mode: a multistep plan is a story without edges.

The target design is [stories-spec.md](stories-spec.md); until its build deletes `plan`, `gate` and `cut`, this file stays authoritative for them.

**The machine, beside them** (JSW-86, the spec's step 2): `repos.sh next <KEY> --role <r>` prints any issue's state
and next action as fields (`state=`, `action=`, `who=`, `code=`; exit 3 blocked, 5 stopped, 4 unknown),
`repos.sh story <STORY> --role <r>` a story's features, waits and findings, and `repos.sh advance <KEY> --role <r>`
performs, under the story's lock, the script's due actions built so far (cut the story's branch, a ready feature, the
story's QA worktree, the lander, and refresh where the rules ask for it). The skills move onto them in the build's later
steps; until then they keep the commands below.

**Refresh** (JSW-89, the spec's §7, §8): `repos.sh refresh [<KEY>] --role <r> [--at R1…R6]` merges a branch's parent
into it, members first, in plumbing (a member from the commit its parent's workspace records for it), and pushes it,
keeping an approval on the new head; a real conflict pushes nothing anywhere. `advance` runs it before a feature is
cut (R1: the story from development), on a feature behind its story's branch once no run holds its worktree (R2),
before the story's QA (R4); `repos.sh land` runs it before the story lands (R5); the executor's step 2 runs it at R3;
by hand it is R6. A story that conflicts with development gets a **refresh feature** ("Refresh: development into the story",
created once by the script, which records it in `refs/jsw/created/<STORY>`), resolved in the executor's resolve mode (`resolve-conflicts.md`) and merged like any
feature: it holds the story's QA and Land, never new cuts.
`contracts/repos-next.txt` and `repos-story.txt` are their formats; `machine/` under the scripts holds them.

## What a story is

- **A Jira `Story`** (the container) whose **features are its `Subtask`s**. A
  piece of work that is one cohesive change stays a single `Task`/`Bug`; a
  `Story` always means this container.
- **One kind of edge, "depends on"**: B depends on A ⇔ Jira's `Blocks` link,
  A blocks B (`jira.sh issue link add <B> --blocked-by <A>`). B waits until A
  is fully done and **merged into the story's branch**. Features with no edge
  between them run in parallel, even when they touch the same files.
- **Branches** (`jira-api-reference.md` §12): the story owns
  `feature/<STORY-KEY>-<slug>`, cut from `<DEFAULT_BASE_BRANCH>` in the
  workspace and in every member repo it touches. Each feature's branch,
  `feature/<FEATURE-KEY>-<slug>`, is cut **from the story's branch, when the
  feature is ready** (never up front, never stacked on another feature's
  branch), and every PR of the feature targets the story's branch, in each repo.
- **Worktrees**: each feature gets its own when it's cut. The story gets one only
  when every feature has merged: the final QA of everything together runs there,
  and the story's one landing into `<DEFAULT_BASE_BRANCH>` starts there.
- **Members** (a workspace with submodules): the story's branch exists in each
  in-scope member, and a feature's branches in the same members. A feature that
  needs another member grows the story into it (`repos.sh provision --add`).
  Hotfixes stay single issues, and with members they stay unsupported.

## The two scripts — never recompute the graph

```bash
bash "${CLAUDE_PLUGIN_ROOT}/skills/_shared/scripts/posix/repos.sh" plan <STORY-KEY> --role <your role>   # every feature's state, then the story's
bash "${CLAUDE_PLUGIN_ROOT}/skills/_shared/scripts/posix/repos.sh" cut <KEY> --role <your role>          # bring a node to what plan says is due
```

On Windows, `win/repos.ps1`, in the skill's Windows form, with the same arguments.

`plan` prints `story=`, `branch=` (the story's branch, `-` when none), then one
`<KEY> <state> <reason>` line per feature in dependency order, then the story's
own line. It is the one place readiness is computed — read it, quote it, never
re-derive it from Jira links yourself.

| feature state | means | next |
| -- | -- | -- |
| `blocked` | a feature it depends on hasn't merged (`by …` names them) | wait; a cycle says so: remove a link |
| `ready` | no branch yet, nothing in its way | `repos.sh cut <FEATURE>` |
| `in-progress` | a branch, no PR into the story's branch (or one off it: the reason says) | the executor, in its worktree |
| `in-review` | a PR open | the reviewer, in the feature's worktree |
| `approved` | the reviewer's last verdict APPROVED, PR still open — or member PRs merged with the workspace pointer still to land | the user merges; the lander lands the pointers (`repos.sh land <FEATURE>`, run by the app's landing queue or `repos.sh advance`), then the landing PR merges |
| `merged` | in the story's branch (its root PR, or with members its landing PR) | its dependents become `ready` |
| `unknown` | Jira or gh couldn't say (exit 4) | say so; never read it as none |

| story state | means | next |
| -- | -- | -- |
| `collecting` | features still open | cut what's ready, run what's cut |
| `qa` | every feature merged, no PR into the story's base yet | `repos.sh cut <STORY>` (its worktree), QA there, then the reviewer from there |
| `landing` | the story's PRs into its base exist | the reviewer from the story's worktree |
| `merged` | the story's root PR merged | done |

`cut` on a **feature** cuts its branch from the latest `origin/<story branch>`,
pushes it, sets its `parentbranch`, adds `<WORKTREES_DIR>/worktree-<KEY>` and
provisions it with the story's members; it refuses a `blocked` or `merged` one.
On a **story without a branch** it cuts and pushes the story's branch
(`--add "<members>"` cuts it in those members too, from each one's own base). On
a **story in `qa` or `landing`** it adds the story's worktree. It prints `cut=`,
`branch=`, `base=`, `worktree=` (empty when none is due) and `members=`;
`error=` and exit 1 when refused — relay that line. Run it from the main checkout
or any worktree of the project: it never moves the checkout it runs in.

## Planning a story (`jira-task-assigner`)

**When to propose one.** After investigating, if the request splits into
*logically different* pieces, propose a story — including pieces that must run
in sequence: an edge expresses the order, so sequenced work is no longer
squeezed into one issue. Show the proposal and ask one question
(`AskUserQuestion`; headless, the question ends the run and the reply comes as a
revision): **a single issue, or a story with these features in this order**. The
proposal lists each feature (what it changes, which repos), each edge
(`B depends on A`, and why B needs A's code), and which features run in
parallel. A single cohesive change is never split to look like a story.

**Edges.** Add one only when B needs A's result to start. Don't add or propose
one because two features *might* touch the same files: parallel features meet
in the story's branch, and a conflict there goes through the existing conflict
handling (the executor's resolve mode, or the user on the merge screen). Only
when an overlap is **certain** from the issues themselves (both add a database
migration, both add strings to the same catalog) may you propose waiting — as a
suggestion the user accepts or not.

**Creating it**, once the user chose a story (step 6 of the assigner, in place of
6A–6C; `<A>` is `--assignee "$ASSIGNEE_EMAIL"` on every create, every body from
a file):

1. The story: `jira.sh --role assigner issue create --project <PROJECT-KEY> --type Story --summary … --desc-file … <A>` (plus `--parent <EPIC-KEY>` when the
   request names an epic, assigner step 6) → `<STORY-KEY>`. Its description carries the request, the
   acceptance criteria and the plan (features, edges, what runs in parallel).
2. Its branch, in the workspace and each in-scope member (5D), from the main
   checkout: `repos.sh cut <STORY-KEY> --role assigner [--add "<members>"]`.
   No worktree yet — none is due.
3. Each feature: `issue create … --type Subtask --parent <STORY-KEY> …` →
   `<FEATURE-KEY>`, its description its own scope and acceptance criteria.
4. Each edge: `jira.sh --role assigner issue link add <B> --blocked-by <A>`.
   Then `repos.sh plan <STORY-KEY> --role assigner` must list every feature and
   show the order you meant — a `blocked … a cycle` line is a mistake to fix now.
5. A `PR target branch:` comment on every feature, blocked ones included — the
   story's branch is its base: `PR target branch: <story branch>. Worktree: <WORKTREES_DIR>/worktree-<FEATURE-KEY>.` — and on the story:
   `PR target branch: <DEFAULT_BASE_BRANCH>. Story branch: <story branch>.`
6. Cut every feature `plan` calls `ready`: `repos.sh cut <FEATURE-KEY> --role assigner`. The blocked ones get their branch and worktree later, from the
   story's branch as it is then, when `plan` says they're ready (the reviewer
   cuts them as their blockers land, or anyone runs `cut`).

The report (assigner step 7) lists the story, each feature with its link, the
edges, `plan`'s output, each worktree cut, and which features wait for which.

## A feature (`jira-task-executor`)

A feature is a leaf issue whose base is the story's branch. At step 1b, with a
`PARENT_KEY`, run `repos.sh plan <PARENT_KEY> --role executor` and find this
issue's line: **`blocked` → stop**, quoting the line (its branch was cut by hand
ahead of its blockers; building on code that lacks them is what the order
prevents). Any other state → carry on. Step 2's refresh (R3) then merges the
story's branch into it, members first (each from the commit the story's branch
records for it); the PRs target the story's branch in every repo (`pr_base.sh`
reads it from `parentbranch`).

## Reviewing (`jira-task-reviewer`)

**From a feature's worktree** the feature is reviewed as a single-step issue
whose `<BASE_BRANCH>` is the story's branch: the same phase check (`gate --base <story branch>`), review, record (`repos.sh record review`, on the feature's
heads) and outcomes. Landing its member pointers on the story's branch is the
lander's, never the reviewer's. Every Jira comment lands on the
feature — `plan` reads its last verdict there. Merging stays the user's (or the
app's, under its grant). When the feature's phase is `merged`, also:

1. Run `plan <STORY-KEY>` and put its lines in the report (`### Story`).
2. Cut each feature that became `ready`: `repos.sh cut <FEATURE> --role reviewer`, and name the new worktrees with the executor command for each. When
   `cut` refuses, relay its `error=` line instead.
3. Story `qa` → `repos.sh cut <STORY-KEY> --role reviewer` (its worktree), and
   tell the user: QA the story there (every feature's QA plan, together: one
   `/jira-sdlc:jira-task-qa` run per plan, its note `plan=<path>` and
   `issue=<FEATURE-KEY>`, plus one `findings=<ids>` run when the story has open
   findings, `qa-plan.md` §4), then run the reviewer from that worktree.
   The web app does that cut and queues those runs by itself (JSW-73).
   Each run records its plan's result (`repos.sh record qa … --plan`, JSW-90):
   `jsw/qa` is posted on the story's heads once every plan of the round has one,
   and `JST_QA` decides whether a failure holds the Land (`stories-spec.md` §10).
   A failed round under `required` waits for the user: a fixes feature
   (`user.sh confirm-fixes <STORY>`: group, split with `--part`, or leave
   findings out), a finding dismissed (`user.sh dismiss`), or "Land without
   passing QA" (`user.sh override`, with a reason). No skill runs these on its
   own: they are the user's commands (below).

**From the story's worktree** (`<RUN-KEY>` is the story): run `plan` first.

- `collecting` → no review and no verdict: report `plan`'s lines and what you
  cut (every feature `ready` now), in chat and as a plain Jira comment on the
  story (no `APPROVED`/`CHANGES REQUESTED` line, no outcome block), and stop:
  features are reviewed from their own worktrees.

- `qa` → the story's PRs don't exist yet: open them with
  `repos.sh open-prs --title "<STORY-KEY>: <summary>" --body-file <file> --base <BASE_BRANCH>` (a single repo gets one PR; with members, each member
  with commits gets one, and so does the root, whose story branch carries the
  features' landings: its PR is the story's landing PR, merged last, after the
  lander has put the members' pointers on it, as for a single issue). The body
  links the story and lists its features. Then go on as `landing`.

- `landing`, `merged` → the single-step track on the story's branch, against its
  base. The review is of the whole: integration across the features, anything
  that only shows when they combine, and the story's QA report (dimension 8) when
  there is one — each feature's own diff was reviewed already.

## The user's commands (`user.sh`, JSW-91)

What is the user's decision about a story or an issue is a command of its own,
`user.sh` (`stories-spec.md` §11, `contracts/user-commands.txt`): `merge <KEY>`
(an issue's or a feature's PRs, in the machine's order, only commits a
`jsw/review` success covers), `land <STORY>` (the story's Land: R5 first, its QA
gate, then as merge; under `JST_STORY_QA_ON_REFRESH=hold` it takes the landing
hold in every layout, and its merge ends it), `relink <B> --drop <A> | --add <A>`, `confirm-fixes`, `dismiss`, `override`, `release-hold`.

- **No skill pre-approves it**: each skill's `allowed-tools` names its own
  commands, and `jst-install` writes one "always ask" rule for it into the
  project's Claude settings (`permissions.ask`: `Bash(*user.sh*)`; statuscheck's
  `user_ask` row checks it), so every call is a permission the user grants: a
  prompt in a terminal, a card in the app, denied with nobody to ask.
- **A skill runs it only when the user says so** ("you merge"), never to get past
  a refusal; its `error=` is the answer. Headless, the skill stops at `merge` and
  lists the PRs in their order; the user merges on GitHub, or says "you merge".
- **Inside an app run it refuses** (`JSW_RUN` set): there the app's landing
  queue and its buttons are the route. What only the app can enforce: a gate on
  a grant, an away box, "a run the app started"; headless, the user's prompt is
  the gate, and that is all it is.

## Jira statuses: In Progress and In Review reconciled, Done never moved

The skills move `<STATUS_IN_PROGRESS>` and `<STATUS_IN_REVIEW>` as they go, and
`repos.sh advance` reconciles both with what the machine reads (`did=jira …`):
a branch with no PR, or changes requested, is In Progress; PRs open, approved,
merging or landing are In Review; a story collecting, refreshing or in QA is In
Progress, except one whose own PRs are open and only behind its base (R5, the
Land's refresh): it stays In Review unless changes were requested. So a run that stopped between a step and its own Jira move is repaired
by the next `advance`. It moves only out of To Do, In Progress or In Review, and
only on a complete read. **Nothing moves an issue to Done**: once an issue
merges, a feature merges into its story, or a story lands, `advance` prints
`notice=<KEY> ready-for-done`; Done is the user's, by hand or by the project's
automation.

## A feature that won't be built, an abandoned story

There is no "dropped" feature (D12). A feature Done in Jira with nothing merged
reads `stopped code=done-not-merged` (`closed-pr` when its PR was closed), its
story stays `collecting` and names it (`waiting=B Done in Jira, nothing merged`), and a feature that depends on it stays `blocked`. To go on without
it, the user takes it out of the story in Jira (deletes the sub-task, or
converts it to a standalone issue); a dependency on an issue outside the story
stays `blocked` ("C depends on B, which is not in the story") until the user
removes the link: in Jira, or `user.sh relink C --drop B`.

**Abandoning a story** is the user's, by hand (D15); the machine has no command
for it:

1. Close the story's open PRs in every repo: the features', the story's own and
   any landing PR (don't merge them).
2. In Jira, move the Story and its open sub-tasks to Done, with a comment on the
   Story saying it was abandoned and why.
3. Optionally delete the story's branches (`feature/<KEY>-…` in the workspace
   and each member) and remove its worktrees (`git worktree remove`).
4. If the story holds the landing lock (`JST_STORY_QA_ON_REFRESH=hold`: other
   landings are refused, naming it), release it with a reason:
   `user.sh release-hold <KEY> --reason <text>`. Once the story reads closed,
   the next `advance`, or the next landing the hold refuses, releases it too;
   `JST_QA_HOLD_TTL` is the backstop.

The machine then reads the story as **closed without landing** (`stopped code=done-not-merged`: Done in Jira, no PR open, none merged), once: nothing
waits on it, and `advance` does nothing on it.
