#!/usr/bin/env bash
# jsw.test.sh — tests for jsw.sh against a stub of the web app's API.
#
# No app, no database, no network: a small Python server on 127.0.0.1 answers the
# endpoints jsw calls with canned rows, records each request (method, path, query,
# body, Authorization) for the asserts, and takes new events from the test
# (POST /stub/emit) so the long-poll waits can be woken. A scratch XDG_CONFIG_HOME
# keeps the token file away from the real one. Run it after touching jsw.sh.
#
# Usage:  bash jsw.test.sh
# Exit 0 — all checks passed.   Exit 1 — one or more checks failed.

set -u
HERE=$(cd "$(dirname "$0")" && pwd)
JSW_SH="$HERE/jsw.sh"
command -v python3 >/dev/null 2>&1 || { echo "test: python3 is needed for the stub server" >&2; exit 1; }

PASS=0; FAIL=0
_c() { case "$1" in ok) PASS=$((PASS+1)); printf '  PASS  %s\n' "$2";; no) FAIL=$((FAIL+1)); printf '  FAIL  %s\n' "$2";; esac; }
eq()  { [ "$2" = "$3" ] && _c ok "$1" || _c no "$1 (expected '$2', got '$3')"; }
rc()  { [ "$2" = "$3" ] && _c ok "$1" || _c no "$1 (expected rc $2, got rc $3)"; }
has() { case "$3" in *"$2"*) _c ok "$1" ;; *) _c no "$1 (no '$2' in: $3)" ;; esac; }

TMP=$(mktemp -d "${TMPDIR:-/tmp}/jsw-test.XXXXXX")
STUB_PID=""
trap '[ -n "$STUB_PID" ] && kill "$STUB_PID" 2>/dev/null; rm -rf "$TMP"' EXIT

# ─── the stub ───────────────────────────────────────────────────────────────
mkdir -p "$TMP/stub"
cat > "$TMP/stub/stub.py" <<'PY'
import json, re, sys, threading, time
from http.server import ThreadingHTTPServer, BaseHTTPRequestHandler
from urllib.parse import urlsplit, parse_qs

LOCK = threading.Lock()
CONFIG = {"api": 1, "events": 1}
LOG = []
QUESTION = {"id": 7, "kind": "question", "status": "pending", "tool_name": "AskUserQuestion", "questions": [
    {"id": "q1", "header": "Scope", "question": "Which?", "multi": False,
     "options": [{"label": "Yes (Recommended)", "description": ""}, {"label": "No", "description": ""}]}]}
PERMISSION = {"id": 8, "kind": "permission", "status": "pending", "tool_name": "Bash", "questions": []}
FOLLOWUP = {"measured": True, "model": "claude-opus-5-5", "context": 300000, "turns": 40,
            "warm_until": "2999-01-01T00:00:00.000000+00:00", "window_k_usd": 0.5,
            "estimates": {"resume": {"first_warm": 0.06, "first_cold": 2.4, "per_turn": 0.07},
                          "fresh": {"first": 0.26, "rediscovery": 0.6, "rediscovery_turns": 8, "per_turn": 0.07}}}
RUNS = {
    10: {"id": 10, "kind": "executor", "status": "done", "issue_key": "JSW-1", "outcome": "pr", "revisable": True,
         "session_id": "s-10", "own_cost_usd": 2.5, "session_cost_usd": 2.5, "tokens_cost_usd": 2.4,
         "cache_missed": False, "followup": FOLLOWUP, "report": "done.", "prs": [], "asks": []},
    11: {"id": 11, "kind": "reviewer", "status": "running", "issue_key": "JSW-1", "outcome": "", "revisable": False,
         "session_id": "s-11", "own_cost_usd": None, "session_cost_usd": None, "tokens_cost_usd": None,
         "cache_missed": None, "followup": None, "report": "", "prs": [], "asks": [QUESTION, PERMISSION]},
}
EVENTS = []

def event(type_, subject_type, subject_id, payload, slug="p"):
    with LOCK:
        e = {"id": len(EVENTS) + 100, "type": type_, "project": 1, "project_slug": slug, "issue_key": "JSW-1",
             "subject_type": subject_type, "subject_id": subject_id, "payload": payload, "created": "2026-11-28T00:00:00Z"}
        EVENTS.append(e)
        return e

