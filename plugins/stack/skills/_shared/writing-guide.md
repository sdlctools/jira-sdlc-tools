<!-- Adapted from ControlFreak's stack-run guide and instances library (controlfreak@7af306f:
plugins/controlfreak/skills/space-init/stack.md, instances/README.md). Owned here. -->

# Writing a project's `./stack`

What `jst-stack` writes from a confirmed `.jst/STACK.md`. The stack is the project's own tool:
the human runs it in the main checkout every day, and the executor runs it as **instance N**
in every issue worktree, through `.jst/bootstrap.sh`. It follows the
[stack contract](contract.md), version 2: besides an instance's verbs, it has the main
checkout's `clone`, `discard` and `update` (a playground made and removed, and the main
checkout updated after a landing, with no plugin and no app).

## What you write

```text
./stack                    bash, executable, line 2: # controlfreak-stack-contract: 2
stack.d/resources.conf     the host resources, plain KEY=value (the contract's keys and the project's own)
stack.d/lib.sh             the helpers (take the example's: named steps, read_conf, the ranges, the owner record, PID files, waits)
stack.d/main.sh            the main checkout's verbs, clone, discard and update (take the example's unchanged; ./stack supplies update's hooks)
stack.d/README.md          what you decided and why (readme-spec.md: every section)
stack.d/…                  anything else the stack needs (a compose file for an instance's services)
.jst/bootstrap.sh          the executor's hook: a thin wrapper (below)
.jst/teardown.sh           its counterpart: a thin wrapper (below)
```

Start from the closest example and adapt it; don't write one from nothing:

| `.jst/STACK.md`'s run pattern | Read | Start from |
| -- | -- | -- |
| `toolchain` | [`patterns/python-toolchain.md`](patterns/python-toolchain.md) | no `./stack`: only the hook (`STACK SKIPPED`) |
| `vite-spa` | [`patterns/vite-spa.md`](patterns/vite-spa.md) | [`examples/vite-spa/`](examples/vite-spa/) |
| `spa-api` | [`patterns/spa-api.md`](patterns/spa-api.md) | the example, plus a second service on the next port |
| `compose-services` | [`patterns/compose-services.md`](patterns/compose-services.md) | the example's `lib.sh`, plus a compose project per instance |
| `submodule-workspace`, `multi-repo-workers` | [`patterns/submodule-workspace.md`](patterns/submodule-workspace.md), and the pattern of each member's part | one root `./stack` looping over the members, or a thin root wrapper when one member is the whole app |

Most projects are a mix: take the closest page and add what the document says beyond it.

## What the repo already has

