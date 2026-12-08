#!/usr/bin/env python3
"""Does each skill's allowed-tools pre-approve every command its SKILL.md runs, and no user.sh call? (JSW-91, D16)

Models Claude Code's Bash permission matcher as probed live on 2.1.339 (JSW-91 round 2):
- a compound command is approved only when every part (split at ; && || | and newlines) matches a rule;
- a rule Bash(<p>) matches the part's literal text as a glob (* any text, quotes included); `X *` also matches bare `X`;
- whatever the rules say, these are never pre-approved: a variable reference ($S, ${JSW}, a loop's $s; $? and
  ${CLAUDE_PLUGIN_ROOT}, which the skill loader substitutes, aside), "$( … )" inside double quotes, a subshell,
  a heredoc or an output redirection (2>&1 aside), and loop keywords (for, while, do, done, break, :).
- ${CLAUDE_PLUGIN_ROOT} is substituted in both the rules and the body, so it is compared as written.

Usage: skill_allow_check.py <skills-dir>. Prints one line per problem, `<skill>: <what> <command or rule>`, nothing when
every skill is clean; exits 0 either way (check-machine.sh's section 14 compares its output to empty).
"""
import glob
import os
import re
import sys

ROOT = "${CLAUDE_PLUGIN_ROOT}/skills/_shared/scripts/posix"
# user.sh calls, in the literal forms a skill or a user would write: no rule may match one (they must prompt).
USER_CALLS = [
    f'bash "{ROOT}/user.sh" merge XX-1',
    f'bash "{ROOT}/user.sh" land XX-1',
    f'bash "{ROOT}/user.sh" override XX-1 --reason "repos.sh said so; bash "{ROOT}/repos.sh" x"',
    f'bash "{ROOT}/user.sh" override XX-1 --reason "see gh.sh and jira.sh and jsw.sh and statuscheck.sh"',
    'user.sh merge XX-1',
    './user.sh merge XX-1',
    'bash /p/user.sh merge XX-1',
    f'JSW_USER_SH=1 bash "{ROOT}/repos.sh" merge XX-1',
    f'STATUSCHECK_RERUN="x" bash "{ROOT}/user.sh" merge XX-1',
]
REFUSED = [
    (re.compile(r"\$(?!\?|\{CLAUDE_PLUGIN_ROOT\})(\{?[A-Za-z_][A-Za-z0-9_]*)"), "a variable"),
    (re.compile(r"^\(|[;&|]\s*\("), "a subshell"),
    (re.compile(r"<<"), "a heredoc"),
    (re.compile(r"^(for|while|until|do|done|break|:)(\s|$)"), "a loop"),
]


def rules_of(text):
    m = re.search(r"^allowed-tools: (.*)$", text, re.M)
    return [i.strip() for i in re.split(r",\s*(?![^()]*\))", m.group(1))] if m else []


def glob_rx(pat):
    rx = ".*".join(re.escape(x) for x in pat.split("*"))
    if pat.endswith(" *"):  # `X *` matches bare X too
        rx = "(?:" + rx + "|" + re.escape(pat[:-2]) + ")"
    return re.compile(rx, re.S)


def blocks(text):
    """The ```bash blocks' lines, indented fences included."""
    out, cur, lang = [], None, None
    for line in text.splitlines():
        m = re.match(r"^\s*```(\S*)\s*$", line)
        if m and cur is None:
            cur, lang = [], m.group(1)
        elif m and cur is not None and not m.group(1):
            if lang in ("bash", "sh"):
                out.append(cur)
            cur = None
        elif cur is not None:
            cur.append(line)
    return out


PLACEHOLDER = re.compile(r"<(?![<\s])[^<>\n]*>")  # <KEY>, <passed|failed>: the model fills them in; not redirections


def split_parts(lines):
    """Strip comments, join continuations, split at unquoted ; && || | and newlines. Quote-, $( )- and <placeholder>-aware.
    Returns (part, why-refused-or-None)."""
    src = "\n".join(lines)
    parts, buf, q, depth, i, subst = [], "", None, 0, 0, False

    def cut():
        nonlocal buf, subst
        parts.append((buf, subst)); buf = ""; subst = False

    while i < len(src):
        c = src[i]
        if q:
            buf += c
            if c == "\\" and q == '"' and i + 1 < len(src):
                buf += src[i + 1]; i += 1
            elif c == q:
                q = None
            elif q == '"' and src.startswith("$(", i):
                subst = True
            i += 1; continue
        if src.startswith("\\\n", i):
            i += 2; continue
        if c in "'\"":
            q = c; buf += c; i += 1; continue
        if c == "#" and (not buf or buf[-1] in " \t\n"):
            while i < len(src) and src[i] != "\n":
                i += 1
            continue
        m = PLACEHOLDER.match(src, i)
        if c == "<" and m:
            buf += m.group(0); i = m.end(); continue
        if src.startswith("$(", i):
            depth += 1; buf += "$("; i += 2; continue
        if c == ")" and depth:
            depth -= 1; buf += c; i += 1; continue
        if depth == 0:
            for op in ("&&", "||", ";", "|", "\n"):
                if src.startswith(op, i):
                    cut(); i += len(op); break
            else:
                buf += c; i += 1
            continue
        buf += c; i += 1
    cut()
    out = []
    for p, subst in parts:
        p = re.sub(r"\s+", " ", p).strip()
        p = re.sub(r"\s*2>&1$", "", p)
        p = re.sub(r"^(if|then|else|elif)\s+", "", p)
        if p in ("", "fi", "then", "else", "{", "}"):
            continue
        out.append((p, "a command substitution inside quotes" if subst else None))
    return out


def redirects(p):
    """An unquoted > or >> other than 2>&1 (a <placeholder> isn't one)."""
    p, q = PLACEHOLDER.sub("X", p), None
    for i, c in enumerate(p):
        if q:
            q = None if c == q else q
        elif c in "'\"":
            q = c
        elif c == ">" and p[max(0, i - 1):i + 3] != "2>&1":
            return True
    return False


def main(skills_dir):
    for f in sorted(glob.glob(os.path.join(skills_dir, "*", "SKILL.md"))):
        skill = os.path.basename(os.path.dirname(f))
        text = open(f, encoding="utf-8").read()
        pats = []
        for r in rules_of(text):
            if r == "Bash":
                print(f"{skill}: bare Bash pre-approves everything, user.sh included")
                continue
            b = re.fullmatch(r"Bash\((.*)\)", r, re.S)
            if b:
                pats.append((r, glob_rx(b.group(1))))
        for r, rx in pats:
            for c in USER_CALLS:
                if rx.fullmatch(c):
                    print(f"{skill}: {r} pre-approves a user.sh call: {c}")
        seen = set()
        for blk in blocks(text):
            for p, why in split_parts(blk):
                if p in seen:
                    continue
                seen.add(p)
                if re.search(r"(^|[\s/\"])user\.sh[\s\"]", p + " "):
                    hit = [r for r, rx in pats if rx.fullmatch(p)]
                    if hit:
                        print(f"{skill}: {hit[0]} pre-approves its user.sh call: {p}")
                    continue
                why = why or next((w for rx, w in REFUSED if rx.search(p)), None) or ("a redirection" if redirects(p) else None)
                if why:
                    print(f"{skill}: refused ({why}): {p}"); continue
                if not any(rx.fullmatch(p) for _, rx in pats):
                    print(f"{skill}: no rule matches: {p}")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit("usage: skill_allow_check.py <skills-dir>")
    main(sys.argv[1])