event("run.queued", "Run", 10, {"kind": "executor"})
event("run.finished", "Run", 10, {"status": "done"})
event("ask.created", "RunAsk", 7, {"run": 11, "kind": "question"})
event("ask.created", "RunAsk", 8, {"run": 11, "kind": "permission"})
event("project.git_synced", "Project", 1, {})

def matches(e, q):
    if "after" in q and e["id"] <= int(q["after"]):
        return False
    if q.get("subject") and q["subject"] != f'{e["subject_type"]}:{e["subject_id"]}':
        return False
    if q.get("types"):
        ok = any(e["type"] == t or (t.endswith(".*") and e["type"].startswith(t[:-1])) for t in q["types"].split(","))
        if not ok:
            return False
    if q.get("include") != "sync" and e["type"].endswith("_synced"):
        return False
    return True

class H(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def send(self, code, body, ctype="application/json"):
        data = body.encode() if isinstance(body, str) else json.dumps(body).encode()
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def handle_any(self):
        url = urlsplit(self.path)
        q = {k: v[-1] for k, v in parse_qs(url.query).items()}
        n = int(self.headers.get("Content-Length") or 0)
        raw = self.rfile.read(n).decode() if n else ""
        body = json.loads(raw) if raw else None
        auth = self.headers.get("Authorization") or ""
        p, m = url.path, self.command
        if p.startswith("/stub/"):
            if p == "/stub/last":
                return self.send(200, LOG[-1] if LOG else {})
            if p == "/stub/config":
                CONFIG.update(body)
                return self.send(200, CONFIG)
            if p == "/stub/emit":
                return self.send(201, event(body["type"], body["subject_type"], body["subject_id"], body.get("payload", {})))
        LOG.append({"method": m, "path": p, "query": q, "body": body, "auth": auth})
        token = auth[7:] if auth.startswith("Bearer ") else ""
        if p == "/status/version/":   # no auth, as the app's
            if CONFIG["api"] is None:
                return self.send(404, "<h1>Not Found</h1>", "text/html")
            return self.send(200, {"api": CONFIG["api"], "events": CONFIG["events"]})
        if token and token != "tok-1":
            return self.send(401, {"error": "unknown agent token"})
        if p == "/api/v1/agent/exchange/":
            if (body or {}).get("code") == "good":
                return self.send(201, {"token": "tok-1", "session": {"id": 1, "label": "lead-1", "state": "live"}})
            return self.send(403, {"error": "this start code isn't valid (each works once)"})
        if p == "/api/v1/agent/me/":
            return self.send(200, {"kind": "agent", "name": "lead-1 for admin"} if token else
                             {"kind": "none", "name": "anonymous", "session": None})
        if m == "POST" and not token:
            return self.send(403, {"error": "staff session required"})
        if p == "/api/v1/active/":
            return self.send(200, {"live": True, "rows": [
                {"key": "JSW-1", "project": {"slug": "p"}, "live": "waiting"},
                {"key": "OTH-1", "project": {"slug": "o"}, "live": ""}]})
        if p == "/api/v1/issues/JSW-1/work/":
            return self.send(200, {"key": "JSW-1", "project": {"slug": "p"}, "shown": 5,
                                   "runs": {"executor": [RUNS[10]], "reviewer": [RUNS[11]], "assigner": []}})
        if p == "/api/v1/issues/JSW-2/work/":   # never run: no previous run, no choice to make
            return self.send(200, {"key": "JSW-2", "project": {"slug": "p"}, "shown": 6,
                                   "runs": {"executor": [], "reviewer": [], "assigner": []}})
        if re.fullmatch(r"/api/v1/issues/[^/]+/work/", p):
            return self.send(404, {"error": "nothing here names it"})
        if p == "/api/v1/profiles/":
            return self.send(200, {"profiles": [{"id": 3, "name": "opus", "retired": False},
                                                {"id": 4, "name": "old", "retired": True}]})
        if p == "/api/v1/prices/":
            return self.send(200, {"models": [], "window_k_usd": 0.5})
        if mm := re.fullmatch(r"/api/v1/projects/p/instances/(\d+)/runs/", p):
            return self.send(201, {"id": 20, "kind": body.get("kind"), "status": "queued", "note": body.get("note"),
                                   "instance": int(mm[1]), "profile": body.get("profile")})
        if p == "/api/v1/projects/p/runs/10/revise/":
            return self.send(201, {"id": 21, "kind": "executor", "status": "queued", "revises": 10, "note": body.get("note")})
        if mm := re.fullmatch(r"/api/v1/runs/(\d+)/", p):
            run = RUNS.get(int(mm[1]))
            return self.send(200, run) if run else self.send(404, {"error": f"no run {mm[1]}"})
        if p == "/api/v1/projects/p/runs/11/asks/7/answer/":
            return self.send(200, {**QUESTION, "status": "answered", "answers": body.get("answers")})
        if p == "/api/v1/events/":
            wait = int(q.get("wait", 0))
            deadline = time.monotonic() + wait
            while True:
                with LOCK:
                    found = [e for e in EVENTS if matches(e, q)]
                if found or time.monotonic() >= deadline:
                    break
                time.sleep(0.05)
            off, lim = int(q.get("offset", 0)), int(q.get("limit", 50))
            page = found[off:off + lim]
            return self.send(200, {"count": len(found), "next": "more" if off + lim < len(found) else None,
                                   "previous": None, "results": page})
        if p.startswith("/api/v1/projects/p/backlog/"):
            return self.send(201 if m == "POST" else 200, {"ok": True, "method": m, "path": p, "body": body})
        if re.fullmatch(r"/api/v1/issues/[^/]+/merge/", p):
            return self.send(404, "<h1>Not Found</h1>", "text/html")
        return self.send(500, "<h1>stub: no route</h1>", "text/html")

    do_GET = do_POST = do_PATCH = handle_any

srv = ThreadingHTTPServer(("127.0.0.1", 0), H)
with open(sys.argv[1], "w") as f:
    f.write(str(srv.server_address[1]))
srv.serve_forever()
PY
python3 -I "$TMP/stub/stub.py" "$TMP/port" & STUB_PID=$!
for _ in $(seq 1 50); do [ -s "$TMP/port" ] && break; sleep 0.1; done
[ -s "$TMP/port" ] || { echo "test: the stub server didn't start" >&2; exit 1; }
BASE="http://127.0.0.1:$(cat "$TMP/port")"

export JSW_URL="$BASE" XDG_CONFIG_HOME="$TMP/config"
unset JSW_TOKEN JSW_PROJECT
J() { bash "$JSW_SH" "$@"; }
last() { curl -s "$BASE/stub/last" | jq -c "$@"; }
stub() { curl -s -X POST -H 'Content-Type: application/json' --data "$2" "$BASE/stub/$1" >/dev/null; }
OUT="$TMP/out"; ERR="$TMP/err"
run() { J "$@" >"$OUT" 2>"$ERR"; }

echo "== jsw.sh against a stub ($BASE) =="

# 1. usage, the handshake, an app that isn't there ---------------------------
run; rc "no command -> 2" 2 $?
run frobnicate; rc "unknown command -> 2" 2 $?
run wait; rc "wait without a run -> 2" 2 $?
run wait 11 --until never; rc "wait --until never -> 2" 2 $?
run wait 11 --timeout 1m30; rc "a duration like 1m30 -> 2" 2 $?
run version; rc "version -> 0" 0 $?
eq "version shows the app's" '{"api":1,"events":1}' "$(jq -c .app "$OUT")"
stub config '{"api": 2}'
run status; rc "an app with another API version -> 7" 7 $?
has "the mismatch is said" "speaks API 2" "$(cat "$ERR")"
stub config '{"api": 1, "events": 2}'
run status; rc "an app with another events version -> 7" 7 $?
stub config '{"api": null, "events": 1}'
run status; rc "an app without status/version -> 7" 7 $?
stub config '{"api": 1, "events": 1}'
JSW_URL=http://127.0.0.1:9 J status >/dev/null 2>"$ERR"; rc "no app at the URL -> 6" 6 $?
has "unreachable names the URL" "no app answers at http://127.0.0.1:9" "$(cat "$ERR")"
JSW_URL=ftp://x J status >/dev/null 2>&1; rc "a non-http URL -> 2" 2 $?

# 2. login, the token file, whoami, logout -----------------------------------
run login --code bad; rc "a bad start code -> 5" 5 $?
has "its reason is the app's" "isn't valid" "$(cat "$ERR")"
run login --code good; rc "login -> 0" 0 $?
TF=$(jq -r .token_file "$OUT")
eq "the session is printed" "lead-1" "$(jq -r .session.label "$OUT")"
case "$(cat "$OUT")" in *tok-1*) _c no "the token is never printed" ;; *) _c ok "the token is never printed" ;; esac
eq "the token file is 0600" "600" "$(stat -c %a "$TF")"
eq "its folder is 0700" "700" "$(stat -c %a "$(dirname "$TF")")"
eq "the file is keyed by the URL" "http_127.0.0.1_$(cat "$TMP/port").json" "$(basename "$TF")"
run whoami; rc "whoami -> 0" 0 $?
eq "whoami sends the stored token" '"Bearer tok-1"' "$(last .auth)"
JSW_TOKEN=nope J whoami >/dev/null 2>"$ERR"; rc "JSW_TOKEN wins, and a bad one -> 3" 3 $?
has "a 401 says how to get a new token" "jsw login --code" "$(cat "$ERR")"
run logout; rc "logout -> 0" 0 $?
[ -e "$TF" ] && _c no "logout removes the token file" || _c ok "logout removes the token file"
run whoami; eq "without a token the app sees nobody" "none" "$(jq -r .kind "$OUT")"
run run executor JSW-2 --fresh; rc "a write without a token -> 5" 5 $?
has "the refusal says to log in" "jsw login --code" "$(cat "$ERR")"
J login --code good >/dev/null

