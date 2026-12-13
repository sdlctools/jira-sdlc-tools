<!-- Started from ControlFreak's stack contract (controlfreak@7af306f:
plugins/controlfreak/skills/space-init/instances/stack-contract.md). Owned here and changed as jira-sdlc needs:
version 2 (item 410) added the main checkout's verbs and the instance ranges; ControlFreak's copy is no constraint. -->

<!-- contract: stack-verbs (contracts/stack-verbs.txt): the jira-sdlc web app parses it -->

<!-- contract: stack-main-verbs (contracts/stack-main-verbs.txt): repos.sh playground and the web app parse it -->

# The stack contract, version 2

What a caller needs from a project's own `./stack`, and nothing more. The callers are the
jira-sdlc executor (an issue worktree's instance, through `.jst/bootstrap.sh`), `repos.sh playground`,
the trial (`stack-trial.sh`), and the jira-sdlc web app. The project owns the tool: it runs the
stack in the main checkout every day, and a caller uses the same tool for an instance. **The
dependency points one way**: a project's `./stack` needs neither the plugin nor the app, so every
verb here works in a checkout that has neither. Everything else a stack does (`logs`,
`restart api`, project-only verbs) is the project's own.

## Files

```text
./stack                    the tool: bash, executable, the verbs below
stack.d/resources.conf     the stack's host resources (below); read by ./stack and by callers
stack.d/README.md          what the stack decided and why (readme-spec.md)
stack.d/…                  anything else the tool needs (helpers, compose files)
```

Line 2 of `./stack` is the marker, exactly:

```bash
# controlfreak-stack-contract: 2
```

(The name is historical: the contract started in ControlFreak.) A `./stack` without it is
read for knowledge only; one with an older version is named by statuscheck, whose remedy is
re-running `jst-stack`.

## The verbs a caller runs

### An instance's

| Verb | Does | Exit |
| -- | -- | -- |
| `./stack start --instance N` | prepares the checkout if needed (as `bootstrap`), starts instance N and **waits until every service answers**; the **last stdout line** is `{"urls": {"<label>": "<url>", …}}` | 0 up; 1 a step failed; 3 N is another checkout's |
| `./stack stop --instance N` | stops instance N's services; data and files stay | 0; 1 |
| `./stack teardown --instance N` | removes everything instance N made (containers, volumes, networks, files), except its logs, and frees N (below); **refuses (exit 3) while a service still runs**, touching nothing | 0; 1; 3 |
| `./stack status --instance N` | reports instance N | 0 only when every service answers |
| `./stack bootstrap --instance N` | records N as this checkout's (below), then prepares the checkout (env file, dependencies) without starting anything | 0; 1; 3 N is another checkout's |

Without `--instance`, the same verbs act on the main checkout (`teardown` refuses there).
Every verb is **idempotent**: `start` on a running instance leaves it running, `stop` and
`teardown` on a stopped or absent one succeed. A bad `--instance` (not an integer in one of the
stack's ranges, or `007`; an N outside them whose home still holds an `owner` file is not bad: a
checkout keeps its N until its teardown), a bad `resources.conf` (below) or a bad environment exits **2 before
touching anything**.

### The main checkout's

Run in the main checkout only; with `--instance`, or from any other worktree, they exit 2. Each is
a composition of what the contract already has: git, the worktrees folder, the instance numbers
and the verbs above.

| Verb | Does | Exit |
| -- | -- | -- |
| `./stack clone <name> [--base <b>]` | a playground: branch `playground/<name>` in the repo, from `origin/<b>` (default: the branch the main checkout is on), and in every member, each from `origin/<its .gitmodules branch>` (`submodule.<name>.branch`, by the member's submodule name, not its path; else `<b>`), none tracking a remote, nothing pushed; its worktree `<worktrees folder>/worktree-playground-<name>`; its N, the lowest free one of `PLAYGROUND_RANGE` (taken by its `bootstrap`: only one that answers 3 **and** whose `owner` names another checkout was taken meanwhile, and the next free one is tried; any other failure, a step's own exit 3 too, ends the clone on that N; every N taken meanwhile takes the worktree back and refuses, as no free N does); then `./stack bootstrap --instance N` in the worktree. Nothing is started. The **last stdout line** is `{"playground": {"name": "<name>", "path": "<worktree>", "branch": "playground/<name>", "instance": N}}` | 0 made; 1 a step failed: once the worktree is made it stays and the line is still printed (`discard` removes it), before that everything its own `git worktree add` made is taken back, and nothing else; 2 refused, nothing made, no line: a bad name (lowercase letters, digits and single hyphens, 50 characters at most), the branch already in any repo or on any origin, the worktree's path taken (a folder there, or a worktree git still lists there, its folder deleted: never the clone's to remove), no worktrees folder, no free N (at the start, or every one taken meanwhile) |
| `./stack discard <name> [--confirm]` | the playground's worktree (the one git lists on `playground/<name>`) and its branch in the repo and every member: first what would be lost, per repo, uncommitted or untracked paths and commits on no remote (the root's `git rev-list HEAD --not --remotes`; a member's `HEAD --branches`, and `refs/stash` when it has one, `--not --remotes`, since its git dir, every branch in it, goes with the worktree; never its tags, which a release can hold on no branch); any, without `--confirm`, refuses (exit 3) and the **last stdout line** is `{"would_lose": {"<repo>": {"uncommitted": <n>, "unpushed": <n>}, …}}` (`.` the root), touching nothing. Then `stop` and `teardown` of its instance, `git worktree remove --force`, `git branch -D playground/<name>` wherever it is left. The logs stay, as `teardown`'s. The **last stdout line** is `{"discarded": {"name": "<name>", "path": "<worktree>", "instance": N}}` (`null` for what there was none of: a playground already gone is discarded). A worktree whose folder was deleted by hand still counts: what would be lost is then the commits on no remote of the root's worktree HEAD and branch, and of each member's git dir (still in the repo's `.git/worktrees/<id>/modules/<submodule name>`: git keys it by the name, not the path), counted the same way, wherever they point (another branch, a detached HEAD, a stash); a root left on a detached HEAD is found at its path (compared with symlinks and `..` resolved), and its own entry removed too; a git dir there that matches no member's name refuses (exit 2), its orphan instance is stopped and torn down from the main checkout, and that one worktree's git entry is removed (never a blanket `git worktree prune`, which would drop other deleted worktrees' commits too). What can't be read refuses (exit 2), never counts as nothing to lose | 0 discarded; 1 a step failed (a rerun finishes it); 2 refused, nothing touched: a bad name, or a repo of the worktree on another branch (it is no longer only a playground: an issue's work, which `teardown` and the issue's own removal handle); 3 work would be lost |
| `./stack update` | the main checkout and every member checked out in it, each on its own branch: fetches, then works out which services the new commits need restarted (the stack's rule: a dependency file, code a running service keeps loaded). **While one of those runs work a restart would kill** (the stack's busy check), it refuses (exit 3) and the **last stdout line** is `{"busy": {"<service>": "<what runs>"}}`; while that can't be read, exit 4 and `{"busy": {"<service>": null}}`; nothing is pulled either way. Otherwise it fast-forwards each repo (one with uncommitted tracked changes, or on a detached HEAD, is skipped, and named), installs what changed (dependencies), migrates, and restarts only the services that need it and run. The **last stdout line** is `{"updated": {"repos": {"<repo>": {"from": "<sha>", "to": "<sha>"}, …}, "skipped": {"<repo>": "<why>", …}, "restarted": ["<service>", …]}}` | 0 updated (nothing new is an update too); 1 a step failed (a pull, an install, the migration, a restart); 2 refused; 3 busy; 4 can't tell |

