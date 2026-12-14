---
name: build
description: Build a project's `./stack` from its confirmed `stack.d/STACK.md` (written by `/stack:survey`) — the stack contract 3's tool that runs the app in the main checkout and as instance N in any other checkout, handing out its own instance numbers (`--instance auto --kind issue|job`), and makes, removes and updates checkouts (clone, discard, update) — plus `stack.d/`, then tries it end to end with the trial (bootstrap, start, its URLs, status, restart, teardown, a leak check, then clone, discard and update in a scratch main checkout), with at most two fix rounds per run. For a project that already has a contract-3 stack, changes only what the document lists. Commits on the local branch `stack/build` in its own worktree; never pushes. Bash only (Windows through WSL).
disable-model-invocation: true
allowed-tools: Bash(bash "${CLAUDE_PLUGIN_ROOT}/skills/_shared/scripts/stack-worktree.sh" *), Bash(bash "${CLAUDE_PLUGIN_ROOT}/skills/_shared/scripts/stack-resources.sh" *), Bash(bash "${CLAUDE_PLUGIN_ROOT}/skills/_shared/scripts/stack-trial.sh" *), Bash(bash "${CLAUDE_PLUGIN_ROOT}/skills/_shared/scripts/stack-hooks.sh" *), Bash(bash -n *), Bash(shellcheck *), Bash(chmod *), Bash(rmdir *), Bash(find *), Bash(printenv *), Bash(cp *), Bash(git *), Bash(jq *), Bash(cat *), Bash(ls *), Bash(cd *), Bash(mkdir *), Bash(printf *), Bash(echo *), Bash(sed *), Bash(awk *), Bash(grep *), Bash(head *), Bash(tail *), Bash(wc *), Bash(sort *), Bash(test *), Read, Grep, Glob, Write, Edit, AskUserQuestion
---

<!-- contract: setup-markers (contracts/setup-markers.txt) — in the jira-sdlc plugin: the last line's markers are read
by hosts (the jira-sdlc web app runs this skill headless and delivers the branch they name); change them only with
their readers. -->

You are building **the user's project's stack**: the tool that runs the app in the main
checkout every day and as **instance N** in any other checkout (an issue's worktree, a playground,
a job's environment), so each gets a fully working copy of the app beside the others. `./stack`
hands out its own instance numbers, makes and removes a playground (`clone`, `discard`) and
updates the main checkout (`update`), with no plugin and no host: the stack contract's version 3.
You build it from one input, the confirmed `stack.d/STACK.md`, and prove it with the trial.

**Conventions** (as in `/stack:survey`): run from the project root (with member repos, the
workspace's root); bash only (on Windows outside WSL, stop:
`STACK NOT WRITTEN: Windows: run it in WSL`); scripts run by their literal path,
`bash "${CLAUDE_PLUGIN_ROOT}/skills/_shared/scripts/<X>.sh" …` (unset → `../_shared/scripts/` from
this skill's folder), never through a variable, and files are written with the Write tool; **never
open an ignored env or secrets file** (their paths are facts, their contents are not); **never
push, never open a PR**: everything is committed on the local branch `stack/build`, and the host
(or the person) delivers it.

**Options**, from the environment (read them with
`printenv STACK_BASE STACK_WORKTREES_DIR STACK_CONFS STACK_PREFIX STACK_TRIAL STACK_HOST_HOOKS`) or the skill's
arguments (`/stack:build STACK_TRIAL=no`: an argument wins); none is needed:

| Option | Means | Unset |
| -- | -- | -- |
| `STACK_BASE` | the branch the document is read on, and `stack/build` cut from | the branch the main checkout is on |
| `STACK_WORKTREES_DIR` | the folder the build's worktree goes in | `<main checkout>-worktrees` |
| `STACK_CONFS` | other projects' `resources.conf` files, colon-separated (jira-sdlc passes its registry's) | found by path (step 3) |
| `STACK_PREFIX` | the `NAME_PREFIX` to propose for a new stack | the repo's name, lower case |
| `STACK_TRIAL` | `yes` or `no`: run the trial without asking | asked (step 3) |
| `STACK_HOST_HOOKS` | the host hook option: the host's per-checkout hook files, space-separated paths from the project root (`.jst/bootstrap.sh .jst/teardown.sh`), which it stops calling on a contract-3 stack: deleted in the build's commit (step 5), as the document's `Host hooks: delete …` line's are; never for a `toolchain` project, which gets no `./stack` and still needs them | only the document's line: `keep`, or none, leaves them as the project has them |

**The last line of your final message is the marker**, `<branch>` being `stack/build`:

| Marker | When |
| -- | -- |
| `STACK WRITTEN <branch>` | written, and the trial passed |
| `STACK WRITTEN, TRIAL NOT RUN: <reason> <branch>` | written, untried (step 6) |
| `STACK WRITTEN, TRIAL FAILED: <step> <branch>` | written, and the trial still fails after this run's two fix rounds (step 6) |
| `STACK SKIPPED <branch>` | a `toolchain` project: no `./stack`, only `stack.d/README.md` |
| `STACK NOT WRITTEN: <reason>` | stopped before writing |

References, in `../_shared/`, read when step 3 says so: `writing-guide.md` (what to write, from
which example), `contract.md` (the contract), `readme-spec.md` (`stack.d/README.md`), `host.md`
(host checks), `patterns/*.md` (one per run pattern), `examples/vite-spa/` (a complete small
stack).

## 1 · The branch and its worktree

```bash
bash "${CLAUDE_PLUGIN_ROOT}/skills/_shared/scripts/stack-worktree.sh" build
```

Exit and rows as in `/stack:survey`'s step 1 (0 ready, `worktree=` is `<W>`; 2 refused → stop with
`STACK NOT WRITTEN: <error>`; 3 no worktrees folder → ask, then `--create-dir`). Then:

