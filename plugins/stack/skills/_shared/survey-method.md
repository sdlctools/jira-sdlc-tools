<!-- Adapted from ControlFreak's space-init survey method (controlfreak@7af306f:
plugins/controlfreak/skills/space-init/survey/method.md): two places instead of three,
plus the project type. Owned here; not kept in sync. -->

# The survey's method

How `/stack:survey` decides what goes into `stack.d/STACK.md`. The document is what a human
confirms before any stack is written: `/stack:build` builds `./stack` from it and from
nothing else, so a fact the stack needs and the document lacks becomes a guess later.
Describe what **is**; don't design what isn't there.

## Read the repo as a new team member would

In this order, and stop reading a part once it's clear:

1. The README, `docs/`, `CLAUDE.md` / `AGENTS.md`: what the app is, how it's started,
   what it needs.
2. Manifests and their scripts: `package.json`, `pyproject.toml`, `requirements*.txt`,
   `Cargo.toml`, `go.mod`, `Makefile`, `justfile`.
3. Compose files and Dockerfiles: the services, their ports, volumes, networks and
   health checks.
4. Settings read at startup: `settings*.py`, `.env.example`, `config/`, `vite.config.*`:
   hosts, ports, URLs, which environment variables matter.
5. CI files (`.github/workflows/`): which checks run, which services they start for them
   (a check that needs Postgres in CI needs it in a worktree too).
