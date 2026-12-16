<!-- Adapted from ControlFreak's space-init survey template (controlfreak@7af306f:
plugins/controlfreak/skills/space-init/survey/template.md). Owned here. -->

# The stack document's template

`/stack:survey` writes `stack.d/STACK.md` from this, keeping every section (write "none" where it
applies), and `stack.d/stack.conf` beside it (below). The human confirms it by merging the survey's branch into the base; `/stack:build`
builds the stack from it, and refuses to start while any `- [ ]` remains under *Before the build*
or *Open questions*. A project with nothing to run gets the short document instead (*The short
document*, below).

**The document is for people; the values scripts read are `stack.d/stack.conf`'s** (stack contract 4, JSW-151;
`contract.md` → *`stack.d/stack.conf`* is its format): no script parses this document, so it holds no line written for
one, and none of its tables repeats a value the file records (an edit to a table would change nothing, silently).
The survey writes both, in the same commit; the document says **why** each value is what it is, in prose.

```text
# stack.d/stack.conf: the stack's machine-read values (stack contract 4); stack.d/STACK.md says why.
MEMBERS=none
BASE_BRANCH=development
PRODUCTION_BRANCH=main
RELEASE_BUMP=minor
RELEASE_MEMBERS=none
```

- `MEMBERS`: the member repos' paths (as in `.gitmodules`), separated by single spaces, or `none` for a single repo.
  A submodule that isn't a member (a vendored library nobody changes) isn't in it. `/stack:build`, the trial and
  `./stack` itself take the members from here, and from nowhere else.
- `BASE_BRANCH`, `PRODUCTION_BRANCH`: the one record of the branch model. The base is where features merge;
  production is what is released (a release PR merges into it, and a hotfix is cut from it): two different branches.
  **Each repo records its own branches**, so a workspace's file names no member's. The repo's
  `.github/release/release.sh branches` reads them (the release workflows name no branch of their own), and so does
  jira-sdlc; `./stack clone` reads each member's own, to cut its playground branch (`.gitmodules` names no branch).
  Where a workspace needs a member's branches, it reads the member's own file: in a checkout,
  `<member>/stack.d/stack.conf` (`release.sh branches <member>`); in Release all, the member's file at the commit the
  workspace pins, fetched from the member's remote, which refuses a member that records none there.
- `RELEASE_BUMP`, `RELEASE_MEMBERS`: the cut's default bump (`patch`, `minor` or `major`) and the members Release all
  releases, in order (each one of `MEMBERS`; `none`). `/stack:release` asks them; the survey writes `minor` and
  `none` (a workspace: every member, the order the dependencies give) until it has.

````markdown
# Stack: <repo name>

Written by /stack:survey on <date> from <base branch> at <short sha>.

## What it is

Two to five sentences: what the app does, its parts, and how they talk to each other.

## Project type

