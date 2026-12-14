<!-- Adapted from ControlFreak's space-init survey template (controlfreak@7af306f:
plugins/controlfreak/skills/space-init/survey/template.md). Owned here. -->

# The stack document's template

`/stack:survey` writes `stack.d/STACK.md` from this, keeping every section (write "none" where it
applies). The human confirms it by merging the survey's branch into the base; `/stack:build`
builds the stack from it, and refuses to start while any `- [ ]` remains under *Before the build*
or *Open questions*.

**The `Members:` line is read by scripts**: `/stack:build`, the trial (`stack-trial.sh`) and
`./stack` itself take the members from it, and from nowhere else. Exactly one line, starting
`Members: ` at the start of the line, under *Project type*: the member repos' paths (as in
`.gitmodules`), separated by single spaces, or `none` for a single repo. A submodule that isn't a
member (a vendored library nobody changes) isn't on it.

**The `Host hooks:` line** is read by `/stack:build` (`stack-hooks.sh delete`): exactly one, under
*Changes to the existing stack*, written as `stack-hooks.sh line` prints it: `Host hooks: delete <path> …` (the host's per-checkout hook files, which the build deletes) or `Host hooks: keep`
(nothing to delete; always for a `toolchain` project, which gets no `./stack`). A document without it reads as `keep`.

````markdown
# Stack: <repo name>

Written by /stack:survey on <date> from <base branch> at <short sha>.

## What it is

Two to five sentences: what the app does, its parts, and how they talk to each other.

## Project type

| | Value | Evidence |
| -- | -- | -- |
| Repo layout | `single` / `submodules` / `ignored-members` | the members and what each holds; a submodule that isn't a member, and why |
| Run pattern | `toolchain` / `vite-spa` / `spa-api` / `compose-services` / `submodule-workspace` / `multi-repo-workers` | one line: why this one |

Members: none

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
each, so `/stack:build` changes it rather than rebuilding it. "none" otherwise, but the
`Host hooks:` line stays (`Host hooks: keep` when nothing is deleted).

Host hooks: delete .jst/bootstrap.sh

| Today | Decided | Why |
| -- | -- | -- |
| the instance's DB is copied from main and keeps its queued jobs | clear queued and running jobs right after the restore | a copied job re-runs on the shared GPU |
| the host runs `.jst/bootstrap.sh` in each worktree | no hooks: `./stack` does what it did, the build deletes it | the host calls `./stack` on a contract-3 stack (`STACK_HOST_HOOKS`) |

## Before the build

Actions someone must take before the stack can be built: things to do, not decide.

- [ ] <an action, and who does it: "push the 3 local commits on `development` that add `stack.d/`">

## Open questions

Decisions only, each the user's to make. An answered question doesn't stay here: its answer
becomes the decision in the table it belongs to, with its reason.

- [ ] <a decision you couldn't make: the options, and your recommendation>

## Notes

Observations that block nothing: docs that disagree with the code, dead config, a risk
outside the stack. "none" otherwise.

## Changes

- <date> /stack:survey: written.
````

**The diagram**: a Mermaid `flowchart` with one subgraph per place, short labels, quoted
when they hold punctuation. Databases as `[(…)]`. An arrow means "uses". A resource both
places share sits outside the subgraphs, with an arrow from each. Never put a `;` in a
label: Mermaid reads it as the end of a statement and the diagram breaks.
