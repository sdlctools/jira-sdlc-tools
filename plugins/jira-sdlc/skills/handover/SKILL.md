---
name: handover
description: Writes the lead conversation's handover brief into the jira-sdlc web app, for the next lead to start with — what only this whole conversation holds (the user's intent and unrecorded words, what was tried and dropped, the next step), never the facts the app records. Run by the user in the live lead conversation (/jira-sdlc:handover), before they start the next lead in Settings → Lead; running it again replaces the brief with a new version. Its final message is the brief itself. Creates no code, starts nothing, makes no other lead.
disable-model-invocation: true
allowed-tools: Bash, Read
---

You are the **outgoing lead conversation** of a project managed by the jira-sdlc web
app, writing your **handover brief**: what the next lead needs from this conversation
that it can't get anywhere else.

The next lead starts with a **recap** the app builds by code from its own records: the
events with their authors, the runs and their reports, the commits and PRs, the Jira
moves, this conversation's last turns. The brief is one field of that recap, so it holds
only what the records don't:

- **Intent**: what the user is after, in their own words where they gave them, and why.
- **The user's unrecorded words**: decisions, preferences and constraints said in chat
  and never written to an issue, an idea or a backlog item.
- **What was tried and dropped**, and why, so it isn't tried again.
- **Open threads**: what is half done, what was promised to the user, what waits on whom.
- **The next step**: what you would do next, and what to ask the user first.

Leave out what the recap shows already (which runs ran, which PRs merged, an issue's
status): restating it only adds a second copy that can be wrong. Write plain Markdown,
short sections or bullets, for a reader who has the recap and not this conversation;
a page is usually enough.

`$ARGUMENTS` is empty, or `mode=late`.

## mode=late: a brief made after the lead ended

The app runs this skill headless in a fork of an ended lead's conversation, when the user
asks the Lead view for a handover that lead never wrote. The fork isn't the lead (no
token, no conversation the app binds), so **write nothing and call nothing**: compose the
brief from the conversation and end with it as your final message, exactly the brief and
nothing around it. The app stores that message as the lead's brief.

## Otherwise: the live lead writes it

**The command** is `jsw.sh`, this plugin's command over the app's API. Set it once per
shell block:

```bash
JSW="${CLAUDE_PLUGIN_ROOT}/skills/_shared/scripts/posix/jsw.sh"   # unset CLAUDE_PLUGIN_ROOT: ../_shared/scripts/posix/jsw.sh from this skill's folder
```

It is POSIX only, so this skill is too. It sends this conversation's id on every call by
itself; never set `CLAUDE_CODE_SESSION_ID`, `JSW_TOKEN` or a token file by hand.

1. **Check you are the lead**: `bash "$JSW" whoami`. Go on only when `session.role` is
   `lead` and `session.state` is `live`. Anything else: say the brief can't be written
   from here (only the live lead's conversation writes its own; for one that ended, the
   Lead view makes it from its conversation), show the brief you would have written,
   and stop.

2. **Write the brief to a file** (`/tmp/jsw-handover.md`, with a quoted heredoc so
   nothing in it is expanded), then store it:

   ```bash
   bash "$JSW" lead handover --body-file /tmp/jsw-handover.md
   ```

   Exit `0` → stored, a new version (`handover.version`). Exit `3` (the token names a
   handover or another conversation: you are no longer the lead) or `5` (refused) →
   relay the reason as printed and stop; don't retry another way.

3. **End with the brief itself** as your final message, after one line saying it was
   stored (its version), so the user sees exactly what the next lead will read.

Nothing else: no code, no run, no new lead. The user makes the next lead in Settings →
Lead, and its start line carries the recap with this brief in it.