`update`'s caller: the app and the lead update each station's main checkout after every landing.
Its report for a human goes to stderr, as every verb's progress does.

## Named steps

Each verb is a list of named steps. Before a step, stderr gets `::step::<name>`; if it fails,
`::step-failed::<name> (exit <code>)`, and the verb ends with that code. Callers read the
markers to say which step failed. Progress goes to stderr; stdout carries only what a caller
reads (the verbs' JSON lines, `status`'s report). The example's `step` helper is in
`examples/vite-spa/stack.d/lib.sh`.

## `stack.d/resources.conf`

Plain `KEY=value` lines and `#` comments: no quotes, spaces, `$`, backquotes or backslashes in
a value. The tool refuses any other line, so it and every caller read the same values.

| Key | Meaning |
| -- | -- |
| `NAME_PREFIX` | every name an instance makes: `<prefix>-i<N>` (containers, networks, compose projects) |
| `ISSUE_RANGE` | `<first>-<last>`: the instance numbers of issue worktrees (below) |
| `PLAYGROUND_RANGE` | `<first>-<last>`: the playgrounds' |
| `JOB_RANGE` | `<first>-<last>`: the web app's job environments' |
| `TRIAL_RANGE` | `<first>-<last>`: the trial's (`stack-trial.sh`) |
| `SUBNET` | optional: a private `/16`; instance N gets `<a.b>.N.0/24` |
| `PORT_BASE`, `PORT_COUNT` | optional: the host port block the stack uses |
| `PORTS_PER_INSTANCE` | with a port block: instance N uses `PORT_BASE + (N - 1) × PORTS_PER_INSTANCE` onward |
| `SHARED_PORTS` | optional: the main checkout's ports, comma-separated, of the services every instance needs running (a broker, the database a seed copies); the trial refuses to start while nothing listens on one |
| `WORKTREES_DIR` | optional: the worktrees folder, where `clone` puts a playground; absolute, or relative to the main checkout; unset, `<main checkout>-worktrees`. `CF_WORKTREES_DIR` overrides it |

