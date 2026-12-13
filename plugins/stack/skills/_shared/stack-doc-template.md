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

## What the stack needs from the host

Ports per instance and what each is for; a subnet or not; the names it makes (containers,
networks, volumes, compose projects); prerequisites on the host (Docker, Node, a GPU, …);
shared services the main checkout must have running. When the repo already has
`stack.d/resources.conf`, its values.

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
