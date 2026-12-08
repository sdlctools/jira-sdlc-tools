#!/usr/bin/env bash
# user.sh — the user's decisions about a story or an issue, as commands (stories-spec.md §11, D7, D12, D15, D16; JSW-91).
#
# Usage: bash user.sh merge <KEY>                       merge an issue's (or a feature's) PRs, in the machine's order
#        bash user.sh land <STORY>                      a story's Land into its base: R5, its QA gate, then as merge
#        bash user.sh relink <B> (--drop <A> | --add <A>)   B's dependency on A (Jira's "Blocks" link)
#        bash user.sh confirm-fixes <STORY> [--findings <ids>] [--leave-out <ids>] [--part <n>]
#        bash user.sh dismiss <STORY> --finding <id> --reason <text>
#        bash user.sh override <STORY> --reason <text>  land without passing QA: a jsw/qa success naming the reason
#        bash user.sh release-hold <STORY> --reason <text>   a stopped or abandoned story's hold on the landing lock
#        [--role assigner|executor|reviewer]            the Jira credential (default: reviewer)
#
# Separate from repos.sh on purpose (D16): no skill's allowed-tools pre-approves user.sh, and jst-install writes one
# "always ask" rule for it into the project's Claude settings (permissions.ask: Bash(*user.sh*)), so every call is a
# permission the user grants: a prompt in a terminal, a card in the app, denied with nobody to ask (claude -p). That is
# the gate headless, and the only one: a prompt, not a lock (the threat model is mistakes, not a hostile caller:
# stories-spec §11). Inside an app run (JSW_RUN set: the app sets it on every run it starts) it refuses: there, the
# app's landing queue and its buttons are the route, with their grants and checks.
#
# Each verb is the machine's (repos.sh: merge, relink, fixes, dismiss, record qa override and release-hold only through here, JSW_USER_SH; confirm-fixes is fixes, override
# is record qa override, dismiss and release-hold are theirs): it reads in full first, acts only on a complete read,
# under the story's lock or the landing lock, and a re-run finishes what a stop left. Output: key=value lines.
# Exit 0 done; 1 refused (error=, nothing changed: not approved, not covered, blocked, inside an app run, a lock held);
# 4 unknown (a read wasn't complete: nothing done); 2 usage, on stderr. contracts/user-commands.txt is the format.
#
# POSIX only, as the story machine (stories-spec §13).
#
# contract: user-commands (contracts/user-commands.txt): never parsed by the app (inside an app run it refuses).

set -u
SC_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
die_usage() { printf 'user: %s\n' "$1" >&2; exit 2; }

VERBS="merge, land, relink, confirm-fixes, dismiss, override, release-hold"
VERB="${1:-}"
case "$VERB" in
  merge|land|relink|confirm-fixes|dismiss|override|release-hold) shift ;;
  "") die_usage "a verb is required — one of: $VERBS" ;;
  *)  die_usage "unknown verb '$VERB' — one of: $VERBS" ;;
esac
KEY="${1:-}"
case "$KEY" in -*|"") die_usage "$VERB needs an issue key first (user.sh $VERB <KEY> …)" ;; esac
shift
printf '%s' "$KEY" | grep -Eqx '[A-Za-z][A-Za-z0-9]*-[0-9]+' || die_usage "$VERB needs an issue key (got '$KEY')"
ROLE=reviewer
ARGS=()
while [ $# -gt 0 ]; do
  case "$1" in
    --role) [ $# -ge 2 ] || die_usage "--role needs a value"; ROLE="$2"; shift 2 ;;
    --role=*) ROLE="${1#--role=}"; shift ;;
    --drop|--add|--findings|--leave-out|--part|--finding|--reason)
      [ $# -ge 2 ] || die_usage "$1 needs a value"
      case "$VERB:$1" in
        relink:--drop|relink:--add|confirm-fixes:--findings|confirm-fixes:--leave-out|confirm-fixes:--part) ;;
        dismiss:--finding|dismiss:--reason|override:--reason|release-hold:--reason) ;;
        *) die_usage "$1 isn't an option of $VERB" ;;
      esac
      ARGS+=("$1" "$2"); shift 2 ;;
    *) die_usage "unknown argument '$1'" ;;
  esac
done
case "$ROLE" in assigner|executor|reviewer) ;; *) die_usage "--role is assigner, executor or reviewer (got '$ROLE')" ;; esac

# Inside an app run: the app's route, never this one (its grants, its landing queue, its records of who decided).
if [ -n "${JSW_RUN:-}" ]; then
  case "$VERB" in
    merge|land) printf 'error=inside an app run: merges go through the app'"'"'s landing queue (jsw merge)\n' ;;
    *)          printf 'error=inside an app run: %s is the user'"'"'s, on the app'"'"'s story page\n' "$VERB" ;;
  esac
  exit 1
fi

R="$SC_DIR/repos.sh"
case "$VERB" in
  merge)         JSW_USER_SH=1 exec bash "$R" merge "$KEY" --role "$ROLE" ;;
  land)          JSW_USER_SH=1 exec bash "$R" merge "$KEY" --land --role "$ROLE" ;;
  relink)        JSW_USER_SH=1 exec bash "$R" relink "$KEY" ${ARGS[@]+"${ARGS[@]}"} --role "$ROLE" ;;
  confirm-fixes) JSW_USER_SH=1 exec bash "$R" fixes "$KEY" ${ARGS[@]+"${ARGS[@]}"} --role "$ROLE" ;;
  dismiss)       JSW_USER_SH=1 exec bash "$R" dismiss "$KEY" ${ARGS[@]+"${ARGS[@]}"} --role "$ROLE" ;;
  override)      JSW_USER_SH=1 exec bash "$R" record qa override "$KEY" ${ARGS[@]+"${ARGS[@]}"} --role "$ROLE" ;;
  release-hold)  JSW_USER_SH=1 exec bash "$R" release-hold "$KEY" ${ARGS[@]+"${ARGS[@]}"} --role "$ROLE" ;;
esac
