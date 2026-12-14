# stack: a working instance of the app in every checkout

> **Bash only.** The stack contract, `./stack` and the plugin's scripts are bash, tested on
> Linux. **On Windows, run Claude Code and the stack inside WSL**; native Windows isn't
> supported.

A Claude Code plugin with two skills that give a project a `./stack`: one tool that runs the
app in the main checkout every day and as **instance N** in any other checkout (an issue's
worktree, a playground, a job's environment), each on its own ports, data and names, side by side.

| Skill | Does | Ends on |
| -- | -- | -- |
| `/stack:survey` | reads the repo as a new team member would, decides its member repos once, asks at most four questions, and writes `stack.d/STACK.md`: what runs, and what another checkout shares with the main checkout or gets its own copy of | `SURVEY WRITTEN <branch>` · `SURVEY NOT WRITTEN: <reason>` |
| `/stack:build` | writes `./stack` and `stack.d/` from the confirmed document (stack contract 3), then tries it end to end with the trial, fixing what fails (two rounds per run) | `STACK WRITTEN <branch>` · `STACK WRITTEN, TRIAL NOT RUN: <reason> <branch>` · `STACK WRITTEN, TRIAL FAILED: <step> <branch>` · `STACK SKIPPED <branch>` · `STACK NOT WRITTEN: <reason>` |

The marker is the last line of each run, for a host that runs the skills headless.

## Using it

```bash
claude plugin marketplace add sdlctools/jira-sdlc-tools
claude plugin install stack@jira-sdlc-tools
```

Then, from the project's root (a workspace's root, with member repos):

1. `/stack:survey` → the document on the local branch `stack/survey`. Review it, and deliver it
   into your base branch (merge it, or push it and open a pull request).
2. `/stack:build` → `./stack` and `stack.d/` on the local branch `stack/build`, tried. Review and
   deliver it the same way.

**The plugin never pushes.** Each skill works in its own worktree
(`<main checkout>-worktrees/worktree-stack-survey`, `…-build`), commits on its local branch and
names it in its marker; delivering the branch is yours, or your host's (jira-sdlc pushes it and
opens the pull request with its own credentials). A project with no `.jst/` and no host works
the same.

Options, from the environment or as the skill's arguments (`/stack:build STACK_TRIAL=no`); none
is needed:

| Option | Skills | Means | Unset |
| -- | -- | -- | -- |
| `STACK_BASE` | both | the branch to read and to cut the skill's branch from | the branch the main checkout is on |
| `STACK_WORKTREES_DIR` | both, and `./stack clone` | the worktrees folder | `<main checkout>-worktrees` |
| `STACK_MEMBERS` | survey | a host's list of member repos: a suggestion only, the survey decides | none |
| `STACK_CONFS` | build | other projects' `stack.d/resources.conf`, colon-separated | `find ~ -maxdepth 5 -path '*/stack.d/resources.conf'` |
| `STACK_PREFIX` | build | the `NAME_PREFIX` to propose | the repo's name, lower case |
| `STACK_TRIAL` | build | `yes` or `no`: run the trial without asking | asked |
| `STACK_HOST_HOOKS` | both | the host hook option: a host's per-checkout hook files (space-separated paths from the project root, e.g. jira-sdlc's `.jst/bootstrap.sh .jst/teardown.sh`), which the host stops calling on a contract-3 stack: the survey records them (`Host hooks: delete …`), the build deletes them in its commit; a `toolchain` project (no `./stack`) keeps them | left as the project has them |

## What `./stack` does (stack contract 3)

```bash
./stack start                                   # the main checkout's app
./stack start --instance auto --kind issue      # in another checkout: the lowest free N of ISSUE_RANGE (16-31), recorded
./stack status --instance auto                  # its first line names N
./stack teardown --instance auto                # removes what N made (logs stay) and frees N
./stack clone <name> / discard <name> / update  # the main checkout's: a playground made and removed, a pull applied
```

`./stack` hands out its own instance numbers: N's home, `~/.local/state/<NAME_PREFIX>/i<N>`,
holds an `owner` file naming the checkout, created exclusively, so two checkouts never share an
N and no registry is needed. The default ranges are small (trials 2-3, jobs 4-7, playgrounds 8-15, issues 16-31), and
each instance gets the project's long-running services' count of ports, rounded up to a power of two: a block of
32 × that per project. The members are `stack.d/STACK.md`'s `Members:` line. The whole
contract: [`skills/_shared/contract.md`](skills/_shared/contract.md).

## Inside

| Path | What |
| -- | -- |
| `skills/survey/`, `skills/build/` | the two skills |
| `skills/_shared/contract.md` | the stack contract, version 3 |
| `skills/_shared/survey-method.md`, `stack-doc-template.md` | how the survey reads a repo, and its document |
| `skills/_shared/writing-guide.md`, `readme-spec.md`, `host.md`, `patterns/` | how the build writes a stack, per run pattern |
| `skills/_shared/examples/vite-spa/` | a complete small stack: copy its `stack.d/lib.sh` and `main.sh` |
| `skills/_shared/scripts/` | `stack-worktree.sh` (the skills' branch and worktree), `stack-resources.sh` (propose and check the host resources), `stack-hooks.sh` (a host's hook files: the survey's line, the build's deletion), `stack-trial.sh` (the trial), `_stack.sh` (their helpers) |

The checks, from a checkout of the marketplace repo: `bash scripts/check-stack.sh` (the example's
numbering, clone and discard, the scripts (propose's layout and block, the host hook option), and the example's whole
trial, with Node faked).
