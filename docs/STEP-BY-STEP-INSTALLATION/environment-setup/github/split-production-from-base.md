---
slug: /step-by-step-installation/split-production-from-base
sidebar_position: 6
sidebar_label: Split production from base
---

# Split production from base

Gitflow needs two **distinct** long-lived branches, and a single-branch repo
isn't a supported configuration: the base (where features merge) and production
(what is released, and where a hotfix is cut from) are two different branches.
First inspect what already exists:

```bash
git branch -a
git remote get-url origin
```

The names are your choice; `main` and `development` are the documented defaults.
If your repo only has `main`, create the base branch off it once:

```bash
git switch main
git switch -c development
git push -u origin development
```

Then record both in the repo's `stack.d/stack.conf` (stack contract 4). The
stack plugin's `/stack:survey` writes it beside its document, `stack.d/STACK.md`:
it asks for the two branches (or reads them from the repo):

```text
BASE_BRANCH=development
PRODUCTION_BRANCH=main
```

jira-sdlc requires that record and reads it nowhere else: `jst-install` runs
`/stack:survey` when it is missing (a project with nothing to run gets the
survey's short document and the file), and the release workflows read the same
file. To change a branch later, edit it, or run the survey again. Each project already managed by
jira-sdlc is surveyed once, from the web app's Stack tab or by `jst-install`
(the `.jst/jira-sdlc-tools.env` keys `DEFAULT_BASE_BRANCH` and
`PRODUCTION_BRANCH` were retired in JSW-148). A member repo records its own
branches in its own `stack.d/stack.conf`.

Protecting both branches is recommended: everything reaches them through a
reviewed PR, which is exactly the flow the skills produce.