- **`doc=absent`** → stop: the stack is built from a confirmed survey. If a local `stack/survey`
  branch exists (`git -C "<main>" show-ref --verify refs/heads/stack/survey`), it is waiting to be
  delivered into the base; otherwise run `/stack:survey`. Marker:
  `STACK NOT WRITTEN: no stack.d/STACK.md on <base>`.
- **An unchecked `- [ ]` under *Before the build* or *Open questions*** of `<W>/stack.d/STACK.md`
  → list them and stop (`STACK NOT WRITTEN: <n> items before the build`): they are the user's to
  settle, in the document.
- **`state=continue`**: an earlier run's work is on `stack/build`, not delivered yet (`commits=`;
  `git -C "<W>" log --oneline <base_sha>..`), with the base merged in when it had moved on
  (`merged=yes`). Nothing records how that run ended, so don't ask: read steps 2 and 3 for
  knowledge, make the changes the user asked for this time (none → none), then go to step 6, the
  trial at the branch's head, **with two fresh fix rounds**. A run that ended on a failed trial is
  retried that way; a passed one is confirmed (the base may have moved since).
- **`state=reset`**: the last build was delivered (by any kind of merge); a change now comes
  through the document's *Changes to the existing stack*.

## 2 · Read

In `<W>`: `stack.d/STACK.md`, the whole of it (its decisions are your spec, its *Changes to the
existing stack* your worklist when a stack exists, its `Members:` line the members), then any
existing `./stack` and `stack.d/`, and any per-checkout hook a host left (read for knowledge).
With member repos, read the members in the main checkout (`main=`).

## 3 · Plan, and ask

Read `writing-guide.md`, `contract.md` and the pattern page for the document's run pattern.
Then settle:

|  |  |
| -- | -- |
| **What you'll write** | `writing-guide.md` → *What the repo already has*: a new stack, a regeneration of one under an older marker or none, or only the document's change rows for one with `# stack-contract: 3`. A `toolchain` project: only `stack.d/README.md` |
| **Where** | the root, by the contract. Changes inside a member go on `stack/build` in that member too (step 5) |
| **The values** | from the document's *Instances and ports*: `bash "${CLAUDE_PLUGIN_ROOT}/skills/_shared/scripts/stack-resources.sh" propose --prefix <the existing NAME_PREFIX, else STACK_PREFIX, else the repo's name in lower case> --services <the long-running services' count> [--range <KIND>=<first>-<last> for each range the document sets apart from the defaults] [--subnet]`, with each other project's `resources.conf` as `--other <path>` (below). A document from before that section: the default ranges, and the *Components* that listen as the long-running services, for a new stack or a regeneration only. An existing file (`writing-guide.md` → *The values*): **a contract-3 stack keeps its `resources.conf`** unless a change row of the document changes its ranges or services (a document with no *Instances and ports* changes neither: its stack keeps 64-127 if that is what it has); a change row adds `--current <W>/stack.d/resources.conf --keep-base` (its block kept when the new one fits there). A stack under an older contract adds `--current <W>/stack.d/resources.conf` alone, and keeps its `NAME_PREFIX` (it names what its instances already made: containers, homes) and the main checkout's own ports (`MAIN_*`, or the project's names for them: `API_PORT`, `DB_PORT`; and `SHARED_PORTS`), nothing else |
| **The host's hooks** | the document's `Host hooks:` line and `STACK_HOST_HOOKS`: files to delete in step 5 once `./stack` does what they did; neither, or a `toolchain` project (no `./stack`: the host still runs them) → leave them |

Other projects' files: the script reads `STACK_CONFS` itself; without it, find them, paths only:
`find ~ -maxdepth 5 -path '*/stack.d/resources.conf' -not -path '*/node_modules/*' 2>/dev/null`.

Ask only what the document leaves open for the stack and the repo can't tell, in **one**
`AskUserQuestion` (at most four, recommendation first). Unless `STACK_TRIAL` says, include: *run
the trial now?* It starts an instance (containers, ports) in a throwaway checkout and removes it;
recommend yes. No answer can come (headless, refused) → take the recommendations, and mark them
*assumed* in the report.

## 4 · Write

By `writing-guide.md`: `./stack` (`# stack-contract: 3` on line 2), `stack.d/resources.conf`,
`stack.d/lib.sh` (the example's: `--instance auto`'s numbers and the members are in it),
`stack.d/main.sh` (the example's, unchanged: copy both with
`cp "${CLAUDE_PLUGIN_ROOT}/skills/_shared/examples/vite-spa/stack.d/<file>" "<W>/stack.d/"`, never retype them; `./stack` supplies `update`'s hooks: what needs a
restart, install, migrate, busy, restart), `stack.d/README.md` (every section of
`readme-spec.md`), and anything else the stack needs. Never write a per-checkout hook: a host runs
`./stack start --instance auto --kind issue` itself; what a host's hook did moves into `./stack`. A
stack under an older marker is regenerated from scratch, not patched (of its `resources.conf`, only
its `NAME_PREFIX` and the main checkout's own ports are kept). Start from the closest example; for a
contract-3 stack, change exactly the document's change rows and nothing else.

Rules that bite (the guide says why): names and ports only from `resources.conf` and N; never the
main checkout's services or data; kill by PID file, never by name; find the main checkout with
the contract's `main_worktree`; the members only from the `Members:` line; honor
`STACK_INSTANCE_HOME`, `STACK_MAIN_CHECKOUT` and `STACK_WORKTREES_DIR`; never print a secret.

Then the checks that need nothing running (you never run `./stack`, the app, Docker or an install
yourself; the trial does):

```bash
bash -n "<W>/stack"
bash -n "<W>/stack.d/<file>.sh"      # each file of stack.d/*.sh in turn
shellcheck -x "<W>/stack" <W>/stack.d/*.sh    # when shellcheck is installed
chmod +x "<W>/stack"
bash "${CLAUDE_PLUGIN_ROOT}/skills/_shared/scripts/stack-resources.sh" check "<W>/stack.d/resources.conf" --other …   # the same others as step 3
```

Fix what they report before going on.

## 5 · Commit, never push

Delete the host's hook files first (add `--hooks "<paths>"` only for a `STACK_HOST_HOOKS` the user
gave as an argument; the script reads the environment's, and the document's line, itself):

```bash
bash "${CLAUDE_PLUGIN_ROOT}/skills/_shared/scripts/stack-hooks.sh" delete "<W>"
```