**A valid file**: the four ranges are **aligned power-of-two blocks**: each holds a power of two
of numbers and starts on a multiple of its size (`64-127`, `192-223`), so with `SUBNET` each kind
is one CIDR (`64-127` is `<a.b>.64.0/18`); no range holds 0 (the main checkout) or passes 1000, and
none overlap. A misaligned range is refused, naming the nearest aligned block. Numbers in no range
are spare: a new kind later takes an aligned block of them, and nothing is renumbered. With a port
block, the highest N's ports fit in it (`highest N × PORTS_PER_INSTANCE ≤ PORT_COUNT`); with `SUBNET`, the highest N is 254 at most. A stack refuses any other file (exit 2,
naming the key and the fix) before touching anything. The plugin also checks it against every
other `stack.d/resources.conf` on the machine (`stack-resources.sh check`, statuscheck's stack
row): no shared prefix, port or subnet.

`jst-stack` proposes every value, clear of the machine's other stacks; the user may change any of
them by hand, and a regeneration keeps the file's values.

The project's own keys (the main checkout's ports, anything else the stack reads) sit beside
them; callers ignore those.

## Instance numbers

An instance's number N comes from rules every caller applies the same way, with no registry:

| A checkout on | Is | Its N |
| -- | -- | -- |
| `feature/<KEY>-…`, `hotfix/<KEY>-…`, a story's branch | an issue's worktree | `<first> + (<the key's number> mod <the range's size>)` of `ISSUE_RANGE` (`JSW-128` in `64-127` is 64); when another checkout holds that N (an instance nobody tore down, its key a multiple of the size apart), the next free N of the range after it, wrapping round: as many issue instances at once as the range holds |
| `playground/<name>` | a playground | the lowest N of `PLAYGROUND_RANGE` not in use (`clone` picks it) |
| `job/<id>` | the web app's job environment | the lowest N of `JOB_RANGE` not in use (the app picks it) |
| the trial's scratch checkout | the trial | the lowest N of `TRIAL_RANGE` not in use |
| the main checkout's branch | the main checkout | none: the verbs without `--instance` |