# 3. status, issue ------------------------------------------------------------
run status; rc "status -> 0" 0 $?
eq "status lists every row" 2 "$(jq '.rows | length' "$OUT")"
run status --project o
eq "status --project keeps its rows" '["OTH-1"]' "$(jq -c '[.rows[].key]' "$OUT")"
eq "and says whether they are live" false "$(jq .live "$OUT")"
run issue JSW-1; rc "issue -> 0" 0 $?
eq "issue is the work read" "/api/v1/issues/JSW-1/work/" "$(last -r .path)"
run issue JSW-404; rc "an issue nothing names -> 4" 4 $?

# 4. run: new, the choice, revise, profiles -----------------------------------
run run executor JSW-1; rc "a run whose last one has a session, no flag -> 5" 5 $?
eq "the choice is on stdout" '["revise","fresh"]' "$(jq -c .choose "$OUT")"
eq "with the warm cache" true "$(jq .warm "$OUT")"
eq "and a warm resume's first request" 0.06 "$(jq .revise_first_usd "$OUT")"
eq "and a fresh run's start" 0.86 "$(jq '.fresh_start_usd * 100 | round / 100' "$OUT")"
has "the reason names both flags" "--revise --note FILE" "$(cat "$ERR")"
printf 'fix the test\n' > "$TMP/note"
run run executor JSW-1 --fresh --note "$TMP/note"; rc "run --fresh -> 0" 0 $?
eq "it queues in the issue's instance" "/api/v1/projects/p/instances/5/runs/" "$(last -r .path)"
eq "with the kind and the note" '{"kind":"executor","note":"fix the test"}' "$(last .body)"
run run reviewer JSW-2 --profile opus; rc "a first run needs no flag; a profile by name -> 0" 0 $?
eq "the profile's id is sent" '{"kind":"reviewer","note":"","profile":3}' "$(last .body)"
run run reviewer JSW-2 --profile old; rc "a retired profile -> 4" 4 $?
run run executor JSW-1 --revise; rc "--revise without a note -> 2" 2 $?
run run executor JSW-1 --revise --profile opus --note "$TMP/note"; rc "--revise with a profile -> 2" 2 $?
run run executor JSW-1 --revise --fresh; rc "--revise and --fresh -> 2" 2 $?
printf 'and the docs\n' | J run executor JSW-1 --revise --note - >"$OUT" 2>"$ERR"; rc "--revise --note - (stdin) -> 0" 0 $?
eq "it revises the latest run" "/api/v1/projects/p/runs/10/revise/" "$(last -r .path)"
eq "with the note" '{"note":"and the docs"}' "$(last .body)"
run run reviewer JSW-1 --revise --note "$TMP/note"; rc "revising a running run -> 5" 5 $?
run run executor JSW-404 --fresh; rc "run on an unknown issue -> 4" 4 $?
timeout 10 bash "$JSW_SH" run executor JSW-2 --note >/dev/null 2>&1; rc "a flag without its value -> 2 (never a loop)" 2 $?
run run executor JSW-2 --note "$TMP/no-such-note"; rc "a note file that isn't there -> 2" 2 $?
eq "and it stops before any call but the handshake" "/status/version/" "$(last -r .path)"
run backlog add --project p --title t --what-file "$TMP/no-such"; rc "a what-file that isn't there -> 2" 2 $?