- **No `./stack`**: write one.
- **A `./stack` without the marker** (the project's own): read it for knowledge, then write the
  contract's stack. Keep the project's own verbs where they don't clash (`logs`, `restart`);
  never break what the human runs in the main checkout today, and say in the report what
  changed for them.
- **A `./stack` with the marker**: it is already this contract's. Change only what
  `.jst/STACK.md`'s *Changes to the existing stack* lists, one row at a time, and nothing else;
  the human uses it today.
- **A hand-written `.jst/bootstrap.sh`**: it becomes the wrapper. Everything it did that the
  document keeps moves into `./stack`'s `bootstrap`/`start` first, so nothing is lost.
- **A hard-coded port or URL in the app** an instance can't run with: the smallest change that
  reads it from the environment and keeps the default, in the same commit; say so in the README
  and the report.

## The verbs and the steps

- `start`, `stop`, `teardown`, `status`, `bootstrap`, each with `--instance N` (an instance) and
  without it (the main checkout; `teardown` refuses there). Every verb is idempotent.
- `--instance N` must be in one of the four ranges (`check_ranges`, `in_ranges`), or an N whose home
  still has an `owner` file (an instance from before the ranges, kept until its teardown).
- `bootstrap` (and so `start`) records N first: `own_instance` creates the home's `owner` file
  exclusively, and exits 3, touching nothing, when another checkout holds N. `teardown` refuses
  (exit 2) another existing checkout's N and removes `owner` last, so N is free again.
- Each verb is a list of **named steps** (`step "<name>" <function>`), so a failure says where.
  The first step of `bootstrap` and `start` is **"Check the host"**: every prerequisite in
  [`host.md`](host.md) the stack needs, read-only, `NOT DONE: <what>: <recipe>` when one is
  missing.
- `start --instance N` waits until every service answers, then prints the **last stdout line**
  `{"urls": {"<label>": "<url>", …}}`. Progress goes to stderr only.
- `teardown --instance N` **refuses with exit 3** while a service of N runs, touching nothing;
  it removes everything N made except its logs.
- Exit codes: 0 done; 1 a step failed; 2 refused before touching anything; 3 teardown while
  running, or a bootstrap's N held by another checkout.

### The main checkout's verbs

`clone`, `discard` and `update` are the contract's for every project, generic: take the example's
[`stack.d/main.sh`](examples/vite-spa/stack.d/main.sh) unchanged, and dispatch them from `./stack`
(`main_verb "$VERB" "${ARGS[@]}"`, after the arguments are read and the ranges checked). They run in
the main checkout only and end on one JSON line each (the contract's table).

- `clone <name> [--base <b>]` and `discard <name> [--confirm]` need nothing from the project: git,
  `.gitmodules` (a workspace's members), the worktrees folder (`WORKTREES_DIR`, `CF_WORKTREES_DIR`)
  and the instance verbs. Two of those the project's `./stack` must allow: `stop` and
  `teardown --instance N` in the main checkout, for an orphan's N (`discard` of a playground whose
  folder is gone ends there), refusing another existing checkout's; and a bootstrap step of its own
  may exit 3, which `clone` tells from "N held" by the `owner` file, so it is never read as a race.
- `update` asks `./stack` what only the project knows, as functions:

| Hook | The project's answer |
| -- | -- |
| `SERVICES` | its services, in start order |
| `update_needs <repo> <files>` | the services the changed files need restarted (a dependency file; code a running service keeps loaded, not what it hot-reloads) |
| `update_install <repo> <files>` | install what the change brings (`yarn install --frozen-lockfile`, `uv pip install -r …`) |
| `update_migrate` | migrate the main checkout's data (`manage.py migrate`), or `return 0` |
| `update_running <svc>` | whether `<svc>` runs from the main checkout (its PID file) |
| `update_busy <svc>` | what `<svc>` runs that a restart would kill: 0 idle, 3 busy (its line names it), 4 can't tell; a service that holds no work answers idle |
| `update_restart <svc>` | restart it, as the stack's own restart does |

`update` decides before it pulls: while a service it would restart is busy, it pulls nothing (exit 3,
or 4). A workspace whose `update` spans its members (this workspace's own) writes them in its root
`./stack` the same way. `logs`, `restart` and `help` stay the project's own daily-use verbs.

## The values

`stack.d/resources.conf` holds every name and port; `./stack` reads it with `read_conf`.
Propose new values with `stack-resources.sh propose`, which checks them against the host and
every other project's `resources.conf` it can find; keep an existing stack's values.

| Key | What |
| -- | -- |
| `NAME_PREFIX` | every name an instance makes: `<NAME_PREFIX>-i<N>` |
| `ISSUE_RANGE`, `PLAYGROUND_RANGE`, `JOB_RANGE`, `TRIAL_RANGE` | one aligned power-of-two block per kind (`stack-resources.sh propose` gives `64-127`, `128-191`, `192-223`, `224-239`; the rest spare): an issue's N is the range's first + its key's number mod the size, else the next free one; a playground's, a job's and the trial's the lowest free of its range. A value the file has is kept: the user may have changed it |
| `PORT_BASE`, `PORT_COUNT`, `PORTS_PER_INSTANCE` | instance N's ports: `PORT_BASE + (N - 1) × PORTS_PER_INSTANCE` onward; the highest N's must fit |
| `WORKTREES_DIR` | optional: where `clone` puts a playground (absolute, or relative to the main checkout); unset, `<main checkout>-worktrees`. Leave it out when it differs from machine to machine: `repos.sh playground` sets `CF_WORKTREES_DIR` from `.jst/` |
| `SUBNET` | a private `/16`: instance N gets `<a.b>.N.0/24` |
| `SHARED_PORTS` | the main checkout's ports of the services an instance can't start without (the README's *Shared services that must already run*), e.g. `29392,52790`; none → leave it out. The trial checks them before it starts anything |
| the project's own | the main checkout's ports, anything else the stack reads |

## The hook

The executor runs `.jst/bootstrap.sh` in every new issue worktree, fail-soft, with `JST_INSTANCE`
(N, already assigned and claimed by `instance.sh assign`) among its `JST_*` variables. Run by
hand, without it, a hook takes N from the worktree's claim, the owner files `instance.sh lookup`
reads (a hook can't know where the plugin is installed). It never computes N from the issue key:
two keys can share that number, and the hook would then act on the other issue's instance. Write
both hooks as:

```bash
#!/usr/bin/env bash
# .jst/bootstrap.sh: start this issue worktree's instance (written by jst-stack).
# The executor runs it with JST_INSTANCE set; by hand it starts the instance this worktree
# claimed (JST_INSTANCE=<N> to name it).
set -euo pipefail
cd "$(dirname "$0")/.."
if [ -z "${JST_INSTANCE:-}" ]; then
  # This worktree's N (instance.sh lookup: the owner file naming it), never computed here.
  prefix=$(sed -n 's/^NAME_PREFIX=//p' stack.d/resources.conf); here=$(pwd -P)
  JST_INSTANCE=$(for f in "$HOME/.local/state/$prefix"/i*/owner; do
    [ "$(cat "$f" 2>/dev/null)" != "$here" ] || { f=${f%/owner}; echo "${f##*/i}"; }; done)
  case $JST_INSTANCE in
    '') echo "bootstrap: $here has no instance claimed: the executor assigns one (instance.sh assign <KEY>)" >&2; exit 2 ;;
    *[!0-9]*) echo "bootstrap: $here holds several instances (${JST_INSTANCE//$'\n'/ }): JST_INSTANCE=<N> .jst/bootstrap.sh" >&2; exit 2 ;;
  esac
fi
exec ./stack start --instance "$JST_INSTANCE"
```

```bash
#!/usr/bin/env bash
# .jst/teardown.sh: stop and remove this issue worktree's instance (written by jst-stack).
# Run it by hand before removing the worktree: it tears down the instance this worktree
# claimed (JST_INSTANCE=<N> to name it, when it holds several).
set -euo pipefail
cd "$(dirname "$0")/.."
state="$HOME/.local/state/$(sed -n 's/^NAME_PREFIX=//p' stack.d/resources.conf)"; here=$(pwd -P)
if [ -z "${JST_INSTANCE:-}" ]; then
  # This worktree's N (instance.sh lookup: the owner file naming it), never computed here.
  JST_INSTANCE=$(for f in "$state"/i*/owner; do
    [ "$(cat "$f" 2>/dev/null)" != "$here" ] || { f=${f%/owner}; echo "${f##*/i}"; }; done)
  case $JST_INSTANCE in
    '') echo "teardown: $here has no instance claimed: nothing to tear down" >&2; exit 2 ;;
    *[!0-9]*) echo "teardown: $here holds several instances (${JST_INSTANCE//$'\n'/ }): JST_INSTANCE=<N> .jst/teardown.sh" >&2; exit 2 ;;
  esac
fi
# Only an N this worktree owns (instance.sh owner <N>), never another's or an unclaimed one.
owner=$(cat "$state/i$JST_INSTANCE/owner" 2>/dev/null || true)
if [ "$owner" != "$here" ]; then
  echo "teardown: N=$JST_INSTANCE is not $here's (owner: ${owner:-none}): nothing torn down" >&2; exit 2
fi
./stack stop --instance "$JST_INSTANCE"
./stack teardown --instance "$JST_INSTANCE"
# The worktree is about to go: release its claim (instance.sh release).
rm -f "$state/i$JST_INSTANCE/owner"
```

`teardown.sh` acts only on an N the worktree owns, so a mistyped `JST_INSTANCE` can't stop
another worktree's instance (a leftover nobody owns is torn down by hand,
`./stack teardown --instance N`). It releases the claim itself because a stack's `teardown`
may keep the home's `owner` file, and a claim left behind becomes a stale one once the
worktree is removed. A
`toolchain` project's hook makes the venv instead (its pattern page). Keep both executable.

## Rules

- Never touch the main checkout's own services or data from an instance; copy what it needs.
- Never print a secret; generate an instance's secrets once and keep them until `teardown`.
- Kill by PID file (a process group), never by name: `pkill -f vite` kills every instance.
- Never `git submodule deinit` or change git config in a checkout (`clone`'s branches and
  `discard`'s removals aside).
- Optional parts are switches in the environment (the contract's *The environment*); name
  them in `stack.d/README.md`.
- Find the main checkout with the contract's `main_worktree` (the git common dir's parent,
  or its `core.worktree` inside a submodule), never `git worktree list`'s first entry alone.

## Checking it

Never run `./stack`, the app, Docker or an install while writing: the trial does that
(`stack-trial.sh`: an instance's whole lifecycle, then `clone`, `discard` and `update` in a
scratch main checkout). Check what you can without running it: `bash -n stack`, `bash -n` every
script under `stack.d/` and `.jst/`, `shellcheck` if it exists, `chmod +x` on `./stack` and
the hooks, and `stack-resources.sh check`.
