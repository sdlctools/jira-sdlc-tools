# Stack: sdlctools/plugins

Written for JSW-147 on 2026-12-16 from `development` at `6539327`: the short document (nothing to
run), as `/stack:survey` writes it for a project with nothing to run.

## What it is

The Claude Code plugin marketplace with two plugins: `jira-sdlc` (the assigner, executor, reviewer
and QA skills, `jst-install`, and their bash and PowerShell scripts) and `stack` (`/stack:survey`,
`/stack:build`, `/stack:release`). Prompt files and the scripts they run: nothing listens. Its docs
site (`website/`, Docusaurus) is built by CI.

## Project type

|  | Value | Evidence |
| -- | -- | -- |
| Repo layout | `single` | no `.gitmodules` |
| Run pattern | `toolchain` | skills and scripts, no server, no port, no state; `.jst/bootstrap.sh` prepares a worktree (`actionlint` into `venv/`) |

Members: none

## Branches

| Repo | Base | Production | Why |
| -- | -- | -- | -- |
| this repo (`.`) | `development` | `main` | features merge into `development`; `main` is released, and is what a marketplace install reads (origin's default branch) |

Hotfixes: `hotfix/<name>` is cut from the production branch and its pull request goes into it; the
merge is a patch release (`release.yml` tags it), merged back into the base.

Branches: . base=development production=main

## Release

The generic pair, copied unchanged from `plugins/stack/skills/_shared/release/` (`scripts/check-release.sh`
checks the copies). Its own release step is `docs-snapshot.yml`, on a successful Release run.

| Decision | Value | Why |
| -- | -- | -- |
| Default bump | `minor` | the release workflows' default |
| Members released with it | none | a single repo |
| Credential | the built-in token | a single repo; the workspace's Release all cuts this repo with its own `RELEASE_MEMBERS_TOKEN` |

Release bump: minor
Release members: none

## Changes

- 2026-12-16 JSW-147: written (the short document): its branches, which its release workflows read, and its release.
