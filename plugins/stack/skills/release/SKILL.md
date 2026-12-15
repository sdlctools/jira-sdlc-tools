---
name: release
description: Give a project its release workflows from its confirmed `stack.d/STACK.md` (written by `/stack:survey`) — the generic pair every repo runs (`cut-release.yml` cuts `release/X.Y.Z` from the latest `vX.Y.Z` tag plus a bump, with a draft PR into production; `release.yml`, on its merge, tags, publishes the GitHub Release and merges back), the logic they call (`.github/release/release.sh`), and, in a workspace, `release-all.yml`, which releases each member whose pinned commit isn't released yet, then cuts the workspace. Asks only the release questions (the default bump, which members release with the workspace, the credential), records them in the document's Release section, and copies the workflows unchanged. Commits on the local branch `stack/release` in its own worktree; never pushes. Bash only (Windows through WSL).
disable-model-invocation: true
allowed-tools: Bash(bash "${CLAUDE_PLUGIN_ROOT}/skills/_shared/scripts/stack-worktree.sh" *), Bash(bash "${CLAUDE_PLUGIN_ROOT}/skills/_shared/scripts/stack-release.sh" *), Bash(actionlint *), Bash(printenv *), Bash(git *), Bash(cat *), Bash(ls *), Bash(cd *), Bash(printf *), Bash(echo *), Bash(sed *), Bash(awk *), Bash(grep *), Bash(head *), Bash(tail *), Bash(wc *), Bash(sort *), Bash(test *), Read, Grep, Glob, Write, Edit, AskUserQuestion
---

<!-- contract: setup-markers (contracts/setup-markers.txt) — in the jira-sdlc plugin: the last line's markers are read
by hosts (the jira-sdlc web app runs this skill headless and delivers the branch they name); change them only with
their readers. -->

You are giving **the user's project** its release workflows: how a version is cut, tagged, published and merged back,
the same files in every repo that runs them (the plugin's templates in `../_shared/release/`, copied, never retyped),
and, in a workspace, how the whole set ships at once. Running the app is `/stack:build`'s; shipping it is yours.

**Conventions** (as in `/stack:survey`): run from the project root (with member repos, the workspace's root); bash
only (on Windows outside WSL, stop: `RELEASE NOT WRITTEN: Windows: run it in WSL`); scripts run by their literal
path, `bash "${CLAUDE_PLUGIN_ROOT}/skills/_shared/scripts/<X>.sh" …` (unset → `../_shared/scripts/` from this skill's
folder), never through a variable, and files are written with the Write tool or Edit; **never open an ignored env or
secrets file**; **never push, never open a PR, never set a secret**: everything is committed on the local branch
`stack/release`, and the host (or the person) delivers it.

**Options**, from the environment (`printenv STACK_BASE STACK_WORKTREES_DIR`) or the skill's arguments (an argument
wins); none is needed: `STACK_BASE` (the branch read, and `stack/release` cut from; unset: the main checkout's) and
`STACK_WORKTREES_DIR` (unset: `<main checkout>-worktrees`).

**The last line of your final message is the marker**: `RELEASE WRITTEN <branch>` (`stack/release`, committed), or
`RELEASE NOT WRITTEN: <reason>` when you stop before committing anything.

## 1 · The branch and its worktree

```bash
bash "${CLAUDE_PLUGIN_ROOT}/skills/_shared/scripts/stack-worktree.sh" release
```

Exit and rows as in `/stack:survey`'s step 1 (0 ready, `worktree=` is `<W>`; 2 refused → stop with
`RELEASE NOT WRITTEN: <error>`; 3 no worktrees folder → ask, then `--create-dir`). Then:

- **`doc=absent`** → stop: the type and the members are the survey's (a local `stack/survey` branch waits to be
  delivered, or run `/stack:survey`). Marker: `RELEASE NOT WRITTEN: no stack.d/STACK.md on <base>`.
- **`state=continue`**: an earlier run's work is on `stack/release`, not delivered yet: read it, change what the user
  asks this time (none → none), and go on from step 4.
- **`state=reset`** or **`new`**: a first run, or the last one was delivered.

## 2 · Read

In `<W>`: `stack.d/STACK.md`'s *Project type* (the layout) and its **`Members:` line** (the members, from nowhere
else), and its `## Release` section when it has one (the decisions so far: keep them unless the user changes them).
Then the repo's `.github/workflows/` and `.github/release/`: release workflows of its own (another release tool, a
`release.yml` that isn't the template) are a conflict to name, never overwrite silently; ask whether to replace them.
With member repos, each member's `.github/` in the main checkout (`main=`), at the commit `<W>` records.

