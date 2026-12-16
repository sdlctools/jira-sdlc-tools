---
slug: /step-by-step-installation/create-a-release-cycle
sidebar_position: 3
sidebar_label: Create a release cycle
---

# Create a release cycle

The skills finish at a merged PR: every issue lands on the base branch (or, for
a hotfix, on the production branch), both read from the stack document's
**Branches** section (see *Branch names*). Getting from there to a tagged,
released version is a release cycle, and the **stack plugin** ships one (since
JSW-143; jira-sdlc shipped it before): two GitHub Actions workflows any
repository runs unchanged, `cut-release.yml` and `release.yml`, with their logic
in one script, `release.sh`, plus `release-all.yml` for a workspace. This
repository, the jira-sdlc web app and the jira-sdlc workspace all run that same
pair.

The strategy is Gitflow with sprint releases, defined in
[SDLC.md](../../process/SDLC.md).

## How the cycle runs

1. **Cut.** Run **Cut release** (Actions → Cut release → Run workflow) and pick
   a bump level (`patch` / `minor` / `major`, default `minor`). It computes the
   next version from the latest `vX.Y.Z` tag, creates `release/<X.Y.Z>` from
   the base branch (`development` below), and opens a **draft** PR into the
   production branch (`main` below). Both come from the stack document (see
   *Branch names*).
2. **Harden.** QA runs on the release branch. Fixes are PRs into
   `release/<X.Y.Z>`; no new features go in.
3. **Merge.** Mark the draft PR ready and merge it into `main`.
4. **Release.** `release.yml` fires on that merge: it tags `vX.Y.Z`, publishes
   the GitHub Release (notes generated from the merged PRs), merges `main` back
   into `development` (or opens a sync PR if that conflicts, never
   force-pushing), and deletes the release branch.

A `hotfix/*` PR merged into `main` runs the same step 4 with a patch bump.

## Where the version comes from

| merged branch | version | on a malformed or missing input |
| -- | -- | -- |
| `release/<X.Y.Z>` | taken from the branch name | the job fails; rename or re-cut the branch |
| `release/sprint-<X.Y.Z>` | the same: the name releases were cut under before JSW-141 | as above |
| `hotfix/*` | latest `vX.Y.Z` tag + patch | the job fails if no release tag exists yet |
| any other branch | no release | `release.yml`'s job-level `if:` skips it |
| `release/*` or `hotfix/*` merged anywhere but the production branch | no release | its first job reads the branches and stops |

The first release, with no `v*` tag yet, is `v0.1.0`. A release branch whose
version isn't above the latest release fails. Tags are pure SemVer, no PR label
is read, and prereleases (any `vX.Y.Z-…` tag, such as this repository's old
`vX.Y.Z-lab.N` builds) never count as the latest release.

**The version lives only in the tag.** No file carries it and the release
writes none: no `package.json` bump, no `VERSION` file. A Claude Code plugin
should then leave `version` out of its `plugin.json` and its marketplace entry
too: Claude Code versions it by its source commit instead, so every release
reaches its users (a pinned `version` keeps them on the cached copy until the
string changes). `claude plugin validate` warns about the missing version; the
warning is expected.

## Install it