**In use** means N's home holds an `owner` file: the instance home is the one record. The home
is `~/.local/state/<NAME_PREFIX>/i<N>` (below), and `owner` holds the real path of the checkout
whose instance it is.

- `bootstrap --instance N` (so `start` too) records N first: it makes the home (`mkdir -p`) and
  creates `owner` exclusively (bash's `set -C`: two checkouts racing for one N, one wins). An
  `owner` naming this checkout is its own N: it goes on. One naming another checkout refuses
  (exit 3), touching nothing, and says which: **held** by `<path>` (that checkout exists: the
  caller picked an N in use, or lost a race for it, and picks again by its kind's rule), or an **orphan** of `<path>` (gone: its
  instance was never torn down; `./stack teardown --instance N` from the main checkout removes
  it). An orphan is never reused silently.
- `teardown --instance N` frees N: it removes `owner` last, after everything else. From the
  main checkout it (and `stop --instance N` before it) acts on an orphan, which is how `discard` ends a
  playground whose folder is gone; it refuses (exit 2) an N another existing checkout
  holds.
- **A checkout's N**, for any caller: the home whose `owner` names it, when there is one (a
  checkout keeps its N until its teardown, whatever the rules say now); otherwise its kind's
  rule above. An N is freed by its instance's teardown (the app's Wipe runs it), and the rules
  reuse it.

## The environment

A caller runs the verbs from the checkout under test (the main checkout's from the main
checkout). The tool reads:

| Variable | When unset |
| -- | -- |
| `CF_INSTANCE_HOME`: instance N's private directory (env file, PID files, logs, `owner`); it exists | `~/.local/state/<NAME_PREFIX>/i<N>`, created `0700` |
| `CF_MAIN_CHECKOUT`: the repo's main checkout (shared dependencies, local settings, ignored files to copy) | the repository's main worktree |
| `CF_WORKTREES_DIR`: the worktrees folder (`clone`) | `WORKTREES_DIR` in `resources.conf`, else `<main checkout>-worktrees` |

The jira-sdlc executor sets none of them: the defaults are the point, so the stack runs the
same from a terminal, the executor, and any caller. `repos.sh playground` sets
`CF_WORKTREES_DIR` to the project's `WORKTREES_DIR` (`.jst/`), so its playgrounds and its issue
worktrees share a folder. A caller that sets `CF_INSTANCE_HOME` (the trial) keeps N's record
where no other caller looks: it picks an N none of them would. The names keep their `CF_`
prefix because they are the contract's.

**Finding the main worktree** from a checkout: the git common dir's parent in a plain repo,
but inside a submodule the common dir is `<workspace>/.git/modules/<member>`, whose parent is
not a checkout (and `git worktree list` names that gitdir too). There, the checkout is the
gitdir's `core.worktree`, relative to the gitdir:

```bash
main_worktree() {
  local common wt
  common=$(git -C "$1" rev-parse --path-format=absolute --git-common-dir 2>/dev/null) || return 0
  wt=$(git config --file "$common/config" core.worktree 2>/dev/null || true)
  if [ -n "$wt" ]; then (cd "$common" && cd "$wt" && pwd); else dirname "$common"; fi
}
```

**The stack's own switches come from the environment**: a choice an instance may or may not
want (`WITH_FACEKIT=1`, `TTS_DEVICE=cuda:0`) is a variable the stack reads with a default
(`${WITH_FACEKIT:-0}`), never a separate verb or a file edit; `status` says which way it
went. Names are upper case and never `CF_*`.

## Rules

- Never touch the main checkout's own services or data from an instance; copy what an instance
  needs. (`update` is the main checkout's own.)
- Never print a secret; generate an instance's secrets once and keep them until `teardown`.
- Names, ports and addresses only from `stack.d/resources.conf` and the instance number.
- Never `git submodule deinit` or change git config in a checkout, except the branches `clone`
  makes and `discard` removes.
- Never push: a playground is local until someone converts it to an issue.