## 3 · Ask the release questions

In **one** `AskUserQuestion` (recommendation first), only what the Release section doesn't settle yet:

| Question | Options | Recommend |
| -- | -- | -- |
| The default bump, for `release-all.yml` (each run may override it) | `minor`, `patch`, `major` | `minor` |
| Which members release with the workspace (multi-select; workspaces only) | each path of the `Members:` line | all of them |
| The credential | a `RELEASE_MEMBERS_TOKEN` secret; the built-in token | a workspace: the secret (releasing a member pushes its release branch and opens and merges its PR in another repo, which the built-in token can't); a single repo: the built-in token |

What the secret is (say it in the question): one fine-grained token, Contents and Pull requests: write and Actions:
read, on the member repos and this one (Release all cuts each member itself: it starts no workflow there, so a member's
first release needs no Actions write); with it, the cut pushes and opens the release PR with it, so that PR's checks
run; without it, the built-in token, and the PR body says its content passed CI on the base. A member not chosen still has its pins
checked by the workspace's cut, which fails naming it until it is released by hand. No answer can come (headless,
refused) → the recommendations, marked *(assumed)*.

## 4 · Write

1. **The Release section** of `<W>/stack.d/STACK.md`: add or update `## Release` just before `## Changes` (the
   template's place: `../_shared/stack-doc-template.md`), and add a line under `## Changes`
   (`- <date> /stack:release: <written | what changed>.`). Its two script-read lines, at the start of a line, exactly
   once each: `Release bump: <minor|patch|major>` and `Release members: <paths, space-separated, or none>`
   (`.github/release/release.sh release-config` reads them; a single repo writes `none`).

2. **The workflows**, copied, never retyped:

   ```bash
   bash "${CLAUDE_PLUGIN_ROOT}/skills/_shared/scripts/stack-release.sh" copy "<W>"
   ```

   `copied=` lists what it wrote (`release-all.yml` when the `Members:` line names members), `error=` (exit 2) → stop
   and report it.

3. **Each member that releases with the workspace** runs the same pair (release-all cuts the member itself, and the
   member's own `release.yml` tags the release it merges):

   ```bash
   bash "${CLAUDE_PLUGIN_ROOT}/skills/_shared/scripts/stack-release.sh" member "<W>" <member> …
   ```

   `action=current`: its recorded commit has the pair already, nothing to do. Otherwise the pair is in `<W>/<member>`,
   on `stack/release`: commit it there, then record it in the root (never `git submodule update` in `<W>`):

   ```bash
   git -C "<W>/<member>" add .github
   git -C "<W>/<member>" commit -m "stack release: the release workflows"
   git -C "<W>" add <member>
   ```

When `actionlint` is installed, run it on `<W>/.github/workflows/` and report what it says (the templates are clean:
a finding there is the repo's own workflows').

## 5 · Commit, never push

`git -C "<W>" status --short`: nothing changed (the workflows and the section were current) → no commit, and the
marker is `RELEASE NOT WRITTEN: nothing to change`. Otherwise commit in `<W>` only `stack.d/STACK.md`, `.github/` and
the members' pointers:

```bash
git -C "<W>" add stack.d/STACK.md .github
git -C "<W>" commit -m "stack release: the release workflows (<single | workspace>)"
```

A pre-commit hook that fails: show its output and stop, no `--no-verify`.

## 6 · Report

Briefly: what you wrote (each file, and each member's), the decisions and which were assumed, and what the person does
once the branches are delivered (members first): add the `RELEASE_MEMBERS_TOKEN` secret if chosen (Settings → Secrets
and variables → Actions, in this repo); turn on Settings → Actions → General → "Allow GitHub Actions to create and
approve pull requests" (the built-in token's PRs need it); the copies name `development` and `main` (each file's
`env:` and `release.yml`'s trigger), so other branch names mean editing those lines. Then how to release: Actions →
Cut release (a single repo, or one member), or Actions → Release all (a workspace: each unreleased member, then the
workspace's cut); then merge the draft release PR into production, and `release.yml` tags, publishes and merges back.
A repo's own release steps (a docs snapshot, a deploy) are its own workflows `on: workflow_run` of Release.

Last line: `RELEASE WRITTEN stack/release`.
