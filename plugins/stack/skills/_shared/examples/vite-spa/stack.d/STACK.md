# Stack: vite-spa (the stack plugin's example)

Written by /stack:survey on 2026-12-13 from development at its first commit.

## What it is

A single-page app built with Vite. Its only process is the Vite dev server, which serves the
app and hot-reloads it; the APIs it calls are remote and read-only. A git-ignored `.env.local`
holds its settings, a secret among them.

## Project type

A single repo (no `.gitmodules`, so `MEMBERS=none` in `stack.d/stack.conf`), run as the `vite-spa` pattern: one front
end with a dev server, and no backend of its own.

## Branches

Features merge into `development`, and `main` is what is released (`stack.d/stack.conf`'s `BASE_BRANCH` and
`PRODUCTION_BRANCH`): the repo started that way, and the release workflows cut from the one into the other. Hotfixes:
`hotfix/<name>` is cut from the production branch and its pull request goes into it; the merge is a patch release
(`release.yml` tags it), merged back into the base.

## Components

| Component | What it does | Runs as | Listens on (main) | Ready when |
| -- | -- | -- | -- | -- |
| web | serves the app, hot-reloads it | `yarn dev --host 127.0.0.1 --port <port> --strictPort` | :5173 | `GET /` → 200 |

## Resources in two places

| Resource | Main checkout | Another checkout (instance N) | Why |
| -- | -- | -- | -- |
| the dev server's port | 5173 | own copy, from N | two processes can't bind one port |
| `node_modules` | installed | copied in when `yarn.lock` matches, else installed | a branch can change the lockfile |
| `.env.local` | the human's | copied in, `0600` | the app reads it, nothing in it is per instance |
| the remote APIs | shared | shared | the app only reads them |

## Diagram

```mermaid
flowchart LR
  subgraph main["Main checkout"]
    m_web["web :5173"]
  end
  subgraph inst["Another checkout (instance N)"]
    i_web["web, its own port"]
  end
  api["remote APIs"]
  m_web --> api
  i_web --> api
```

## Instances and ports

| Decision | Value | Why |
| -- | -- | -- |
| Issues' worktrees | `16-31` | the default |
| Playgrounds | `8-15` | the default |
| Jobs | `4-7` | the default |
| Trials | `2-3` | the default |
| Long-running services | 1: web | the dev server is the only process an instance runs |
| Ports per instance | 1 | 1 is a power of two already: a second service would take 2 |

## What the stack needs from the host

One port per instance (the dev server's), no subnet, no containers. `yarn test` and `yarn lint`
listen on nothing. Node and Yarn through fnm, curl, `ss` and `setsid`. No shared service has to
run first.

## What can be checked with nothing running

`yarn lint` and `yarn test` need no running service.

## Changes to the existing stack

none

## Before the build

none

## Open questions

none

## Notes

none

## Changes

- 2026-12-13 /stack:survey: written.
- 2026-12-14 the stack plugin's new defaults: *Instances and ports* (ranges 2-31, one port per instance).
- 2026-12-16 JSW-147: *Branches*, the branch model the release workflows read.
- 2026-12-16 JSW-151 (stack contract 4): the members and branches move to `stack.d/stack.conf`; this document is prose.