# 5. run show, runs cost ------------------------------------------------------
run run show 10; rc "run show -> 0" 0 $?
eq "run show is the run's detail" "done." "$(jq -r .report "$OUT")"
run run show 99; rc "run show of no run -> 4" 4 $?
run runs cost 10 11; rc "runs cost -> 0" 0 $?
eq "own cost and its window share (K = 0.5)" '[2.5,5]' "$(jq -c '[.runs[0].own_cost_usd, .runs[0].window_share_pct]' "$OUT")"
eq "an unmeasured run is null, not zero" '[null,null]' "$(jq -c '[.runs[1].own_cost_usd, .runs[1].window_share_pct]' "$OUT")"
eq "the total is the measured runs', the rest named" '[2.5,[11]]' "$(jq -c '[.own_cost_usd, .unmeasured]' "$OUT")"

# 6. wait ----------------------------------------------------------------------
run wait 10 --until end; rc "wait --until end on an ended run -> 0" 0 $?
eq "it wakes at once" "end" "$(jq -r .woke "$OUT")"
SECONDS=0
run wait 11 --timeout 2; rc "wait on a run with a pending ask -> 0" 0 $?
eq "a pending ask doesn't wake it (W1): timeout" "timeout" "$(jq -r .woke "$OUT")"
[ "$SECONDS" -ge 2 ] && _c ok "it waited the timeout" || _c no "it waited the timeout ($SECONDS s)"
CUR=$(jq -r .after "$OUT")
( sleep 1; stub emit '{"type": "run.started", "subject_type": "Run", "subject_id": 99, "payload": {}}'
  stub emit '{"type": "ask.answered", "subject_type": "RunAsk", "subject_id": 8, "payload": {"run": 11}}'
  stub emit '{"type": "ask.created", "subject_type": "RunAsk", "subject_id": 7, "payload": {"run": 11}}' ) & EMIT=$!
