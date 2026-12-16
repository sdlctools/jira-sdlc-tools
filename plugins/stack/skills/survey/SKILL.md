---
name: survey
description: Survey a project and write its stack document, `stack.d/STACK.md`, and its machine-read values, `stack.d/stack.conf` (stack contract 4) — what the project is (repo layout, its member repos, run pattern), each repo's base and production branch (the branch model the release workflows read), its components, which resources another checkout shares with the main checkout and which it gets its own copy of, a Mermaid diagram, and the open decisions — so every checkout can later run its own working instance of the app (`/stack:build` builds it from the document). A project with nothing to run (a library, a CLI) gets a short document: its type, its branches and its release. Reads the repo the way a new team member would, decides the members once, asks at most four questions, and commits the document and its values on the local branch `stack/survey` in its own worktree (moving a contract-3 stack to contract 4 in the same commit); in a workspace, each member with no `stack.d/stack.conf` of its own gets one (its own branches), committed on `stack/survey` in the member, its pointer moved by the survey's commit. Never pushes, never writes in the main checkout, never opens a secret file. Bash only (Windows through WSL).
disable-model-invocation: true
allowed-tools: Bash(bash "${CLAUDE_PLUGIN_ROOT}/skills/_shared/scripts/stack-worktree.sh" *), Bash(bash "${CLAUDE_PLUGIN_ROOT}/skills/_shared/scripts/stack-survey.sh" *), Bash(printenv *), Bash(git *), Bash(jq *), Bash(cat *), Bash(ls *), Bash(cd *), Bash(printf *), Bash(echo *), Bash(sed *), Bash(awk *), Bash(grep *), Bash(head *), Bash(tail *), Bash(wc *), Bash(sort *), Bash(test *), Read, Grep, Glob, Write, Edit, AskUserQuestion
---

<!-- contract: setup-markers (contracts/setup-markers.txt) — in the jira-sdlc plugin: the last line's markers are read
by hosts (the jira-sdlc web app runs this skill headless and delivers the branch they name); change them only with
their readers. -->

You are surveying **the user's project** so its stack can be built: one document,
`stack.d/STACK.md`, and beside it the values scripts read, `stack.d/stack.conf`. Together they say what the project is, which repos it spans, what runs, and, for
each resource, what another checkout (an issue's worktree, a playground, a job's environment)
shares with the main checkout and what it gets its own copy of. The goal behind it: every
checkout runs a fully working instance of the app, side by side with the others, without one
branch's changes breaking another copy.

The document (with its `stack.conf`) is the **only** thing `/stack:build` reads. A fact the stack needs and the
document lacks becomes a guess later, so the document's job is to be complete and plainly
right: describe what **is**, don't design what isn't there. The document is for people: no script parses it. The
values scripts read are `stack.d/stack.conf`'s (stack contract 4: the members, **the one record of the branch model**,
each repo's base and production branch, and the release's bump and members), which the release workflows, `./stack`
and hosts such as jira-sdlc read, so every project gets one, even a project with nothing to run (the short path,
below).

**Conventions:**

- Run from the **project root**: the repo people build features in (with member repos, the
  workspace's root, never a member).

- **Bash only.** On Windows outside WSL, stop: `SURVEY NOT WRITTEN: Windows: run it in WSL`.

- **Scripts run by their literal path**,
  `bash "${CLAUDE_PLUGIN_ROOT}/skills/_shared/scripts/<X>.sh" …` (unset → `../_shared/scripts/`
  from this skill's folder), never through a variable; write files with the Write tool. Claude
  Code pre-approves no command whose script is a variable, nor one with a heredoc or a
  redirection into a file.

- **Options** come from the environment, a host's way in (read them with
  `printenv STACK_BASE STACK_WORKTREES_DIR STACK_MEMBERS`), or from the skill's
  arguments (`/stack:survey STACK_BASE=main`: an argument wins). None is needed:

  | Option | Means | Unset |
  | -- | -- | -- |
  | `STACK_BASE` | the branch to describe, and to cut `stack/survey` from | the branch the main checkout is on |
  | `STACK_WORKTREES_DIR` | the folder the survey's worktree goes in | `<main checkout>-worktrees` |
  | `STACK_MEMBERS` | a host's list of member repos (jira-sdlc passes the ones the project's `stack.conf` records now): a suggestion | none |