Prose: the repo layout (`single`, `submodules` or `ignored-members`), the members and what each holds (they are
`stack.d/stack.conf`'s `MEMBERS`), a submodule that isn't a member and why; then the run pattern (`toolchain`,
`vite-spa`, `spa-api`, `compose-services`, `submodule-workspace` or `multi-repo-workers`) and why this one.

## Branches

Prose: this repo's branch model, where features merge (the base) and what is released (production), as
`stack.d/stack.conf` records them, and the evidence: asked, or read from the repo (its default branch, its release
workflows, the branches on origin). A member's are in its own `stack.conf`, never here. Then how a hotfix goes:
`hotfix/<name>` is cut from the production branch and its pull request goes into it; the merge is a patch release
(`release.yml` tags it), merged back into the base.

## Components

| Component | What it does | Runs as | Listens on (main) | Ready when |
| -- | -- | -- | -- | -- |
| api | the HTTP API | `python manage.py runserver` | :8000 | `GET /health/` → 200 |
| storybook | component gallery, by hand | `yarn storybook` | :6006 | not run by the stack |

## Resources in two places

Each cell: **shared**, **own copy**, **copied in**, or **absent**, and how, in a few words.

| Resource | Main checkout | Another checkout (instance N) | Why |
| -- | -- | -- | -- |
| Postgres | the main database (Docker, :5432) | own container, empty + migrated | a branch's migration must not reach the main data |
| `node_modules` | installed | copied in | a lockfile change needs its own |

## Diagram

```mermaid
flowchart LR
  subgraph main["Main checkout"]
    m_web["web :5173"] --> m_api["api :8000"] --> m_db[("Postgres")]
  end
  subgraph inst["Another checkout (instance N)"]
    i_web["web"] --> i_api["api"] --> i_db[("own Postgres")]
  end
```

## Instances and ports

The project's decisions, which `/stack:build` writes into `stack.d/resources.conf`; adjust them on
the survey's pull request. The ranges are `stack-resources.sh propose`'s defaults unless the project
needs more of a kind (the next aligned block: `32-63`).

| Decision | Value | Why |
| -- | -- | -- |
| Issues' worktrees | `16-31` | the default: sixteen at once |
| Playgrounds | `8-15` | the default |
| Jobs | `4-7` | the default |
| Trials | `2-3` | the default |
| Long-running services | 3: db, api, web | what an instance reaches by address (one port each) |
| Ports per instance | 4 | 3 rounded up to a power of two: one spare for a service added later |

## What the stack needs from the host

What each port is for (the services' order in the block); test and check servers that take a free
port when they start (not in the block); a subnet or not; the names it makes (containers, networks,
volumes, compose projects); prerequisites on the host (Docker, Node, a GPU, …); shared services the
main checkout must have running. When the repo already has `stack.d/resources.conf`, its values.

## What can be checked with nothing running

A checkout before its instance starts: the commands that work with no services up (tests,
lint, type checks), and which checks need one of the instance's services (a test suite that
needs its database).

## Changes to the existing stack

Only when the repo already has a stack or a per-checkout setup script (`./stack`, a host's hook
such as `.jst/bootstrap.sh`): what it does today that this document decides differently, one row
each, so `/stack:build` changes it rather than rebuilding it. "none" otherwise.

| Today | Decided | Why |
| -- | -- | -- |
| the instance's DB is copied from main and keeps its queued jobs | clear queued and running jobs right after the restore | a copied job re-runs on the shared GPU |
| the host runs `.jst/bootstrap.sh` in each worktree | no hooks: `./stack` does what it did | the host calls `./stack` on a contract-3 stack; the file is the host's |

## Before the build

Actions someone must take before the stack can be built: things to do, not decide. Never a host's
hook files (removing, keeping or wrapping them): they are the host's, here and under *Open
questions*.

- [ ] <an action, and who does it: "push the 3 local commits on `development` that add `stack.d/`">

## Open questions

Decisions only, each the user's to make. An answered question doesn't stay here: its answer
becomes the decision in the table it belongs to, with its reason.

- [ ] <a decision you couldn't make: the options, and your recommendation>

## Notes

Observations that block nothing: docs that disagree with the code, dead config, a risk
outside the stack. "none" otherwise.

## Release

/stack:release's (JSW-143): the survey writes none, and keeps one it finds as it is. Prose: why the default bump and
the members Release all releases (`stack.d/stack.conf`'s `RELEASE_BUMP` and `RELEASE_MEMBERS`) are what they are, and
the credential (`RELEASE_MEMBERS_TOKEN`, or the built-in token: the release PR's checks run only with the secret).

## Changes

- <date> /stack:survey: written.
````

## The short document: a project with nothing to run

A `toolchain` project (a library, a CLI, a repo of scripts: nothing listens, `/stack:build` writes no
`./stack`) gets only what its release and its hosts need, beside its `stack.d/stack.conf` (which every repo has).
Its sections, in this order: *What it is*, *Project type*, *Branches*, *Release* (when `/stack:release` has run),
*Changes*; *Notes* and *Open questions* only when they hold something. `/stack:release`, `release.sh` and jira-sdlc read
the `stack.conf`, and `/stack:build` has nothing to build (`STACK SKIPPED`).

```markdown
# Stack: <repo name>

Written by /stack:survey on <date> from <base branch> at <short sha>: the short document (nothing
to run).

## What it is

One to three sentences: what the library, CLI or scripts do, and who uses them.

## Project type

A single repo (no `.gitmodules`), run as the `toolchain` pattern: nothing listens, no server, no port, no state.

## Branches

Features merge into `development`, and `main` is released (`stack.d/stack.conf`): … (the evidence). Hotfixes:
`hotfix/<name>` is cut from the production branch and its pull request goes into it; the merge is a patch release
(`release.yml` tags it), merged back into the base.

## Changes

- <date> /stack:survey: written (the short document).
```

**A member's** short document (a workspace's survey writes it in a member that has none, step 4c, with its
`stack.conf`): the same sections, its header naming the workspace, since what runs is described there:

```markdown
Written by /stack:survey of <workspace> on <date>, for the member <path> at <short sha>: its own branches and release.
What runs is the workspace's stack.d/STACK.md.
```

*Project type* says what the member holds (as the workspace's document describes it), *Branches* where its values came
from (asked, read or *(assumed)*).

**The diagram**: a Mermaid `flowchart` with one subgraph per place, short labels, quoted
when they hold punctuation. Databases as `[(…)]`. An arrow means "uses". A resource both
places share sits outside the subgraphs, with an arrow from each. Never put a `;` in a
label: Mermaid reads it as the end of a statement and the diagram breaks.
