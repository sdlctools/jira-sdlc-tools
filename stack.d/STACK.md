# Stack: sdlctools/plugins

Written for JSW-147 on 2026-12-16 from `development` at `6539327`: the short document (nothing to
run), as `/stack:survey` writes it for a project with nothing to run.

## What it is

The Claude Code plugin marketplace with two plugins: `jira-sdlc` (the assigner, executor, reviewer
and QA skills, `jst-install`, and their bash and PowerShell scripts) and `stack` (`/stack:survey`,
`/stack:build`, `/stack:release`). Prompt files and the scripts they run: nothing listens. Its docs
site (`website/`, Docusaurus) is built by CI.

## Project type

A single repo (no `.gitmodules`: `MEMBERS=none` in `stack.d/stack.conf`), run as the `toolchain` pattern: skills and
scripts, no server, no port, no state; `.jst/bootstrap.sh` prepares a worktree (`actionlint` into `venv/`).

## Branches

Features merge into `development`, and `main` is released (`stack.d/stack.conf`'s `BASE_BRANCH` and
`PRODUCTION_BRANCH`): `main` is origin's default branch, so it is what a marketplace install reads, and it should only
ever hold released work. Hotfixes: `hotfix/<name>` is cut from the production branch and its pull request goes into
it; the merge is a patch release (`release.yml` tags it), merged back into the base.

## Release

The generic pair, copied unchanged from `plugins/stack/skills/_shared/release/` (`scripts/check-release.sh`
checks the copies). Its own release step is `docs-snapshot.yml`, on a successful Release run.

The default bump is `minor` (`RELEASE_BUMP`), the release workflows' default, and no members are released with it
(`RELEASE_MEMBERS=none`: a single repo). The credential is the built-in token: a single repo needs no other, and the
workspace's Release all cuts this repo with its own `RELEASE_MEMBERS_TOKEN`.

## Changes

- 2026-12-16 JSW-147: written (the short document): its branches, which its release workflows read, and its release.
- 2026-12-16 JSW-151 (stack contract 4): the values move to `stack.d/stack.conf`; this document is prose. The line
  below stays only until the workspace's main checkout runs a plugin with JSW-151 (`./stack update` after it lands):
  that older plugin, and the web app beside it, read this repo's branches from it.

## Transitional (JSW-151)

Branches: . base=development production=main