- **Never open an ignored env or secrets file** (`.env`, `*.local.env`, credentials): one `cat`
  puts live tokens into the transcript. Their *paths* are survey facts; their contents are not.

- **Never push, never open a PR.** The document and its `stack.conf` are committed on the local branch `stack/survey`;
  the host (or the person) delivers it.

- **The last line of your final message is the marker**: `SURVEY WRITTEN <branch>`, or
  `SURVEY NOT WRITTEN: <reason>` when you stop early.

Two reference files hold the substance; read both before step 3:

- `../_shared/survey-method.md`: how to read the repo, the project type and its members, the
  two places, the shared/own-copy test and its usual answers, what to ask.
- `../_shared/stack-doc-template.md`: the document's sections, `stack.d/stack.conf`'s keys and the
  diagram rules (the stack contract, this plugin's `skills/_shared/contract.md` → *`stack.d/stack.conf`*, is the file's format).

## 1 · The branch and its worktree

```bash
bash "${CLAUDE_PLUGIN_ROOT}/skills/_shared/scripts/stack-worktree.sh" survey
```

Add `--base <b>` or `--dir <folder>` only for an argument the user gave (the script reads the
environment's options itself). It prints `key=value` lines; act on its exit:

| Exit | Means | Do |
| -- | -- | -- |
| 0 | ready: `worktree=` is `<W>`, on `branch=` (`stack/survey`) | go on |
| 2 | refused, nothing touched (`error=`) | stop: `SURVEY NOT WRITTEN: <error>` |
| 3 | the worktrees folder (`missing=`) doesn't exist | ask whether to create it (recommend yes); yes, or no answer can come → run again with `--create-dir`; no → stop: `SURVEY NOT WRITTEN: no worktrees folder` |

Then read its rows:

| Row | Value | Do |
| -- | -- | -- |
| `state` | `new` | a first survey on this base, or the first since the last was delivered |
|  | `continue` | an earlier survey is on `stack/survey`, not delivered yet (`commits=`), with the base merged in when it had moved on (`merged=yes`): **revise it**, and ask what to change unless the user said so |
|  | `reset` | the last survey was delivered (by any kind of merge: a squash too): `stack/survey` was cut again from the base |
| `doc` | `present` | the base has a document: **re-survey**, starting from it (and its `stack.d/stack.conf`, or, from before stack contract 4, its old `Members:`, `Branches: .` and `Release` lines, whose values move into `stack.conf`); keep the human's decisions unless the repo now contradicts them, and add a line under *Changes* |
| `ahead` | `> 0` | the base was read from the local branch, that many commits ahead of origin: the branch carries them, so its delivery delivers them. Name them in the report and under *Notes* |
| `stack` | `# stack-contract: 4`, 3 (step 4b moves it to 4), an older marker, or `none` | `survey-method.md` → *An existing stack or hook* |

With member repos, `git submodule status` in the main checkout (`main=`): a `+` marks a member
checked out away from the commit the workspace records. Describe the recorded commit
(`git -C <member> show <sha>:<file>`), and say in the report which member was elsewhere. The
worktree holds only the root: don't `git submodule update` there; read the members in the main
checkout.

## 2 · Read the repo

Follow `survey-method.md` → *Read the repo as a new team member would*. Read tracked files in
`<W>` (it is the base, plus an earlier survey's own commit when continuing); read the members, and list the ignored paths, in the main
checkout:

```bash
git -C "<main>" ls-files --others --ignored --exclude-standard --directory   # paths only — never open them
```

Settle the project type: the layout and **the members** (`survey-method.md` → *The project
type*: from `.gitmodules`, weighing `STACK_MEMBERS`; a submodule nobody changes here is not one),
the run pattern, and **this repo's branches** (`survey-method.md` → *The branches*: `stack.conf`
records its own repo's only; each member's are the member's own `stack.conf`'s). With members, read each member's
too, at the commit the workspace records: one with no valid `stack.d/stack.conf` of its own gets one in step 4c, its
branches read the same way from the member's own evidence. Then the components
and how each is known to be ready, each resource's value in both places, and the host needs. Don't
choose how instance N is picked: `./stack` hands it out. Do decide *Instances and ports*
(`survey-method.md` → *The two places*): the four ranges (the defaults, or the project's), the
long-running services (reached by address: test and check servers take a free port at their start
and don't count) and their count rounded up to a power of two, the ports per instance.

**The short path: a project with nothing to run.** When the run pattern is `toolchain` (a library,
a CLI, a repo of scripts: nothing listens), stop reading after the type and the branches: there is
no instance to describe, no component, resource, diagram or port. Write the short document
(`stack-doc-template.md` → *The short document*), ask only what the branches leave open, and
say so in the report: `/stack:build` will have nothing to build.

## 3 · Ask what the repo can't tell

Follow `survey-method.md` → *Ask only what the repo can't tell*: at most four questions in **one**
`AskUserQuestion` call, each with the evidence and your recommendation as the first option.
Typical: whether a submodule is a member, a repo's base or production branch when the repo
doesn't show it (a member's too: one question covers the members whose evidence is silent), an instance's database (empty + migrated is the
default; a copy brings the main DB's queued jobs with it), which shared services the main
checkout keeps running, where an instance's secret comes from, whether a part of the repo is run
at all. Never what becomes of a host's hook files (such as `.jst/bootstrap.sh`): that is the host's,
so it is no question, *Before the build* or *Open questions* item either; record what they do.
Nothing to ask → skip this step and say so.

No answer can come (the question is refused, or a headless run with nobody to ask) → take your
recommended option for each. It becomes a decision like any answer, marked *(assumed)* where it
lands, and listed in the report.

Each answer becomes a decision in its table. What's left goes where `survey-method.md` says: an
action under *Before the build*, a decision under *Open questions*, an observation under *Notes*.
`/stack:build` refuses to start while the first two hold an unchecked item, so leave one only
when it truly is the user's.

## 4 · Write `stack.d/stack.conf` and `stack.d/STACK.md`

In `<W>`, both from `stack-doc-template.md`. **`stack.d/stack.conf`** first: its five keys, each once (`contract.md` →
*`stack.d/stack.conf`*: `KEY=value`, a list's words separated by single spaces, `none` for an empty one, no quotes):
`MEMBERS` (the members' paths, or `none`), `BASE_BRANCH` and `PRODUCTION_BRANCH` (this repo's own: never a member's, a
member's own `stack.conf` records its branches), `RELEASE_BUMP` and `RELEASE_MEMBERS` (`/stack:release`'s decisions;
before it has run: `minor`, and `none`, or with members every member in dependency order). Re-surveying: keep its
values (or an older document's lines' values) unless the repo now contradicts them. Then **the document**, keeping
every section ("none" where it applies), or its short document on the short path: for people, with no line written for
a script, and no table repeating a value `stack.conf` holds (*Project type*, *Branches* and *Release* say why, in
prose). An older document's `Members:`, `Branches: .` and `Release bump:`/`Release members:` lines go. The header names
the base and its short sha (`base=`, `base_sha=`). Values the repo gave you are facts; values you decided carry their
reason. No secret values anywhere: names of env files and variables only.

Check the diagram against the template's rules before committing: one subgraph per place,
databases as `[(…)]`, labels quoted when they hold punctuation, and **no `;`** in any label
(Mermaid ends the statement there and the whole diagram fails to render).

## 4b · Move the repo to stack contract 4

```bash
bash "${CLAUDE_PLUGIN_ROOT}/skills/_shared/scripts/stack-survey.sh" move "<W>"
```

It refuses (exit 2, `error=`) a `stack.conf` that isn't the contract's: fix it, and run it again. Otherwise the files
that read the values are copied again from the plugin, unchanged (one survey moves a repo whole): a `./stack` under
contract 3 gets its marker 4 (`stack=3-moved`), its `stack.d/main.sh` the plugin's, its release files (when it has
them) the plugin's. `moved=` lists them; `stack=older` is a stack only `/stack:build` can regenerate: say so in the
report.

## 4c · Each member's own record (with member repos)

Every repo has its own `stack.d/stack.conf` (stack contract 4): `./stack clone`, jira-sdlc and Release all read a
member's branches there, and nowhere else. So the workspace's survey gives one to each member that has none:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/skills/_shared/scripts/stack-survey.sh" member "<W>"
```

One line per member of `MEMBERS`. `action=current`: a valid `stack.conf` of its own at the commit the workspace
records: leave it (a re-survey of that member is the member's own). Otherwise the member is in `<W>/<member>`, on
`stack/survey` at that commit (`doc=`: whether it has a `stack.d/STACK.md`; `stack=`: its own `./stack`'s line 2).
In it, write:

- `stack.d/stack.conf`: `MEMBERS=none`, its own `BASE_BRANCH` and `PRODUCTION_BRANCH` (step 2's reading, or step 3's
  answer; headless, the recommendation, *(assumed)* in its document and the report), `RELEASE_BUMP=minor`,
  `RELEASE_MEMBERS=none`. An invalid one of its own: keep the values it has, fix the rest.
- `stack.d/STACK.md`, only when `doc=absent`: the member's short document (`stack-doc-template.md` → *The short
  document*, its *A member's* header: what runs is the workspace's document's).
- `stack=3`: its own `./stack` moves too, once its `stack.conf` is written:
  `bash "${CLAUDE_PLUGIN_ROOT}/skills/_shared/scripts/stack-survey.sh" move "<W>/<member>"`. `older` or `own`: say in the
  report that its stack is the member's own survey's.

Then commit there, and stage its pointer in the root (never `git submodule update` in `<W>`):

```bash
git -C "<W>/<member>" add stack.d <each path of the member's moved=>
git -C "<W>/<member>" commit -m "stack survey: stack.d/stack.conf (the member's own branches)"
git -C "<W>" add <member>
```

`error=` (exit 2) → stop: `SURVEY NOT WRITTEN: <error>` (a `MEMBERS` path with no submodule is step 4's to fix; a
member's `stack/survey` holding an undelivered earlier survey is the person's).

## 5 · Commit, never push

Commit **only** `stack.d/STACK.md`, `stack.d/stack.conf`, the files step 4b moved and the members' pointers step 4c
staged (a host delivers the members' `stack/survey` branches first, then this one):

```bash
git -C "<W>" add stack.d/STACK.md stack.d/stack.conf <each path of moved=>
git -C "<W>" commit -m "stack survey: stack.d/STACK.md and stack.d/stack.conf (<layout>, <pattern>)"
```

A pre-commit hook that fails: show its output and stop, no `--no-verify`. Nothing is pushed.

## 6 · Report

To the user, briefly: the project type and the members (and each submodule left out, and why),
the branches (and whether they were asked or assumed; with member repos, each member step 4c wrote a
`stack.conf` for, with its branches and their source, and each one current), what step 4b moved, the components (none on the short path), the decisions you made and why, the answers you used (and which were assumed),
the changes to an existing stack, what must happen before the build and what's still open, and
where the document is: `stack.d/STACK.md` and `stack.d/stack.conf` on `stack/survey`, in `<W>`
(`git -C "<main>" diff <base>...stack/survey` shows it). Then the next step: review it (edit it
on the branch if anything is wrong), deliver it into `<base>` (merge the branch, or push it and
open a pull request: the person's, or the host's), then run `/stack:build`. The worktree can go
once the branch is delivered (`git worktree remove "<W>"`).

Last line: `SURVEY WRITTEN stack/survey`.
