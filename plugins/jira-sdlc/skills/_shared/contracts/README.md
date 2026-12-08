# The plugin's contracts with the jira-sdlc web app

The jira-sdlc web app (`sdlctools/jira-sdlc-web`) runs this plugin's scripts and skills
and parses what they print. Each interface it parses has one file here: what the script
or the skill prints, its error and exit-code forms included. Both sides test against the
same file:

- **The plugin** (`scripts/check-contracts.sh`, run by hand and in `validator.yml`): each
  script still prints exactly what its file says, and each skill still names its markers.
- **The web app** (`backend/server/core/tests/test_contracts.py`): its parser reads every
  case of every file, at the plugin commit its CI pins (`JSW_PLUGIN_REF`), and at the
  commit the workspace's landing PR records.

So a format change shows up as a changed file in the plugin PR's diff, and a change to one
is a change to both members, made in one issue. The source of each interface carries a
`contract: <name> (contracts/<name>.txt)` line in its header, naming the web's parser.

## The format

A file is a header of `# key: value` lines, then its cases.

```
# contract: repos-gate
# kind: script
# source: skills/_shared/scripts/posix/repos.sh (gate)
# parser: core/landing.py (parse_gate, read_gate)
# checked-by: scripts/check-repos.sh
# what: one line or more on what the interface is and how it is read

=== review
phase=review
…
exit=0
```

| Header key | Means |
| -- | -- |
| `contract` | the file's name without `.txt`; the source's `contract:` line names it |
| `kind` | `script` (cases are a script's real output), `marker` (cases are lines a skill ends with, or a note it is given, or the first line of a comment a script writes on Jira: a story's findings, JSW-90), `file` (cases are a file the app writes or reads: a credential profile, the env template's keys) or `record` (cases are a GitHub commit status a script posts and the machine and the app read back: `jsw/review`, `jsw/qa`, `jsw/land`) |
| `source` | (any number) a file the interface lives in, from the plugin root (`plugins/jira-sdlc/`); each carries the line `contract: <name> (contracts/<name>.txt)` |
| `parser` | where the web app reads it, from `jira-sdlc-web/backend/server/`; `none` when only a skill reads it |
| `checked-by` | the plugin check that produces each case (`script` and `file`), then any note |
| `planned` | (optional) the interface isn't built yet: the value names the step that builds it. See *Planned contracts* below |
| `literal` | (`marker`, any number) text one of the sources contains verbatim |
| `shape` | (`marker`, any number) an ERE; some line of a case that reads something matches one, and no line of a `reads=-` case (a near-miss: no marker) does. A line is matched with a list marker, `#`, bold or code around it taken off. (`record`) an ERE the `description=` of every case but a `reads=invalid` one matches |
| `what` | prose; several lines allowed |

A case starts with `=== <name>`, optionally followed by `key=value` words (`reads=<outcome>`
for a marker or a record: what the web's parser makes of it, `-` for nothing, `invalid` for a record the validity rules refuse). Its body runs to the next `===` line:

- `script`: the stdout lines, then any `stderr: <line>` lines, then `exit=<code>` last.
  Machine-specific parts are normalized: a scratch path is `<LAB>`, and where the fixtures make
  new commits each run (`check-repos.sh`), a commit is `<sha>`.
- `file`: the file's text, or the keys it holds.
- `marker`: the text itself, one line or more.
- `record`: the status as GitHub returns it, one `key=value` line each: `context=`, `state=` (`success`, `failure`,
  `error` or `pending`), `description=` (140 characters at most: GitHub's limit), and `creator=` (`bot`, the
  project's PAT account, or `other`). Every case names the same context.

A tab in a body is a real tab: the TSV forms are kept as printed.

## Planned contracts

A **planned** contract is an interface that is designed but not built yet: an output a new command will print, a
record it will post. Its file carries `# planned: <the step that builds it>` after `# kind:`, and its cases are the
target text, written before any script prints it, so the issue that builds it, the app's parser and the reviewer all
work against one checked-in text. Today's planned contracts are the story machine's, from
[stories-spec.md](../stories-spec.md) (its §17 names the steps).

- **Its header** names what it will be: `source:` the file the interface will live in (it may not exist yet),
  `parser:` where the app will read it (or `none`), `checked-by:` the check that will produce its cases (it may not
  exist yet).
- **The plugin** (`check-contracts.sh`) checks a planned file for what holds without a source: it is well formed (as
  any file: it names itself, a known kind, its parser and its source, unique cases, a script case ending with
  `exit=<code>`, a record case's lines), and a marker's or a record's cases match its shapes. It runs nothing, checks
  no literal and no coverage, and lists the planned contracts it found. **No source may carry a planned contract's
  `contract:` line**: that line is what makes it live, so it fails until `planned:` goes.
- **The web app** (`core/tests/test_contracts.py`) loads every planned file, reads none, and fails if one is also
  in its list of contracts it reads: a planned contract isn't part of the interface between the members yet.
- **Becoming live** is one issue, the step that builds it: the source gets its `contract:` line, the check that
  produces the cases is added (`checked-by:`), `planned:` is removed, and the app's parser and test read every case
  (its test fails until they do). That issue may correct the planned text: the file in its PR is the contract.