run wait 11 --until ask --timeout 20; rc "wait --until ask -> 0" 0 $?
wait "$EMIT"
eq "another run's event and an answer don't wake an ask wait" "ask" "$(jq -r .woke "$OUT")"
eq "it gives the ask" 7 "$(jq -r .ask.id "$OUT")"
eq "and the run" 11 "$(jq -r .run.id "$OUT")"
NEXT=$(jq -r .after "$OUT")
eq "its cursor is the waking event's" "$(jq -r .event.id "$OUT")" "$NEXT"
run wait 11 --after "$CUR" --timeout 5
eq "a wait from an older cursor sees the answer first" "ask.answered" "$(jq -r .event.type "$OUT")"
( sleep 1; stub emit '{"type": "run.finished", "subject_type": "Run", "subject_id": 11, "payload": {"status": "done"}}' ) & EMIT=$!
run wait 11 --until end --after "$NEXT" --timeout 20; rc "wait --until end -> 0" 0 $?
wait "$EMIT"
eq "the run's end wakes it" "end" "$(jq -r .woke "$OUT")"
run wait 404 --timeout 1; rc "wait on no run -> 4" 4 $?

# 7. ask answer ---------------------------------------------------------------
run ask answer 7 --recommended; rc "ask answer --recommended -> 0" 0 $?
eq "it picks the recommended option" '[{"id":"q1","pick":["Yes (Recommended)"]}]' "$(last -c .body.answers)"
eq "on the ask's run, in its project" "/api/v1/projects/p/runs/11/asks/7/answer/" "$(last -r .path)"
run ask answer 7 --option no; rc "ask answer --option -> 0" 0 $?
eq "an option by its label, any case" '["No"]' "$(last -c '.body.answers[0].pick')"
run ask answer 7 --option yes
eq "a recommended option without its tag" '["Yes (Recommended)"]' "$(last -c '.body.answers[0].pick')"
run ask answer 7 --option maybe; rc "an option it doesn't have -> 5" 5 $?
has "the refusal lists the options" "Yes (Recommended) | No" "$(cat "$ERR")"
run ask answer 7 --option No --option Yes; rc "more options than questions -> 2" 2 $?
run ask answer 7; rc "neither --option nor --recommended -> 2" 2 $?
run ask answer 8 --recommended; rc "a permission card -> 5" 5 $?
has "it is the user's" "permission card" "$(cat "$ERR")"
run ask answer 9 --recommended; rc "an ask that doesn't exist -> 4" 4 $?

