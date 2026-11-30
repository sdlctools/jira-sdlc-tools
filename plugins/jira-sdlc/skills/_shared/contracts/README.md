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
| `kind` | `script` (cases are a script's real output), `marker` (cases are lines a skill ends with, or a note it is given) or `file` (cases are a file the app writes or reads: a credential profile, the env template's keys) |
| `source` | (any number) a file the interface lives in, from the plugin root (`plugins/jira-sdlc/`); each carries the line `contract: <name> (contracts/<name>.txt)` |
| `parser` | where the web app reads it, from `jira-sdlc-web/backend/server/`; `none` when only a skill reads it |
| `checked-by` | the plugin check that produces each case (`script` and `file`), then any note |
| `literal` | (`marker`, any number) text one of the sources contains verbatim |
| `shape` | (`marker`, any number) an ERE; some line of a case that reads something matches one, and no line of a `reads=-` case (a near-miss: no marker) does. A line is matched with a list marker, `#`, bold or code around it taken off |
| `what` | prose; several lines allowed |

A case starts with `=== <name>`, optionally followed by `key=value` words (`reads=<outcome>`
for a marker: what the web's parser makes of it, `-` for nothing). Its body runs to the next `===` line:

- `script`: the stdout lines, then any `stderr: <line>` lines, then `exit=<code>` last.
  Machine-specific parts are normalized: a scratch path is `<LAB>`, and where the fixtures make
  new commits each run (`check-repos.sh`), a commit is `<sha>`.
- `file`: the file's text, or the keys it holds.
- `marker`: the text itself, one line or more.

A tab in a body is a real tab: the TSV forms are kept as printed.