6. Any existing stack or provisioning script: `./stack` and `stack.d/`, a host's per-checkout
   hook (jira-sdlc's `.jst/bootstrap.sh` and `teardown.sh`), `bin/dev`, `scripts/*`, an
   `instance.conf`. Their ports, names and
   quirks are facts to record. See *An existing stack or hook* below.
7. The git-ignored paths (`git ls-files --others --ignored --exclude-standard --directory`):
   env files, local config, `node_modules`, large data. **Paths only: never open them.**
   An ignored env file is where secrets live; its name and location are what an instance
   needs to know (it gets copied in), its contents are not.

With member repos, read each member the same way: a member is a component, or holds several.

## The project type: two separate answers

**Repo layout** decides which repos a checkout's work spans, and so which ones `clone`
branches, `discard` counts and `update` pulls. **The survey decides the members, once**, and
records them in `stack.d/stack.conf`'s `MEMBERS`, which `/stack:build`, the trial, `./stack` and hosts read from then
on (stack contract 4). Start from `.gitmodules`; a host's list (`STACK_MEMBERS`, e.g. the members jira-sdlc's project
records now) is a suggestion to weigh, never the answer. A submodule is a member when the
project's work changes it (its code is the app's, or a part of it); one nobody changes here (a
vendored library, a pinned dependency, docs from elsewhere) is not. Can't tell from the repo
(commits to it in the workspace's history, its URL, what the README says) → ask.

| Layout | When | `MEMBERS` | Note in the document |
| -- | -- | -- | -- |
| `single` | no submodule the work changes (a monorepo is `single` too) | `none` | the apps or packages, if more than one |
| `submodules` | submodules the work changes | their paths, in start order | the members, what each holds, and each submodule left out and why |
| `ignored-members` | top-level folders that are git repos but neither tracked nor submodules | `none` | not supported: recommend converting them to submodules (Open questions) |

**Run pattern** decides the shape of the stack. Pick the closest; say why in one line; a
project that mixes two names the main one and the other's part.

| Pattern | Looks like | An instance is |
| -- | -- | -- |
| `toolchain` | a library, CLI or scripts: no long-running services | nothing: no `./stack`, and the survey writes the short document (only the type, the branches and the release) |
| `vite-spa` | one front end with a dev server, no backend of its own (or a remote one) | one dev server on its own port |
| `spa-api` | a front end and an API, often a database | the API, the front end (proxying to its own API), its own database |
| `compose-services` | several services, most in Docker Compose | its own compose project, network and volumes |
| `submodule-workspace` | any of the above spread across member repos | the above, with members on the issue branch |
| `multi-repo-workers` | an API plus host worker processes, a broker, a scarce resource (a GPU) | its own API, DB and workers; the broker shared with its topics named per instance; the scarce resource taken one at a time |

## The branches

`stack.d/stack.conf` records its own repo's **base** (where features merge, and a release is cut from) and
**production** branch (what is released: a release PR merges into it, a hotfix is cut from it), once, as
`BASE_BRANCH` and `PRODUCTION_BRANCH` (`stack-doc-template.md`); the document's *Branches* says why. They are two
different branches. The release workflows read them from there and name none of their own; so do `./stack clone` (a
member's own, for its playground branch) and a host such as jira-sdlc. **One record per repo**: a member's branches are
the member's own `stack.conf`'s, never the workspace's.

Read them as evidence, in this order, and ask only when they disagree or say nothing:

1. A `stack.conf` already recording them (a re-survey), or a document from before stack contract 4 recording them on
   its old `Branches: . base=<b> production=<b>` line: keep them unless the repo now contradicts them.
2. The repo's release workflows (`.github/workflows/*release*.yml`): the branch a cut starts
   from and the one a release PR merges into (an older copy of this plugin's names them in
   `env:`: `RELEASE_BASE_BRANCH`, `RELEASE_PRODUCTION_BRANCH`).
3. A host's committed config that still names them: a jira-sdlc project set up before its
   JSW-148, whose `.jst/jira-sdlc-tools.env` has `DEFAULT_BASE_BRANCH` and `PRODUCTION_BRANCH`
   lines (jira-sdlc reads `stack.conf` instead now, so this survey is where they move to). A committed, secret-free file only, never an ignored env file.
4. The branches on origin (`git ls-remote --heads origin`) and its default branch
   (`git ls-remote --symref origin HEAD`): `development` and `main` together are the usual pair;
   a repo with only `main` (or `master`, `trunk`) has one branch, and a base and a production
   branch can't be one: ask which second branch it takes, recommending `development` as the
   base.

With member repos, look at each member's own `stack.d/stack.conf` in the main checkout, at the commit the workspace
records: one that has none (or an invalid one) gets it from this survey (the skill's step 4c, `stack-survey.sh member`:
on `stack/survey` in the member, its pointer moved by the workspace's commit), its branches read from the member's own
evidence in the order above (its release workflows, its committed config, its origin) and asked when it is silent
(one question for the members that share the answer). One with a valid file is left as it is: re-surveying a member is
its own survey's. (`/stack:release` still writes one in a member that releases with the workspace and has none.)
**Hotfixes** follow one
rule, the same for every repo: cut `hotfix/<name>` from production, its pull request into
production, the merge a patch release, merged back into the base. Say so under *Branches*; it
isn't a question.

## An existing stack or hook

- **A `./stack` whose line 2 is `# stack-contract: 4`, or 3** is the ground truth for an instance (a contract-3 one
  is moved to 4 by this survey's step 4b, `stack-survey.sh move`: its marker, `main.sh` and the release files; its
  members and branches move to `stack.conf`):
  the document describes what it does. What you'd do differently goes under *Changes to the
  existing stack* once decided (asked, or plainly a bug), never under Open questions:
  `/stack:build` changes that stack rather than rebuilding it.
- **A `./stack` under an older marker** (contract 2's and before, under its old name) is
  regenerated by `/stack:build`: describe what it does as the starting point, and put what
  contract 4 changes under *Changes to the existing stack* (its hook's N becomes
  `--instance auto`; the members move to `stack.d/stack.conf`). Of its `resources.conf` the build keeps
  `NAME_PREFIX` (it names what its instances already made) and the main checkout's own ports; the
  ranges and ports per instance are this document's (*Instances and ports*).
- **A stack inside a member** (with member repos): the contract puts `./stack` at the
  project root, so `/stack:build` adds a root `./stack` that delegates to the member's. Record
  where it lives and what the member's stack needs from outside (its main checkout path,
  the sibling members).
- **A per-checkout hook** (a host's, such as jira-sdlc's `.jst/bootstrap.sh`, run in every
  issue's worktree): a host calls `./stack start --instance auto --kind issue` instead once the
  stack is this contract's. Record everything the hook does today (dependencies, copied files,
  ports, a database seed), so `/stack:build` moves it into `./stack` and nothing is lost. When the hook and the stack disagree (two port
  formulas, two writers of one env file), that's a row under *Changes to the existing stack*.
  The hook files themselves are the host's: the stack neither writes nor deletes them, and what
  becomes of them is decided by the host, never by this survey. So they are **never a question**:
  not an `AskUserQuestion` option, not a *Before the build* or *Open questions* item, not a
  recommendation (keep them, delete them, wrap them). Record what they do, nothing more. (jira-sdlc,
  for one, removes its own when it delivers a contract-4 build.)
- **A second kind of instance** (another tool's `--instance N` on its own port block):
  record it and keep it apart; the document's instance N is the contract's.
- **The tables describe the decided state**, what an instance gets once `/stack:build` has
  run; today's value, where it differs, is in *Changes to the existing stack*.
- **Existing practice outranks the usual answers below.** When the repo already chose
  differently (a worktree's database copied from main, not empty), that is the human's
  earlier choice: record it, and ask only about what it lacks (clearing the copied jobs).

## The two places

Every resource is decided for each place a copy of the code runs:

| Place | What it is | Who uses it |
| -- | -- | -- |
| **Main checkout** | the human's checkout of the base branch; `./stack` with no `--instance` | the human, every day |
| **Another checkout (instance N)** | an issue's worktree, a playground, a job's environment: someone writes code *and* runs instance N there | a coding agent while it works, then the human testing its change |

**N is not the survey's to decide.** `./stack` hands it out (the lowest free N of the kind's
range, its home's owner file the record). What the survey decides, under *Instances and ports*:

- **The four ranges**: `stack-resources.sh propose`'s defaults (issues `16-31`, playgrounds `8-15`,
  jobs `4-7`, trials `2-3`), or the project's: an existing contract-3 `resources.conf`'s, or a kind
  that needs more at once taking the next aligned block (`32-63`). The user adjusts them on the
  survey's pull request.
- **The long-running services**: what an instance reaches by address while it runs (its database,
  API, front ends, a worker's endpoint), one port each. Not a test or check server: it takes a free
  port when it starts (the OS assigns it, port 0, and the runner passes it on in the environment), so
  say which those are under *What the stack needs from the host*, and don't count them.
- **Ports per instance**: that count rounded up to a power of two (1 → 1, 2 → 2, 3 → 4, 5 → 8). The
  spare offsets are headroom: a service added later takes the next one, and nothing moves. Past
  them, the next survey and build recompute `resources.conf`.

An existing hook with its own formula (`issue number mod 100`) is a row under *Changes to the
existing stack*, and so is a contract-3 stack's ranges or ports per instance that the document
changes.

A checkout is used in two states: before its instance starts (code is written, the checks that
need nothing run) and with it running.

For each resource and place, one of:

| Value | Means |
| -- | -- |
| **shared** | every copy uses the main checkout's (a broker, a GPU service, a third-party sandbox) |
| **own copy** | each copy gets its own (a database, ports, files a job rewrites) |
| **copied in** | copied from the main checkout when the worktree is set up (`node_modules`, a venv, an ignored env file with per-instance values rewritten) |
| **absent** | not there, and not needed |

The test for shared or own copy: **can one copy's changes break another copy that still
runs old code?** If yes, own copy. A branch's migration reshapes a shared schema; two
versions consume each other's jobs from a shared queue. Share what a copy can only read,
or what can't be duplicated.

| Resource | Usually, in instance N |
| -- | -- |
| Relational database with migrations | own copy, **empty + migrated** (plus the project's seed or fixtures command, if it has one); a copy of the main one only when the human chooses it, and then the main DB's queued jobs must be cleared |
| Cache | own copy, or shared with keys namespaced per instance |
| File storage (uploads, `media/`) | copied in if jobs rewrite it, shared if read-only |
| Message queue / broker | the broker shared, its topics, queues or consumer groups named per instance |
| Ports | own copy, always: a long-running service's derived from N, never "the next free one"; a test server's the OS's free one, at its start |
| Dependencies (`node_modules`, venv) | copied in, or installed (hard links keep it cheap) |
| Env files, local config | copied in from the main checkout, per-instance values rewritten |
| Third-party sandbox accounts | shared |
| GPUs, large model files | shared, one job at a time; files hard-linked |
| Services the main checkout keeps running | shared, checked before start |
| A sibling repo's local service (another project's API on this machine) | shared, never started or stopped by this stack; say whether a copy may write to it |

## Ask only what the repo can't tell

At most four questions, in one `AskUserQuestion` call, each a decision with
consequences, offered with the evidence and your recommendation first. Good ones:

- the repo's base or production branch, when *The branches*' evidence says nothing or disagrees;
- an instance's database: empty + migrated (the default), or a copy of the main one?
- which shared services the human keeps running in the main checkout;
- where a secret an instance needs comes from;
- whether a part of the repo is run at all (a dead service, a demo);
- whether a submodule is a member, when the repo can't tell.

Don't ask what a file says, and don't ask the human to read a file aloud. Never ask what becomes
of a host's hook files (*An existing stack or hook*): that is the host's. Keep each
question's evidence to a line or two: the file and the fact.

Four places for what isn't settled; `/stack:build` refuses to start while *Before the build*
or *Open questions* holds an unchecked item:

| It's | Goes under |
| -- | -- |
| a decision made (asked, or a plain bug in an existing stack) | the table it belongs to, and *Changes to the existing stack* when it changes one |
| an action someone must take first (push local commits, start a service once) | *Before the build* |
| a decision still the user's | *Open questions*, with the options and your recommendation |
| an observation that blocks nothing (stale docs, dead config) | *Notes* |

## Write it plainly

Short sentences, the facts and the reason for each decision. A reader who has never seen
the repo should be able to start it, and know what each copy gets, from this document
alone.