# 8. backlog --------------------------------------------------------------------
run backlog list; rc "backlog without a project -> 2" 2 $?
run backlog list --project p --status new,triaged; rc "backlog list -> 0" 0 $?
eq "the filters are sent" '{"status":"new,triaged"}' "$(last -c .query)"
printf 'what it is\n' > "$TMP/what"
JSW_PROJECT=p J backlog add --title "A finding" --what-file "$TMP/what" --urgency soon --ref JSW-1 --ref x.md --run 10 >"$OUT"
eq "backlog add (JSW_PROJECT)" '{"title":"A finding","what":"what it is","urgency":"soon","run":10,"refs":["JSW-1","x.md"]}' "$(last -c .body)"
run backlog add --project p --what x; rc "backlog add without a title -> 2" 2 $?
run backlog triage 4 --project p
eq "backlog triage" "POST /api/v1/projects/p/backlog/items/4/triage/" "$(last -r '"\(.method) \(.path)"')"
run backlog show 4 --project p
eq "backlog show" "GET /api/v1/projects/p/backlog/items/4/" "$(last -r '"\(.method) \(.path)"')"
run backlog request make 4 5 --title "Two" --project p
eq "request make" '{"items":[4,5],"title":"Two"}' "$(last -c .body)"
printf 'the full text\n' > "$TMP/text"
run backlog request edit 2 --title T2 --text-file "$TMP/text" --items 4,6 --project p
eq "request edit is a PATCH" "PATCH /api/v1/projects/p/backlog/requests/2/" "$(last -r '"\(.method) \(.path)"')"
eq "of what was given" '{"title":"T2","text":"the full text","items":[4,6]}' "$(last -c .body)"
run backlog request edit 2 --project p; rc "request edit with nothing -> 2" 2 $?
run backlog request plan 2 --profile opus --project p
eq "request plan, with a profile" '"/api/v1/projects/p/backlog/requests/2/plan/ {\"profile\":3}"' "$(last -c '"\(.path) \(.body | tojson)"')"
run backlog request discard 2 --project p
eq "request discard" "/api/v1/projects/p/backlog/requests/2/discard/" "$(last -r .path)"

# 9. events -------------------------------------------------------------------
run events --after 101 --types 'run.*'; rc "events --after -> 0" 0 $?
eq "after the cursor, of the types" '[["run.started","run.finished"],false]' "$(jq -c '[[.events[].type], .more]' "$OUT")"
eq "and the next cursor" "$(jq -r '.events[-1].id' "$OUT")" "$(jq -r .after "$OUT")"
run events --limit 2
eq "no cursor: the newest" 2 "$(jq '.events | length' "$OUT")"
( sleep 1; stub emit '{"type": "instance.state", "subject_type": "Instance", "subject_id": 5, "payload": {}}' ) & EMIT=$!
J events --follow --types 'instance.*' --timeout 3 >"$OUT" 2>"$ERR"; rc "events --follow --timeout -> 0" 0 $?
wait "$EMIT"
eq "it prints each new event on a line" "instance.state" "$(jq -r .type "$OUT")"

# 10. merge (JSW-44) ----------------------------------------------------------
run merge JSW-1; rc "merge before JSW-44 -> 5" 5 $?
has "it says merge by policy isn't here yet" "JSW-44" "$(cat "$ERR")"

echo "== $PASS passed, $FAIL failed =="
[ "$FAIL" -eq 0 ]
