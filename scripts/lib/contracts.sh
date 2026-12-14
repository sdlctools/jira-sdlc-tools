# contracts.sh — sourced by the check-*.sh scripts: compare a script's real output with a
# case of its contract file (plugins/jira-sdlc/skills/_shared/contracts/<name>.txt; the
# format is that folder's README.md).
#
# The caller defines ok/no (the check scripts' own) and ROOT, the repo root. With
# CONTRACT_LOG set (check-contracts.sh does), every comparison appends
# "<contract>\t<case>\tok|FAIL" to it, so check-contracts.sh can tell a case nobody
# produced from one that matched. With CONTRACT_DUMP=<dir>, each actual output is also
# written to <dir>/<contract>/<case>: the text to paste when a contract changes on purpose.
#
#   contract_run <contract> <case> <command…>   run it; compare stdout, stderr and exit
#   contract_is  <contract> <case> <actual>     compare a rendering made by the caller
#   contract_body <contract> <case>             print the case's body

CONTRACTS_DIR="${CONTRACTS_DIR:-$ROOT/plugins/jira-sdlc/skills/_shared/contracts}"

contract_body() {
  awk -v want="$2" '
    /^=== / { n = split(substr($0, 5), w, " "); on = (w[1] == want); found = found || on; next }
    on { print }
    END { exit found ? 0 : 1 }' "$CONTRACTS_DIR/$1.txt"
}

# contract_norm — the parts that differ per run: the lab's path, and with CONTRACT_SHAS=1 (a check
# whose fixtures make new commits each run) a full commit sha.
contract_norm() {
  local sha='s/\b[0-9a-f]\{40\}\b/<sha>/g'
  [ "${CONTRACT_SHAS:-}" = 1 ] || sha='s/^\b$//'
  sed -e "s#${LAB:-/nonexistent-lab}#<LAB>#g" -e "$sha"
}

contract_is() {
  local want got status=ok
  if [ -n "${CONTRACT_DUMP:-}" ]; then   # updating a contract: what the script prints now, case by case
    mkdir -p "$CONTRACT_DUMP/$1"; printf '%s\n' "$3" | contract_norm > "$CONTRACT_DUMP/$1/$2"
  fi
  if ! want=$(contract_body "$1" "$2"); then
    no "contract $1/$2: no such case in $1.txt"; status=FAIL
  else
    got=$(printf '%s\n' "$3" | contract_norm)
    want=$(printf '%s\n' "$want" | sed -e '/./,$!d')   # leading blank lines aren't part of it
    if [ "$got" = "$want" ]; then ok "contract $1/$2"
    else
      status=FAIL; no "contract $1/$2 — the output no longer matches $1.txt:"
      diff <(printf '%s\n' "$want") <(printf '%s\n' "$got") | sed 's/^/        /'
    fi
  fi
  [ -n "${CONTRACT_LOG:-}" ] && printf '%s\t%s\t%s\n' "$1" "$2" "$status" >> "$CONTRACT_LOG"
  return 0
}

contract_run() {
  local name="$1" case="$2" out err rc
  shift 2
  out=$(mktemp); err=$(mktemp)
  "$@" > "$out" 2> "$err"; rc=$?
  # A stdout without a final newline (jira.sh's JSON) is shown with one: the case's lines are what counts.
  contract_is "$name" "$case" "$(cat "$out"; [ -s "$out" ] && [ -n "$(tail -c1 "$out")" ] && echo; sed 's/^/stderr: /' "$err"; printf 'exit=%s' "$rc")"
  rm -f "$out" "$err"
}
