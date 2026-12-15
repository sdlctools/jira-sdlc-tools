---
slug: /step-by-step-installation/create-a-release-cycle
sidebar_position: 3
sidebar_label: Create a release cycle
---

# Create a release cycle

The skills finish at a merged PR: every issue lands on `DEFAULT_BASE_BRANCH`
(or, for a hotfix, on `PRODUCTION_BRANCH`). Getting from there to a tagged,
released version is a release cycle, and the plugin ships one: two GitHub
Actions workflows any repository runs unchanged, `cut-release.yml` and
`release.yml`, with their logic in one script, `release.sh`. This repository,
the jira-sdlc web app and the jira-sdlc workspace all run that same pair.

The strategy is Gitflow with sprint releases, defined in
[SDLC.md](../../process/SDLC.md).

## How the cycle runs

1. **Cut.** Run **Cut release** (Actions → Cut release → Run workflow) and pick
   a bump level (`patch` / `minor` / `major`, default `minor`). It computes the
   next version from the latest `vX.Y.Z` tag, creates `release/<X.Y.Z>` from
   `development`, and opens a **draft** PR into `main`.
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

`/jira-sdlc:jst-install` offers it (Section 2, step 2f), into the repository and
each of its members. By hand, from the repository's root, with the plugin's
files (in a checkout of [sdlctools/plugins](https://github.com/sdlctools/plugins),
or your installed copy's `skills/_shared/release/`):

```bash
mkdir -p .github/workflows .github/release
cp plugins/jira-sdlc/skills/_shared/release/cut-release.yml \
   plugins/jira-sdlc/skills/_shared/release/release.yml .github/workflows/
cp plugins/jira-sdlc/skills/_shared/release/release.sh .github/release/release.sh
chmod +x .github/release/release.sh
```

Commit the three files. **Never edit the copies**: to take a newer plugin's
pair, copy them again. The plugin's
[`skills/_shared/release/`](https://github.com/sdlctools/plugins/tree/main/plugins/jira-sdlc/skills/_shared/release)
is the one copy of the logic, and its
[`scripts/check-release.sh`](https://github.com/sdlctools/plugins/blob/main/scripts/check-release.sh)
tests it on scratch repositories. Then:

- **Settings → Actions → General → "Allow GitHub Actions to create and approve
  pull requests"** on. Without it `cut-release.yml` cannot open its draft PR,
  and `release.yml` cannot open a conflict sync PR.
- **Branch names.** The pair names `development` and `main` (each file's
  `env:`, and `release.yml`'s `on: pull_request: branches:`). A repository
  with other names changes those lines in its copies.
- **Token.** The default `GITHUB_TOKEN` is enough while `main` and
  `development` are unprotected. With branch protection enabled, the pushes
  need a token allowed to bypass it.

## A workspace: members pinned at their releases

In a repository whose members are git submodules (a workspace, such as the
jira-sdlc one), the cut does one more thing: on `release/<X.Y.Z>`, each
member's gitlink moves to that member's latest `vX.Y.Z` tag, provided that tag
contains the commit `development` pins. Otherwise the cut fails before pushing
anything, and names each member to release first: one with no release yet, or
whose latest release predates its pin. So a workspace release pins only
released members, and its release notes list each member's version.

- **Release the members first**, each with its own pair (the same workflows,
  installed in the member), then cut the workspace.
- **`development` keeps its own pins.** The back-merge after a release keeps
  every gitlink at `development`'s, so a release's pins never reach it and the
  next merge has no submodule conflict to resolve.
- **Members are only read**, never written: the cut reads their tags.
- **Private members** need a repository secret, `RELEASE_MEMBERS_TOKEN`: a
  token that can read their contents. Without it the cut can't read their tags
  and fails, naming the member.

## Extend it: the repository's own workflows

What releasing means beyond a tag and a GitHub Release (a docs snapshot, a
deploy, a package publish) is the repository's own workflow, on its own
trigger, never a change to the copies (they have no hooks since JSW-142). Two
GitHub rules decide the trigger:

- **`on: push: tags: ['v*']` never fires for these releases.** `release.yml`
  pushes the tag with `GITHUB_TOKEN`, and a push made with it starts no
  workflow run.
- **`on: workflow_run` of `Release` does**, when its run completes. Keep only
  a success (`if: github.event.workflow_run.conclusion == 'success'`): every PR
  closed into `main` starts a Release run, skipped unless it is a release. The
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
/jira-sdlc:jira-task-assigner "Install the jira-sdlc release workflows in this
repository, following
https://sdlctools.github.io/plugins/docs/step-by-step-installation/create-a-release-cycle:
copy the plugin's cut-release.yml, release.yml and release.sh unchanged, adjust
the branch names to .jst/jira-sdlc-tools.env's if they differ, and make any
release step of this project's own a workflow of its own (on: workflow_run of
Release). Lint the workflows with
actionlint, and list the repository settings a human must change."
```
