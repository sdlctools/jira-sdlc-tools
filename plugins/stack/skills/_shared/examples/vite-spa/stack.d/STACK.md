# Stack: vite-spa (the stack plugin's example)

Written by /stack:survey on 2026-12-13 from development at its first commit.

## What it is

A single-page app built with Vite. Its only process is the Vite dev server, which serves the
app and hot-reloads it; the APIs it calls are remote and read-only. A git-ignored `.env.local`
holds its settings, a secret among them.

## Project type

|  | Value | Evidence |
| -- | -- | -- |
| Repo layout | `single` | no `.gitmodules` |
| Run pattern | `vite-spa` | one front end with a dev server, no backend of its own |

Members: none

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

## What the stack needs from the host

One port per instance (four reserved), no subnet, no containers. Node and Yarn through fnm,
curl, `ss` and `setsid`. No shared service has to run first.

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