The stack plugin's `/stack:release` writes them (jira-sdlc's
`/jira-sdlc:jst-install` calls it, Section 2, step 2f). It reads the project's
stack document, `stack.d/STACK.md` (written by `/stack:survey`: the project's
type, its `Members:` line and each repository's branches), asks only the
release questions (the default bump, which members release with the workspace,
the credential, and the branches when the document has none yet), records them
in the document's **Release** and **Branches** sections, copies the workflows
unchanged, and commits on the local branch `stack/release`, which you (or
jira-sdlc) deliver:

```text
/stack:release
```

By hand, from the repository's root, with the stack plugin's files (in a
checkout of [sdlctools/plugins](https://github.com/sdlctools/plugins), or your
installed copy's `skills/_shared/release/`):

```bash
mkdir -p .github/workflows .github/release
cp plugins/stack/skills/_shared/release/cut-release.yml \
   plugins/stack/skills/_shared/release/release.yml .github/workflows/
cp plugins/stack/skills/_shared/release/release.sh .github/release/release.sh
chmod +x .github/release/release.sh
# a workspace also:
cp plugins/stack/skills/_shared/release/release-all.yml .github/workflows/
```

Commit the files. **Never edit the copies**: to take a newer plugin's pair, run
`/stack:release` again (or copy them again). The stack plugin's
[`skills/_shared/release/`](https://github.com/sdlctools/plugins/tree/main/plugins/stack/skills/_shared/release)
is the one copy of the logic, and
[`scripts/check-release.sh`](https://github.com/sdlctools/plugins/blob/main/scripts/check-release.sh)
tests it on scratch repositories (`--copies <repo>` checks a repository's
copies against the templates). Then:

- **Settings → Actions → General → "Allow GitHub Actions to create and approve
  pull requests"** on. Without it `cut-release.yml` cannot open its draft PR
  with the built-in token, and `release.yml` cannot open a conflict sync PR.

- **Branch names.** The copies name no branch (JSW-147). `release.sh` reads
  them from the stack document's **Branches** section, one line, at the
  commit a workflow checked out:

  ```text
  Branches: . base=development production=main
  ```

  `.` is the repository itself, and only it: each repository's document
  records its own branches, so a workspace's has no line for a member (the
  member's own document has it). A repository with other names writes them
  there, never in the copies, which stay identical in every repository.
  jira-sdlc's scripts read the same line (JSW-148), so it is the one record.
  Without the line a workflow fails, saying what to write. Cut release reads
  the line at the ref it is run from: run it from the base branch, so a
  changed line counts before a release has carried it to production (the cut
  refuses when the base's line differs from that ref's).
  `release.yml` runs on every closed PR, and its first job reads whether it
  went into the production branch. A project with nothing to run (a library)
  gets the stack document's short form from `/stack:survey`: its type, its
  branches and its release.

- **Token.** The default `GITHUB_TOKEN` is enough while `main` and
  `development` are unprotected. With branch protection enabled, the pushes
  need a token allowed to bypass it.

- **The release PR's checks.** A branch pushed with `GITHUB_TOKEN` starts no
  workflow, so the release PR's checks don't run: its body says its content
  passed CI on `development`. Set a `RELEASE_MEMBERS_TOKEN` secret (below) and
  the cut pushes and opens the PR with it instead, so they run.

## A workspace: members pinned at their releases

In a repository whose members are git submodules (a workspace, such as the
jira-sdlc one), the cut does one more thing: on `release/<X.Y.Z>`, each
member's gitlink moves to that member's latest `vX.Y.Z` tag, provided that tag
contains the commit the base pins. Otherwise the cut fails before pushing
anything, and names each member to release first: one with no release yet, or
whose latest release predates its pin. So a workspace release pins only
released members, and its release notes list each member's version.

- **Release all** (`release-all.yml`, Actions → Release all) does the whole
  set: for each member that releases with the workspace (the Release section's
  `Release members:` line, in order) whose pinned commit isn't in its latest
  release, it cuts that member itself, as the member's own Cut release would
  (its latest tag plus the bump, `release/<X.Y.Z>` pushed from the member's
  base, a release PR into its production branch with the cut's text), merges that PR
  (starting the action is the decision), which starts the member's own
  `release.yml`, and waits for it to tag the release. It starts no workflow in
  a member, so it works on a member's first release too, before its default
  branch has a `cut-release.yml`. A member already released is skipped, and
  the first member that fails stops it before the workspace's cut (a failed
  `release.yml` is named by its run). Then it runs the
  workspace's cut, whose release PR lists every member's version, for you to
  merge. Its bump defaults to the Release section's `Release bump:`.
  A member's branches are its own document's, read at the commit the
  workspace pins (its own `release.yml` reads the same line): Release all
  refuses a member whose document there records none, before cutting any
  member.
- **Or release the members by hand**, each with its own pair (the same
  workflows, installed in the member), then cut the workspace.
- **`development` keeps its own pins.** The back-merge after a release keeps
  every gitlink at `development`'s, so a release's pins never reach it and the
  next merge has no submodule conflict to resolve.
- **The cut only reads the members**; Release all writes to them: a release
  branch and a merged release PR each, the tag left to the member's own
  `release.yml`.
- **`RELEASE_MEMBERS_TOKEN`**, one fine-grained token as a repository secret
  of the workspace: Contents and Pull requests: write, and Actions: read, on
  the member repositories and the workspace. Release all needs it to release a
  member (with the built-in token it can only skip released ones), and reads
  the members' runs with it to name a failed release; the cut pushes and
  opens the workspace's release PR with it, so the PR's checks run (the
  workspace's contracts check, on the exact set of released members); and it
  reads private members' tags.

## Extend it: the repository's own workflows

What releasing means beyond a tag and a GitHub Release (a docs snapshot, a
deploy, a package publish) is the repository's own workflow, on its own
trigger, never a change to the copies (they have no hooks since JSW-142). Two
GitHub rules decide the trigger:

- **`on: push: tags: ['v*']` never fires for these releases.** `release.yml`
  pushes the tag with `GITHUB_TOKEN`, and a push made with it starts no
  workflow run.
- **`on: workflow_run` of `Release` does**, when its run completes. Keep only
  a success (`if: github.event.workflow_run.conclusion == 'success'`): every
  closed PR starts a Release run, skipped unless it is a release. The
  run is at the default branch, and only the default branch's copy of the
  workflow fires; it finds the new release as the latest `vX.Y.Z` tag
  (`.github/release/release.sh latest-tag`). Add `workflow_dispatch` with a
  `tag` input, to rerun it.

A push such a workflow makes with `GITHUB_TOKEN` starts no workflow either: to
run another one after it (a site publish), dispatch it
(`gh workflow run <name> --ref main`, with `permissions: actions: write`).

This repository has one: `docs-snapshot.yml` cuts the Docusaurus versioned docs
snapshot after each release, commits it to `main` right after the tag, brings
`development` in step and dispatches the docs site
([CI.md](../../process/CI.md) explains it). It is in
[`.github/workflows/`](https://github.com/sdlctools/plugins/blob/main/.github/workflows/docs-snapshot.yml).

## Task prompt

Paste this into your coding assistant from the main checkout to have the
skills install it:

```text
/jira-sdlc:jira-task-assigner "Install the release workflows in this
repository, following
https://sdlctools.github.io/plugins/docs/step-by-step-installation/create-a-release-cycle:
copy the stack plugin's cut-release.yml, release.yml and release.sh unchanged
(and release-all.yml in a workspace), or run /stack:release, record the
branch names in stack.d/STACK.md's Branches section (never in the copies), and make any
release step of this project's own a workflow of its own (on: workflow_run of
Release). Lint the workflows with
actionlint, and list the repository settings a human must change."
```
