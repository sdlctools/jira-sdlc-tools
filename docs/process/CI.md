---
slug: /ci
sidebar_position: 2
sidebar_label: CI / GitHub Actions
---

> **Note on this document:** this describes the GitHub Actions workflows in
> `.github/workflows/` at the **marketplace repo root** (not inside the
> plugin) — they automate the release policy in [SDLC.md](SDLC.md) and the
> Jira issue transitions the `jira-sdlc` skills assume. It complements
> [AGENTS.md → Releasing](https://github.com/sdlctools/plugins/blob/main/AGENTS.md); this file is the CI-side
> reference, AGENTS.md is the authoring-side one. Everything project-specific is a
> secret or a `<TOKEN>` from `jira-sdlc-tools.env`, never a literal.

# CI / GitHub Actions

## Summary

Eight workflows, in five functional groups. The plugin itself is prompt files
plus two JSON manifests, so there is no build or test step for *it* — "CI" here
means **structure validation**, **release automation**, **documentation
publishing**, **Jira status syncing**, and one **on-demand review**. The one
thing that genuinely gets built is the documentation site in `website/`.

`.github/workflows/` holds **only what this repo runs**. The demo and Jira
transition workflows shipped for other projects to copy live in
[`docs/github-automations/example-workflows/`](https://github.com/sdlctools/plugins/tree/main/docs/github-automations/example-workflows)
and never run here (JST-319). Two of them are also used by this repo's own flow,
so each has a **byte-identical** copy in `.github/workflows/`:
`jira_issue_transition_on_merge.yml` and
`demo-fcc-nvidia-nim-reviewer-workflow-dispatch.yml`. Edit one copy, then `cp`
it over the other.

| Workflow | Trigger | What it does |
| :- | :- | :- |
| `validator.yml` | push / PR to `development`, `main` | Runs `claude plugin validate .` (every warning fails it but the plugins' missing `version`, which is by design: the version lives only in the tag) and checks the manifests are well-formed JSON, the only gate on structural correctness; `check-release.sh` tests the release workflows' logic. |
| `cut-release.yml` | manual `workflow_dispatch` (bump: patch/minor/major, default minor) | Computes the next SemVer from the latest **stable** tag + bump, cuts `release/<X.Y.Z>` off `development`, opens a **draft** PR into `main`. SDLC Phase 2. The generic pair's (with `release.yml`): copied unchanged from the stack plugin's `plugins/stack/skills/_shared/release/` (`/stack:release` writes them, JSW-143), its logic in `.github/release/release.sh`; a `RELEASE_MEMBERS_TOKEN` secret, when set, pushes and opens its PR so the PR's checks run ([Create a release cycle](../STEP-BY-STEP-INSTALLATION/first-tasks/create-a-release-cycle.md)). |
| `release.yml` | PR **merged** into `main` from `release/*` or `hotfix/*` | The generic pair's, unchanged and with no hooks (JSW-142): tags `vX.Y.Z` on the merge commit, publishes the GitHub Release, back-merges `main`→`development` (opens a sync PR on conflict), deletes the branch. Writes no files: no manifest bump. SDLC Phase 4 / §4. |
| `docs-snapshot.yml` | `workflow_run` of Release (completed, success only); `workflow_dispatch` with a `tag` input | This repo's own release step: cuts the versioned docs snapshot for the new tag, commits it to `main` right after the tag, brings `development` in step with the same commit, and dispatches `docs.yml`. A no-op when the snapshot exists. See [Versioned docs](#versioned-docs). |
| `docs.yml` | every push to `main`; `workflow_dispatch` (from `docs-snapshot.yml`) | Builds the Docusaurus site in `website/` and deploys it to GitHub Pages. See [The docs site](#the-docs-site). |
| `markdown-canonicalize.yml` | push / PR touching `**.md` | Runs `cedit md canonicalize --check` on every changed Markdown file and fails on any that isn't canonical. |
| [`jira_issue_transition_on_merge.yml`](https://github.com/sdlctools/plugins/blob/main/.github/workflows/jira_issue_transition_on_merge.yml) | PR closed (merged) on an issue branch | Advances the issue **→ Done**. |
| [`demo-fcc-nvidia-nim-reviewer-workflow-dispatch.yml`](https://github.com/sdlctools/plugins/blob/main/.github/workflows/demo-fcc-nvidia-nim-reviewer-workflow-dispatch.yml) | manual `workflow_dispatch` from an issue branch | Runs `jira-task-reviewer` on that branch's open PR (FCC + NVIDIA NIM, model chosen at dispatch). See [Manual dispatch](../github-automations/manual-dispatch/manual-dispatch.md). |

### How the pieces connect

- **Release path (stable):** `cut-release` → QA on `release/<X.Y.Z>`
  → merge the draft PR into `main` → `release.yml` does tag + release +
  back-merge + cleanup → `docs-snapshot.yml`, on that run's success, cuts the
  docs snapshot and publishes the site. The version lives in the **branch name**, read back
  by `release.yml` — no PR label, no `VERSION` file, no version in the manifests. Full policy in
  [SDLC.md](SDLC.md); order-of-operations in
  [AGENTS.md → Releasing](https://github.com/sdlctools/plugins/blob/main/AGENTS.md).
- **Docs path:** every push to `main` publishes the site through `docs.yml`'s
  own trigger; a *release* additionally gets a versioned snapshot from
  `docs-snapshot.yml`, which has to ask for the publish explicitly, because the
  push that carries the snapshot is made by CI and therefore triggers nothing.
  Both halves are in [The docs site](#the-docs-site).
- **Jira transitions** derive the issue key from the branch name and drive
  status changes to mirror `STATUS_TODO` / `STATUS_IN_PROGRESS` /
  `STATUS_IN_REVIEW` / `STATUS_DONE` from `jira-sdlc-tools.env`. They call the
  Jira REST API through the `api.atlassian.com` gateway (resolving `cloudId`
  from the site's `/_edge/tenant_info`), because a scoped API token is
  rejected by Basic auth on the `*.atlassian.net` domain. Each transition is
  **guarded** to only advance from the expected source status, never regress.
  **Only the on-merge transition runs in this repo.** Its
  `jira_issue_transition_on_branch.yml` and `jira_issue_transition_on_pr_open.yml`
  siblings are examples since JST-319, so here Jira no longer moves an issue
  to In Review when its PR opens (the on-branch one was already switched off
  with `if: false`, so nothing changes for branch creation). The executor skill
  makes both moves itself (steps 3 and 11). To
  reuse all three in your own project — secrets, status-name edits, and how they
  interleave with the skills — see
  [STATE-TRANSITIONS-WITH-GITHUB-ACTIONS.md](../github/STATE-TRANSITIONS-WITH-GITHUB-ACTIONS.md).

### Secrets used

| Secret | Used by |
| :- | :- |
| `GITHUB_TOKEN` (default) | `cut-release`, `release`, `docs-snapshot` — push tags/branches, create releases & PRs, and (`docs-snapshot`) push the snapshot and dispatch `docs.yml`. Sufficient while `main`/`development` are unprotected; see AGENTS.md for the `RELEASE_PAT` swap if you enable branch protection. |
| *(none)* | `docs.yml` — `actions/deploy-pages` authenticates to Pages via OIDC (`id-token: write`), so no secret is configured for it. |
| `JIRA_ACCOUNT_URL`, `JIRA_ACCOUNT_EMAIL`, `JIRA_ISSUE_TRANSITION_TOKEN` | `jira_issue_transition_on_merge.yml` |
| `JIRA_ACCOUNT_URL`, `JIRA_REVIEWER_EMAIL`, `JIRA_REVIEWER_TOKEN`, `NVIDIA_NIM_API_KEY` (repository secrets) | `demo-fcc-nvidia-nim-reviewer-workflow-dispatch.yml` |

These Jira secrets are the **CI bot's own** credential, separate from the
skills' local auth: the skills authenticate per-request as
`JIRA_{ASSIGNER,EXECUTOR,REVIEWER}_{EMAIL,TOKEN}` from
`jira-sdlc-tools.local.env` and read nothing from these repo secrets.

______________________________________________________________________

## The docs site

`docs/**` is published to
`https://sdlctools.github.io/plugins/docs/<slug>` by **`docs.yml`**,
which builds the Docusaurus site in `website/` and deploys it to GitHub Pages.
Two jobs: `build` (checkout → Node 22 → `npm ci` → `npm run build` →
`upload-pages-artifact` from `website/build`) and `deploy`
(`actions/deploy-pages` in the `github-pages` environment).

It runs on every push to `main` (JSW-142: no path filter, since `main` moves
only on a release or hotfix merge, so the site is always `main`'s), and on
`workflow_dispatch`. Three settings in it are load-bearing rather than stylistic:

| Setting | Why |
| :- | :- |
| `fetch-depth: 0` | `docusaurus.config.js` sets `showLastUpdateTime`, which reads git history. A shallow clone does not fail — it degrades to "cannot infer the update date" warnings and pages with no timestamps |
| `concurrency: {group: pages, cancel-in-progress: false}` | deploys queue instead of cancelling each other; a half-deployed site is worse than a stale one |
| `permissions: contents read, pages write, id-token write` | `deploy-pages` authenticates to Pages via OIDC, so `id-token: write` is not optional. No secret is involved |

### The human prerequisite

**Settings → Pages → Build and deployment → Source → "GitHub Actions"** must be
set by a person once. Until it is, `actions/deploy-pages` fails with
`Get Pages site failed` — an error that never mentions enabling Pages, and that
no YAML change fixes. Check it with
`gh api repos/sdlctools/plugins/pages` (a 404 means not enabled).

That same click creates the `github-pages` environment with a **deployment
branch policy allowing exactly one ref — the default branch**. It is invisible
until something tries to deploy from another ref:

```bash
gh api repos/sdlctools/plugins/environments/github-pages/deployment-branch-policies
```

### Why the snapshot *dispatches* this workflow

`docs-snapshot.yml` runs `gh workflow run "Docs site" --ref main` with the
default `GITHUB_TOKEN` and its own `permissions: actions: write`, right after it
pushes the snapshot to `main`. Both halves of that are deliberate, and both
replace something that looks better and silently does not work:

- **The push would not be enough.** A push made with `GITHUB_TOKEN` **creates no
  workflow runs** — GitHub suppresses them to prevent loops. So the
  `docs:version` snapshot it commits to `main` never reaches `docs.yml`'s push
  trigger: no error, no failed run, no notification, and the site quietly stays
  on the previous version. `workflow_dispatch` and `repository_dispatch` are the
  documented carve-out that always create a run.
- **A reusable-workflow call (`uses: ./.github/workflows/docs.yml`) would build
  the wrong commit.** A called workflow runs in the *caller's* context: a
  `workflow_run` run is at `refs/heads/main`, which the environment accepts, but
  its commit is `main` as it was when the Release run ended, *before* the
  snapshot was pushed, so the published site would lack the new version. And
  a dispatch of `docs-snapshot.yml` itself may run at another ref, which the
  environment refuses:
  `Branch "<ref>" is not allowed to deploy to github-pages due to environment protection rules`.
  **`with: ref: main` does not rescue that** — the input only tells
  `actions/checkout` what to fetch, while the environment gate reads the *run's
  own* ref. Widening the deployment branch policy would "fix" it by letting other
  refs deploy the site. Don't.

A dispatch sidesteps both: it creates its own run at `refs/heads/main`, the
newest commit there, on the one ref the policy allows.

The same reason is why the snapshot is a workflow of its own rather than a step
of `release.yml`'s: `release.yml` pushes the tag with `GITHUB_TOKEN`, so an
`on: push: tags: v*` workflow would never start. `workflow_run` does: it fires
when a Release run completes (the skipped runs of ordinary PRs closed into
`main` too, which the job's `if:` drops, keeping only a `success`), and only
from the copy of `docs-snapshot.yml` on the default branch.

### Versioned docs

`docs-snapshot.yml` (JSW-142) cuts `docusaurus docs:version <X.Y.Z>` onto `main`
**right after the tag**, once a Release run has succeeded:

1. **The version is the tag's.** It takes the latest plain `vX.Y.Z` tag
   (`release.sh latest-tag`, the picker the release itself uses), or the `tag`
   input of a dispatch, rather than recomputing it from a branch name: a second
   implementation is how the tag and the snapshot drift apart.
2. **A no-op when `website/versioned_docs/version-<X.Y.Z>` exists**, so a rerun
   never cuts twice (and publishes nothing: dispatch **Docs site** for that).
3. **The docs copied are the tag's.** When `main` has moved past the tag (a
   dispatch for an older release), `docs/` and `website/sidebars.js` are restored
   from the tag for the cut, then put back.
4. **Commit to `main`**, a plain push (it fails if `main` moved meanwhile:
   rerun it), then **dispatch Docs site** (above).
5. **Bring `development` in step** with the same commit: a fast-forward or a
   merge, pushed, never a force push. A conflict leaves `development` untouched
   and fails the job, naming the files: merge `main` into it by hand.

**The tag no longer carries its own snapshot** (it did through v0.11.0,
cut before the tag): a checked-out `vX.Y.Z` has the docs as they were, and its
snapshot is the `docs: version snapshot vX.Y.Z` commit on `main` right after it.
`versioned_docs/`, `versioned_sidebars/` and `versions.json` are all
**committed**; `website/.gitignore` covers build products only, because an
ignored snapshot is a released version that silently is not on the site.

Which version the **bare `/docs/…` route serves is a decision, not a default**,
and this site takes the opposite one from Docusaurus (JST-294):
`lastVersion: 'current'` in `website/docusaurus.config.js` keeps `../docs` — the
unreleased working docs — at `/docs/<slug>`, and puts each released snapshot at
`/docs/<X.Y.Z>/<slug>`. The navbar's `docsVersionDropdown` is how a reader
reaches those snapshots; it reads `versions.json`, so a new cut needs no config
change.

> **There is no `/docs/next/…` any more.** Docusaurus routes the current version
> at `next` only while it is *not* the last version; here it is, so `next` and
> the bare route are the same thing and only the bare one exists. A `/docs/next/`
> URL written before JST-294 now 404s.

The trade-off it settles: JST-287 baked `site_docs_base`-derived URLs into files
that ship to users' plugin caches, where they can never be corrected. Serving
current at the bare route means a documentation fix reaches those already-installed
readers on merge, rather than waiting for the next release cut — which was judged
worth more than a bare link always describing shipped behaviour.

One consequence needs a config line to keep it honest. Docusaurus banners every
version sorting *after* the last one as "no longer actively maintained", so with
current as the last version that would include the newest snapshot — the shipped
release, and precisely where the dropdown sends readers. `docusaurus.config.js`
therefore reads `versions.json` (which `docs:version` writes newest-first) and
sets `banner: 'none'` on entry `[0]`. It needs no edit when a version is cut, and
older snapshots keep the banner, which is accurate of them.

This decides only *which version* the route serves. `url`, `baseUrl` and
`docs.routeBasePath` still compose to `site_docs_base`, so every baked-in URL
resolves; those three remain the contract described at the top of
`docusaurus.config.js`.

> **The snapshot trap.** `docs:version` copies the docs root and nothing else,
> so anything a published doc references by a relative path from *outside* that
> root resolves fine in the working tree and breaks only inside the snapshot —
> and it **cannot fail until a version cut exists**. Manufacture one before
> merging any docs change that adds an asset:
>
> ```bash
> cd website
> npm run docusaurus -- docs:version 0.0.0-probe
> npm run build     # snapshot-only breakage fails HERE
> rm -rf versioned_docs/version-0.0.0-probe \
>        versioned_sidebars/version-0.0.0-probe-sidebars.json
> git checkout -- versions.json   # or delete it, before the first real cut
> ```
>
> `git status` must come back clean afterwards.

For the manual equivalent — when the workflow can't run (a failed Release run:
its `workflow_run` fires only on a success, so dispatch it, or cut by hand) — see
[SDLC.md → Cutting the docs version by hand](SDLC.md).

______________________________________________________________________

## Tagging Mechanics

Two tag namespaces live in this repo: the releases', and the lab builds' left
from the retired `lab` channel (JSW-142). They must never be confused, because
the release automation does version math on tag names.

### Stable tags — `vX.Y.Z`

Pure SemVer, no prefix beyond `v`, no suffix (no sprint tag, no pre-release).
Created **only** by `release.yml` on a `release/*` or `hotfix/*` merge into
`main`, on the merge commit. The docs snapshot comes after it, a commit of its
own on `main` (see [Versioned docs](#versioned-docs)); releases through v0.11.0
were tagged on their snapshot commit instead.

- **`release/*`** takes its version from the branch name
  (`release/<X.Y.Z>`; a release cut before JSW-141 as `release/sprint-<X.Y.Z>`
  still reads); a malformed name, or a version not above the latest release,
  fails the job. The branch name
  is the single source of truth — to ship a different version, rename or
  re-cut the branch.
- **`hotfix/*`** is always a **patch** bump of the latest stable tag.
- The first ever release (no `v*` tag exists) is **`v0.1.0`**.
- `cut-release.yml` computes the *next* stable version = latest stable tag +
  bump level (default `minor`) and bakes it into the release branch name.

> **The version lives only in the tag** (JSW-141). Neither `plugin.json` nor
> `marketplace.json` carries a `version`, and no release writes one: Claude
> Code then versions a plugin by its source commit, so every release reaches its
> users. A pinned `version` would keep them on the cached copy until the string
> changed. The **docs snapshot** is the one thing committed for a release, by
> `docs-snapshot.yml`, *after* the tag.

### Old lab tags — `vX.Y.Z-lab.N`

The `lab` pre-release channel is retired (JSW-142): `update_lab.yml` is gone,
and nothing mints these any more. The tags it made (`v0.5.0-lab.3`: the latest
stable release a build sat on, then a build counter) stay in the repository,
so the release pickers still have to ignore them.

### Namespace isolation — why old lab tags can't corrupt the stable version math

Both stable pickers scan for `v[0-9]*`, which *also* matches `vX.Y.Z-lab.N`.
Left unfiltered, a lab tag would be mistaken for the latest stable and crash
version resolution. Each picker is therefore hardened to accept only strict
`vX.Y.Z`:

| Workflow | Picker | Guard against lab tags |
| :- | :- | :- |
| `cut-release.yml` | `release.sh latest-tag`: `git ls-remote --tags` → sort → tail | strip to bare name, keep only `vX.Y.Z` (no suffix) |
| `release.yml` | `git describe --match 'v[0-9]*'` | `--exclude '*-*'` (drops any hyphenated tag) |

Result: lab tags are invisible to the stable path, and stable tags are the
only input to version bumps. `scripts/check-release.sh` keeps cases with lab
tags for that reason.