It stages their removal (`deleted=`; empty: nothing to delete) for the commit below; never keep or
wrap them. It deletes only once `<W>/stack` carries `# stack-contract: 3` (step 4 wrote it): a `toolchain`
project gets no `./stack`, so its hooks stay (`kept=`): the host still runs them. Then commit in `<W>` only the stack's files (`stack`, `stack.d/`, the hook files' removal,
and the app change the guide allows) with
`stack build: <new stack | changes from stack.d/STACK.md> (<pattern>)`.

**A change inside a member**: put that member in `<W>` as a worktree of its own repo, on
`stack/build` from the commit the workspace records, commit there, then record it in the root.
An earlier run's member worktree is already there (`<W>/<member>/.git` exists): `stack-worktree.sh`
put it at the commit the root records (or kept its `stack/build`, continuing), so only
`git -C "<W>/<member>" switch -C stack/build` replaces the first three lines:

```bash
git -C "<W>" ls-tree HEAD -- <member>     # its third column is <sha>
rmdir "<W>/<member>"                       # the empty folder; absent already is fine
git -C "<main>/<member>" worktree add -B stack/build "<W>/<member>" <sha>
# … edit and commit in "<W>/<member>" …
git -C "<W>" add <member>
git -C "<W>" commit -m "stack build: <member> at its stack/build"
```

Never `git submodule update` in `<W>`, and never push: each member's `stack/build` is delivered
with the root's, members first.

## 6 · The trial

From the **main checkout** (it shares `<W>`'s commits), unless the user said not to:

```bash
git -C "<W>" rev-parse HEAD                  # <sha>
bash "${CLAUDE_PLUGIN_ROOT}/skills/_shared/scripts/stack-trial.sh" --ref <sha>
```

It prints a table (step | result | detail), the logs' folder, and `TRIAL PASSED` or
`TRIAL FAILED: <step>`. After the instance's lifecycle it tries the main checkout's verbs in a
scratch main checkout at `<sha>` (scratch origins): `clone`, `discard` refusing unpushed work then
`--confirm`, and `update` pulling a new commit, then nothing.

- **Passed** → `STACK WRITTEN stack/build`.
- **Failed**: read that step's `logs/<step>.err` (stderr, with the stack's `::step-failed::`
  marker) and `.out`, fix the cause in `<W>`, commit, and run the trial again at the new sha:
  **at most two fix rounds per run**. Still failing after them → stop: keep the branch with its
  commits and the trial's logs (never reset or delete them), and end on
  `STACK WRITTEN, TRIAL FAILED: <step> stack/build`.
- **Refused (exit 2)**: it never started (no marker, a bad `resources.conf`, no `Members:` line, no
  free instance): fix it, as a round. Refused because a `SHARED_PORTS` service of the main checkout
  isn't running: don't start it (it is the person's); the marker is
  `STACK WRITTEN, TRIAL NOT RUN: <what isn't running> stack/build`. The same marker, with the
  reason, when the user said not to run it.

A `toolchain` project has no trial: `STACK SKIPPED stack/build`.

## 7 · Report

Briefly: what you wrote or changed and why, the values, the host's hook files deleted (if any), the trial's outcome (its table), what the
person runs differently now in the main checkout (if anything: `./stack update` after a pull,
`./stack clone <name>` and `./stack discard <name>` for a playground; in another checkout
`./stack start --instance auto --kind issue`, `./stack status --instance auto`,
`./stack teardown --instance auto` before removing it), assumed answers, and the branches
(`stack/build` in the root, and in each member it changed). Then the next step: review and deliver
the branches into `<base>` (members first: merge them, or push them and open pull requests, the
person's or the host's). `<W>` can go once they are delivered.

After `TRIAL FAILED`, list both ways on, with full paths (the person has no
`${CLAUDE_PLUGIN_ROOT}`: write the path it stands for):

1. run `/stack:build` again: it continues on `stack/build`, with two fresh fix rounds;
2. fix it by hand on `stack/build` (in `<W>`), commit, and run only the trial from the main
   checkout: `bash <the plugin's path>/skills/_shared/scripts/stack-trial.sh --ref <sha>`.

Last line: the marker.
