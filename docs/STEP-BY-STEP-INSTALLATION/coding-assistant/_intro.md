## Claude Code

### Remote — from the marketplace (recommended)

#### from console

```bash
claude plugin marketplace add sdlctools/plugins
claude plugin install jira-sdlc@sdlctools
```

#### from within claude code

```text
/plugin marketplace add sdlctools/plugins
/plugin install jira-sdlc@sdlctools
```

### Local — clone, then load with `--plugin-dir`

```bash
git clone https://github.com/sdlctools/plugins.git
claude --plugin-dir <PATH-TO>/plugins/plugins/jira-sdlc
```

See full doc: [Claude Code (extended)](claude-code.md)

## Non Claude Code assistants

This plugin can also be installed as a loose skill set with various coding
assistants other than Claude Code,
[Codex](non-claude-clients/CODEX.md)
[Antigravity](non-claude-clients/ANTIGRAVITY.md),
[Cursor](non-claude-clients/CURSOR.md),
[Kimi Code](non-claude-clients/KIMI-CODE.md), and more. See the
[Platform Compatibility Matrix](#platform-compatibility-matrix) for the full
list and integration status per platform.
