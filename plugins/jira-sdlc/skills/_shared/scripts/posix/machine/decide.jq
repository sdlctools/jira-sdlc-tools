# machine/decide.jq — the story machine's decide (stories-spec.md §5, §6, §9): a pure function from the facts
# machine/collect.sh gathered to every state and next action, for one issue or one story and its features.
# No I/O, no clock: the same facts always give the same answer, which is what its fixtures test
# (scripts/fixtures/machine/, scripts/check-machine.sh). Written in jq (D14): no new dependency.
#
# Called as `jq -f decide.jq --arg view next|story|decision facts.json`. `decision` is the whole answer as
# JSON (what advance acts on and the fixtures compare); `next` and `story` render it as the contract files
# repos-next.txt and repos-story.txt say, ending with an `exit=<code>` line the caller turns into its exit.
#
# Layer 1 (§6) is one branch's lifecycle and never asks what kind of issue it serves; layer 2 (§9) is the
# only place that knows children, order, findings and story QA. Precedence when several apply: unknown >
# stopped > blocked > conflict > the layer-1 state. A story shows layer 2 until its QA gate is passed,
# then exactly its own branch's layer-1 state (the composition rule).

# --- small helpers ---------------------------------------------------------------------------------------
def andjoin: if length == 0 then "" elif length == 1 then .[0] else (.[:-1] | join(", ")) + " and " + .[-1] end;
def short: if . == null then "-" else .[0:12] end;
def num: (split("-") | .[1] | tonumber? // 0);
def rlabel($r): (if $r.role == "root" then ($r.slug | split("/") | last) else $r.repo end);
def prlabel($r; $p): "\(rlabel($r))#\($p.number)";
def kindof: if (.summary | startswith("Refresh: ")) then "refresh"
            elif (.summary | test("^Fixes: round [0-9]+")) then "fixes" else "feature" end;

# A record counts only when its context and version are known, its state agrees with its text and the bot
# posted it (§10); anything else is invalid (stopped code=record-invalid).
# A lander commit's moves are the merge commits of its key's PRs in each member (or, merging the base in, the base's
# own pointer): collect read its shape (machine/land.sh land_shape), this checks the pointers against the PRs.
def lander_moves_ok($F; $c):
  ($c.key // "") != ""
  and ([($c.moves // {}) | to_entries[] | .key as $m | .value as $s
        | ((($c.base // []) | index($m)) != null)
          or ([$F.repos[] | select(.repo == $m and .ok) | . as $r | .prs[]
               # invariant 3: merged into that member's base for the set (the story's branch for a feature's landing,
               # else the member's own base), and still on it: the same rule as land --check's
               | select(.state == "MERGED" and .merge_oid == $s and .key == $c.key and (.cross | not)
                        and (if (($c.want // "-") | test("^(feature|hotfix)/")) then .base == $c.want else .base == $r.own_base end)
                        and .reach == "yes")] | length > 0)] | all);
# A PR whose head is a chain of lander commits is covered by the review of the commit under them (invariant 4), or
# needs none when that commit is on its base already (no work of the root's own).
def record_of($r; $rev):   # a jsw/review status, by the validity rules (§10): success, failure or invalid
  if ($rev.creator == $r.viewer and $r.viewer != "")
     and ($rev.description | test("^v1 (approved|changes requested) · reviewer · run (app:[0-9]+|session:[0-9a-f-]{36})( · kept over a clean refresh of [0-9a-f]{12})?$"))
     and (($rev.state == "success" and ($rev.description | startswith("v1 approved")))
          or ($rev.state == "failure" and ($rev.description | startswith("v1 changes requested"))))
  then (if $rev.state == "success" then "success" else "failure" end)
  else "invalid" end;
def review_of($r; $p):   # contract: record-review (contracts/record-review.txt): its shape, read here
  # A record on the head itself is the newest verdict on that code: it wins over the review under the lander chain
  # (JSW-88 review, finding 2: changes requested on a landing PR's head was ignored).
  if $p.lander != null and $p.head_review != null then record_of($r; $p.head_review)
  elif $p.lander != null and ($p.lander_ok | not) then "invalid"
  elif $p.lander != null and $p.lander.base then "success"
  elif $p.review == null then "none"
  else record_of($r; $p.review) end;
def qa_of($r):
  if $r.story_qa == null then "none"
  elif ($r.story_qa.creator == $r.viewer and $r.viewer != "")
       and ($r.story_qa.description | test("^v1 (passed|failed|incomplete) · round [0-9]+ · (run (app:[0-9]+|session:[0-9a-f-]{36})|override by the user: .+)$"))
       and (($r.story_qa.state == "success" and ($r.story_qa.description | startswith("v1 passed")))
            or ($r.story_qa.state == "failure" and ($r.story_qa.description | startswith("v1 failed")))
            or ($r.story_qa.state == "error" and ($r.story_qa.description | startswith("v1 incomplete"))))
  then $r.story_qa.state else "invalid" end;
def qa_round($r): ($r.story_qa.description // "" | capture("· round (?<n>[0-9]+) ·") | .n | tonumber) // 0;

(. as $F0 | .repos |= map(.prs |= map(if .lander != null
   then . + {lander_ok: ([.lander.chain[] | lander_moves_ok($F0; .)] | all)} else . end))) as $F
| ($F.jira.issues | map({(.key): .}) | add // {}) as $I
| ([$F.repos[] | select(.role == "root")] | first) as $ROOT
| ($ROOT.story_branch // null) as $SB
| ([$F.repos[] | select(.role == "member")] | length > 0) as $MEMBERS
| (if $F.jira.ok | not then $F.jira.reason
   elif ($F.story != null and ($F.comments.ok | not)) then $F.comments.reason
   else ([$F.repos[] | select(.ok | not) | .reason] | first) end) as $GLOBAL_UNKNOWN

# The base a key's PRs target in repo $r: the story's own branch → that repo's base; a feature → the
# story's branch; a single issue → the repo's base for it (collect chose it).
| def expected($r; $k):
    if $F.story != null and $k == $F.story then $r.own_base
    elif $F.story != null then ($SB // $r.base) else $r.base end;

# --- layer 1: one key's PR set across the repos --------------------------------------------------------------
  def view($r; $k):
    expected($r; $k) as $exp
    | [$r.prs[] | select(.key == $k and (.cross | not))] as $p
    | {r: $r, exp: $exp,
       open: [$p[] | select(.state == "OPEN")],
       merged: ([$p[] | select(.state == "MERGED")] | sort_by(.number) | reverse),
       closed: ([$p[] | select(.state == "CLOSED")] | sort_by(.number) | reverse),
       branch: ([$r.branches[] | select(.key == $k)] | first)}
    | .eff = (.open[0] // .merged[0] // .closed[0])
    | .has_branch = (.branch != null and .branch.tip != null)
    | .part = (((.open + .merged + .closed) | length) > 0 or (.has_branch and ((.branch.ahead // 0) > 0)));

  # Reads after writes (§10): a status this machine posted on a head (the ledger, $F.posted) that the read doesn't
  # show yet — none, or an older one — is a stale read: unknown, read again, never acted on. Compared to the second
  # (GitHub's REST and GraphQL answers write the same instant; a finer one must never make an equal status stale).
  def stale($p):
    ((($p.head_review // $p.review).created // "") | .[0:19]) as $seen
    | [($F.posted // [])[] | select(.sha == $p.last_oid and .context == "jsw/review" and (.created | .[0:19]) > $seen)] | first;

  def vunknown:
    .r as $r
    | ([.open[] | select(.head_oid != .last_oid) | "\(prlabel($r; .))'s head isn't its last commit yet (GitHub is still updating it): read again"]
       + [.open[] | . as $p | stale($p) | select(. != null)
          | "\(prlabel($r; $p)): the jsw/review status posted at \(.created) isn't visible yet (GitHub answered an older one): read again"]
       + [.merged[] | select(.reach == "unknown") | "\(prlabel($r; .))'s merge commit can't be checked against origin/\(.base): read again"]
       + [.merged[] | select(.landed == "unknown") | "\(prlabel($r; .))'s merge commit can't be checked against the workspace's pointer: read again"]
       + [.open[] | select((.ci // "") | startswith("unknown")) | "CI: \(.ci | sub("^unknown "; ""))"]
       + (if .branch.merge.result == "error" then ["\(rlabel($r)): \(.branch.merge.files)"] else [] end)) | first;

  def vstop:
    .r as $r | .exp as $exp
    | if (.open | length) > 1 then {code: "several-open", reason: "\(.open | map(prlabel($r; .)) | andjoin) are all open: close all but one"}
      elif (.open | length) == 1 and .open[0].base != $exp
      then {code: "off-base", reason: "\(prlabel($r; .open[0])) targets \(.open[0].base), but its base is \($exp)"}
      elif (.open | length) > 0 and ([.merged[] | select(.base == $exp)] | length) > 0
      then {code: "reopened-after-merge", reason: "\(prlabel($r; .merged[0])) merged, and \(prlabel($r; .open[0])) is open from the same branch: a merged issue is final, a fix is a new issue"}
      elif ([.merged[] | select(.reach == "no" or .reach == "gone")] | length) > 0
      then ([.merged[] | select(.reach == "no" or .reach == "gone")] | first) as $m
           | {code: "merged-not-in-base", reason: "\(prlabel($r; $m)) merged, but its merge commit isn't on origin/\($m.base)\(if $m.reach == "gone" then " (the branch is gone)" else "" end)"}
      elif (.open | length) == 0 and (.merged | length) > 0 and ([.merged[] | select(.base == $exp)] | length) == 0
      then {code: "off-base", reason: "\(prlabel($r; .merged[0])) merged into \(.merged[0].base), but its base is \($exp)"}
      elif (.open | length) == 0 and (.merged | length) == 0 and (.closed | length) > 0
      then {code: "closed-pr", reason: "\(prlabel($r; .closed[0])) was closed without merging"}
      elif ([.open[] | select(review_of($r; .) == "invalid")] | length) > 0
      then {code: "record-invalid", reason: "the jsw/review status on \(prlabel($r; .open[0])) isn't one this machine posted"}
      else null end;

  # unit($k; $kind; $done; $summary) — the layer-1 answer for key $k, before blocked (layer 2 adds it).
  # With members, the set is every member that takes part plus the root when it does (its own commits get their own
  # PR, which merges last: item 168). The member PRs merge first, then the lander moves the workspace's pointers
  # straight onto the root's base (landing), then the root's PR merges (merging) — one merge decision for the set.
  def unit($k; $kind; $done; $summary):
    [$F.repos[] | select(.ok) | view(.; $k)] as $V
    | ($V | map(select(.r.role == "member" and .part))) as $mparts
    | ([$V[] | select(.r.role == "root")] | first) as $RV
    | (if ($mparts | length) > 0 then $mparts + (if ($RV != null and $RV.part) then [$RV] else [] end)
       else [$V[] | select(.r.role == "root")] end) as $P
    | ([$V[] | select(.has_branch) | .branch.name] | first) as $branch
    | ([$V[] | vunknown | select(. != null)] | first) as $unk
    | ([$V[] | vstop | select(. != null)] | first) as $stop
    | ([$P[] | select(.eff.state == "OPEN")]) as $open
    | ([$P[] | select(.eff.state == "MERGED")]) as $merged
    | ([$P[] | select(.eff == null and .part)]) as $bare
    | ([$P[] | .eff | select(. != null)] | length) as $withpr
    | ([$mparts[] | select(.eff.state == "MERGED")]) as $mmerged
    # landed: every merged member PR's merge commit is in the pointer the root's base records (collect's .landed)
    | ([$mmerged[] | .eff.landed] | all(. == "yes")) as $landed
    # staged: the lander has put them on the root's branch, the head of the landing PR that merges last
    | ([$mmerged[] | .eff.staged // "no"] | all(. == "yes")) as $staged
    | ([$mmerged[] | select(.eff.landed != "yes")
        | {repo: .r.repo, slug: .r.slug, sha: .eff.merge_oid, pr: prlabel(.r; .eff), base: .eff.base}]) as $moves
    | ([$open[] | select(.r.role == "root") | prlabel(.r; .eff)]) as $rootopen
    | (if ($rootopen | length) > 0 then ", then merge \($rootopen[0]) last" else "" end) as $rootlast
    # Two landing PRs moved one pointer (P16): the other merged first, so this one's branch now conflicts with its
    # base by that pointer alone. GitHub can't merge it; the lander re-lands it (the base merged in).
    | (($rootopen | length) > 0 and (($RV.branch.merge.result // "") == "gitlink")) as $reland
    | ([$V[] | select(.has_branch and (.eff.state // "") != "MERGED") | .branch
        | (if $kind == "refresh" then .vs_dev else .merge end) // {} ]) as $merges
    | ([$V[] | select(.has_branch and (.eff.state // "") != "MERGED")
        | {l: rlabel(.r), m: ((if $kind == "refresh" then .branch.vs_dev else .branch.merge end) // {})}
        | select(.m.result == "conflict") | "\(.l): \(.m.files)"]) as $conflicts
    # the layer-1 state proper
    | (if $withpr == 0 and ($branch == null) then
         {state: "ready", action: "cut", who: "script", reason: "nothing in its way: cut its branch"}
       elif $withpr == 0 then
         {state: "in-progress", action: "execute", who: "model", reason: "\($branch), no PR yet"}
       # The root's own PR merged before its members' pointers landed: no landing PR is left to carry them, and nothing
       # may reach the base without one (its checks gate the pair). The user decides (JSW-88 review).
       elif ($mparts | length) > 0 and ($mmerged | length) == ($mparts | length) and ($landed | not)
            and ($rootopen | length) == 0 and (($RV.eff.state // "") == "MERGED") then
         {state: "stopped", code: "half-merged",
          reason: "\(prlabel($RV.r; $RV.eff)) merged before its members' pointers landed: no landing PR is left to carry them; the user decides: land them through a new landing PR (a branch off the base with each pointer at its PR's merge commit), so its checks run before they reach the base"}
       # Every member PR merged, a pointer not on the landing PR's branch (nor on the base) yet: the lander's turn.
       elif ($mparts | length) > 0 and ($mmerged | length) == ($mparts | length)
            and ((($landed | not) and (($staged | not) or ($rootopen | length) == 0)) or $reland) then
         {state: "landing", action: "land", who: "script",
          reason: ("every member PR merged (\($mparts | map(rlabel(.r)) | andjoin)): "
                   + (if $reland and $staged then "another landing moved a pointer of \($rootopen[0]) on its base: the lander re-lands it (repos.sh land \($k))"
                      elif $staged then "the pointers are on the root's branch, its landing PR to open (repos.sh land \($k))"
                      else "the workspace's pointers to land (repos.sh land \($k))\($rootlast)" end))}
       elif ($bare | length) > 0 then
         {state: "stopped", code: "commits-no-pr",
          reason: "\($bare | map(rlabel(.r)) | andjoin) has commits and no PR, while \(([$P[] | select(.eff != null) | prlabel(.r; .eff)]) | andjoin) has one: open the missing PR (repos.sh open-prs)"}
       elif ($merged | length) == ($P | length) and $landed then
         {state: "merged", reason: "merged, and reachable from origin/\($P[0].exp)"}
       elif ($merged | length) > 0 then
         (if ([$open[] | review_of(.r; .eff)] | index("failure")) then
            {state: "in-progress", action: "execute", who: "model",
             reason: "\($merged | map(prlabel(.r; .eff)) | andjoin) merged; changes requested on \([$open[] | select(review_of(.r; .eff) == "failure") | prlabel(.r; .eff)] | andjoin): the executor's turn"}
          elif ([$open[] | review_of(.r; .eff)] | all(. == "success")) then
            # The CI a gate waits for (D13): on the landing PR, the workspace's own checks of the pair it records.
            ([$open[] | select(.eff.ci == "red") | prlabel(.r; .eff)]) as $red
            | ([$open[] | select(.eff.ci == "pending") | prlabel(.r; .eff)]) as $pend
            | {state: "merging", action: (if ($red | length) > 0 then "execute" else "merge" end),
               who: (if ($red | length) > 0 then "model" else "user" end),
               reason: ((if ($mparts | length) > 0 and ($mmerged | length) == ($mparts | length)
                         then "\($mmerged | map(prlabel(.r; .eff)) | andjoin) merged, their pointers on \($rootopen[0]): merge it last"
                         else "\($merged | map(prlabel(.r; .eff)) | andjoin) merged: merge \([$open[] | select(.r.role == "member") | prlabel(.r; .eff)] | andjoin)"
                              + (if $MEMBERS and ($mparts | length) > 0 then ", then land" else "" end) + $rootlast end)
                        + (if ($red | length) > 0 then "; CI is red on \($red | andjoin): fix it first"
                           elif ($pend | length) > 0 then "; CI pending on \($pend | andjoin): merge once it's green" else "" end))}
          else
            {state: "stopped", code: "half-merged",
             reason: "\($merged | map(prlabel(.r; .eff)) | andjoin) merged, \([$open[] | select(review_of(.r; .eff) != "success") | prlabel(.r; .eff)] | andjoin) open and its head moved since the approval"}
          end)
       else
         ([$open[] | review_of(.r; .eff)]) as $rv
         | if ($rv | index("failure")) then
             {state: "in-progress", action: "execute", who: "model",
              reason: "changes requested on \([$open[] | select(review_of(.r; .eff) == "failure") | prlabel(.r; .eff)] | andjoin): the executor's turn"}
           elif ($rv | all(. == "success")) then
             ([$open[] | select(.eff.ci == "red") | prlabel(.r; .eff)]) as $red
             | ([$open[] | select(.eff.ci == "pending") | prlabel(.r; .eff)]) as $pend
             | if ($red | length) > 0 then
                 {state: "in-progress", action: "execute", who: "model", reason: "approved, but CI is red on \($red | andjoin): fix it"}
               else
                 {state: "approved", action: "merge", who: "user",
                  reason: ("a jsw/review success covers every head: merge "
                           + (if $MEMBERS and ($mparts | length) > 0
                              then "\([$open[] | select(.r.role == "member") | prlabel(.r; .eff)] | andjoin), then land\($rootlast)"
                              else "\($open | map(prlabel(.r; .eff)) | andjoin)" end)
                           + (if ($pend | length) > 0 then "; CI pending on \($pend | andjoin): merge once it's green" else "" end))}
               end
           else
             {state: "in-review", action: "review", who: "model",
              reason: "\($open | map(prlabel(.r; .eff)) | andjoin) open, no jsw/review success on \(if ($open | length) == 1 then "its head" else "their heads" end)"}
           end
       end) as $l1
    | ($l1 + {action: ($l1.action // "-"), who: ($l1.who // "-"), code: ($l1.code // "-")}) as $l1
    # behind: the base has commits the branch lacks (in any repo whose PR hasn't merged); - with no branch, or once merged
    | (if $branch == null or $l1.state == "merged" then "-"
       elif ([$V[] | select(.has_branch and (.eff.state // "") != "MERGED") | .branch.merge.result // ""]
             | map(select(. == "behind" or . == "conflict" or . == "gitlink")) | length) > 0
       then "yes" else "no" end) as $behind
    # precedence: unknown > stopped > (blocked: layer 2) > conflict > layer 1
    # D12's done-not-merged is Done in Jira with nothing of the set merged and nothing open (a feature given up on).
    # Once a PR of the set has merged, Done is early, not a stop (JSW-99: a merge automation moved it while the
    # pointers waited for the lander): the layer-1 state stands, and its reason says so.
    | (if $GLOBAL_UNKNOWN != null then {state: "unknown", action: "retry", who: "-", code: "-", reason: $GLOBAL_UNKNOWN}
       elif $unk != null then {state: "unknown", action: "retry", who: "-", code: "-", reason: $unk}
       elif $stop != null then {state: "stopped", action: "decide", who: "user", code: $stop.code, reason: $stop.reason}
       elif $l1.state == "stopped" then $l1 + {action: "decide", who: "user"}
       elif $done and $l1.state != "merged" and ($open | length) == 0 and ($merged | length) == 0 then
         {state: "stopped", action: "decide", who: "user", code: "done-not-merged",
          reason: "Done in Jira, nothing merged: take it out of the story, or reopen it"}
       elif ($conflicts | length) > 0 and ($l1.state == "in-progress" or $l1.state == "in-review" or $l1.state == "approved") then
         {state: "conflict", action: "resolve", who: "model", code: "-", from: $l1.state,
          reason: (if $kind == "refresh" then "\($summary) conflicts in \($conflicts | join("; "))"
                   else "refreshing from \($P[0].exp) conflicts in \($conflicts | join("; "))" end)}
       else $l1 end)
    | (if $done and ($merged | length) > 0 and .state != "merged" and .state != "unknown"
       then .reason += " (Jira moved it to Done before the landing)" else . end) as $s
    | {key: $k, state: $s.state, action: $s.action, who: $s.who, code: ($s.code // "-"), from: ($s.from // "-"),
       reason: $s.reason, branch: $branch, done: $done,
       # what the lander moves (machine/land.sh), onto the root's branch the member PRs merged into
       moves: $moves, land_base: (if ($mmerged | length) > 0 then $mmerged[0].eff.base else null end),
       behind: (if ($s.state == "unknown" or $s.state == "landing" or $s.state == "merged") then "-" else $behind end),
       merged_labels: [$merged[] | prlabel(.r; .eff)],
       rows: [$F.repos[] as $r
              | if ($r.ok | not) then {repo: $r.repo, slug: $r.slug, pr: "-", state: "error", base: "-", head: "-", review: "-", ci: "-"}
                else view($r; $k) as $v | $v.eff as $e
                | if $e == null then {repo: $r.repo, slug: $r.slug, pr: "-", state: "none", base: "-", head: "-", review: "-", ci: "-"}
                  else {repo: $r.repo, slug: $r.slug, pr: ($e.number | tostring), state: $e.state, base: $e.base,
                        head: ($e.head_oid | short), review: review_of($r; $e),
                        ci: (if $e.state == "OPEN" and $r.ci_declared then ($e.ci // "-" | if startswith("unknown") then "-" else . end) else "-" end)}
                  end end]};

# --- layer 2: the story ----------------------------------------------------------------------------------
  def topo($keys; $edges):
    {left: $keys, out: []}
    | until((.left | length) == 0;
        . as $s
        | ([$s.left[] | . as $k | select([$edges[] | select(.[1] == $k and (.[0] as $b | $s.left | index($b)) != null)] | length == 0)]
           | sort_by(num)) as $free
        | if ($free | length) == 0 then .out += [.left | sort_by(num) | .[] | {key: ., cycle: true}] | .left = []
          else .out += [{key: $free[0], cycle: false}] | .left -= [$free[0]] end)
    | .out;

  def story_answer($S):
    ($I[$S] // {key: $S, summary: "", done: false, blocked_by: []}) as $si
    | [$F.jira.issues[] | select(.subtask and .parent == $S)] as $feats
    | ($feats | map(.key)) as $fkeys
    | [$feats[] as $f | $f.blocked_by[] | select(. as $b | $fkeys | index($b)) | [., $f.key]] as $edges
    | topo($fkeys; $edges) as $order
    # each feature: layer 1 into the story's branch, then blocked (whether or not its branch exists)
    | [ $order[] as $o | $I[$o.key] as $f
        | unit($f.key; ($f | kindof); $f.done; $f.summary) + {kind: ($f | kindof), cycle: $o.cycle, summary: $f.summary} ] as $base
    | ($base | map({(.key): .state}) | add // {}) as $st
    | [ $base[] | . as $u | $I[$u.key] as $f
        | ([$f.blocked_by[] | select(. as $b | $fkeys | index($b)) | select($st[.] != "merged")]) as $inner
        | ([$f.blocked_by[] | select(. as $b | ($fkeys | index($b)) == null)]) as $outer
        | (if $SB == null then [$S] else [] end) as $nob
        | ($inner + $outer + $nob) as $by
        | if ($u.state == "unknown" or $u.state == "stopped" or $u.state == "merged" or ($by | length) == 0) then
            $u + {by: [], outer: []}
          else
            $u + {state: "blocked", action: "-", who: "-", code: "-", from: "-", by: $by, outer: $outer,
                  reason: (if ($outer | length) > 0 then "depends on \($outer | andjoin), which \(if ($outer | length) == 1 then "is" else "are" end) not in the story: remove the link in Jira"
                           elif ($nob | length) > 0 then "the story \($S) has no branch yet: repos.sh advance \($S) cuts it"
                           else "waits for \($inner | andjoin)" + (if $u.cycle then " (a cycle: remove one of its links)" else "" end) end)}
          end
        | if .state == "ready" then .reason = "every feature it depends on has merged" else . end
        | if .state == "merged" then .reason = "merged into \($SB // "the story's branch") (\(.merged_labels | join(", ")))" else . end ] as $features
    | ([$features[] | select(.state == "merged")] | length) as $m
    | ($features | length) as $n
    | [$F.repos[] | select(.ok and .story_branch != null)
       | . as $r | ([.branches[] | select(.key == $S)] | first) as $b
       | select($r.role == "root" or (($b.ahead // 0) > 0))] as $qrepos
    | ([$qrepos[] | qa_of(.)]) as $qa
    | ([$features[] | select(.kind == "fixes") | .summary | capture("^Fixes: round (?<n>[0-9]+)") | .n | tonumber] | max // 0) as $fixn
    | ([$qrepos[] | qa_round(.)] | max // 0) as $qround
    | (if $qround > $fixn then $qround else $fixn end) as $round
    | ([$F.comments.items[] | select(.first | test("^Finding dismissed: [0-9]+")) | .first | capture("^Finding dismissed: (?<id>[0-9]+)") | .id]) as $dismissed
    | [$F.comments.items[] | select((.first | startswith("Finding: ")) and (.id as $i | $dismissed | index($i)) == null)] as $findings
    | unit($S; "story"; $si.done; $si.summary) as $own
    # A lander commit is no foreign commit (invariant 2): collect read its shape (only member pointers moved forward,
    # a key in its subject), and each pointer is the merge commit of that key's PR (lander_moves_ok).
    | ([$F.repos[] | select(.ok) | .foreign[]? | (if type == "string" then {sha: .} else . end)
        | select(lander_moves_ok($F; .) | not) | .sha]) as $foreign
    # The story's branch against development, in each repo whose story PR hasn't merged: one that has is "behind"
    # development by that very merge (JSW-88 review, finding 3: a story with members read refresh, and never landed).
    | ([$F.repos[] | select(.ok and .story_branch != null)
        | select([.prs[] | select(.key == $S and .state == "MERGED" and (.cross | not))] | length == 0)
        | [.branches[] | select(.key == $S) | .merge.result // ""][]]) as $vsdev
    # layer 2, until the QA gate is passed
    | (if $GLOBAL_UNKNOWN != null then {state: "unknown", action: "retry", who: "-", code: "-", reason: $GLOBAL_UNKNOWN}
       elif ([$features[] | select(.state == "unknown")] | length) > 0 then
         {state: "unknown", action: "retry", who: "-", code: "-", reason: ([$features[] | select(.state == "unknown") | "\(.key): \(.reason)"] | first)}
       elif $own.state == "unknown" then $own + {gate: "passed"}
       elif $SB == null then {state: "planned", action: "cut", who: "script", code: "-", reason: "no story branch yet: repos.sh advance \($S) cuts it from \($F.config.base)"}
       elif ($foreign | length) > 0 then
         {state: "stopped", action: "decide", who: "user", code: "foreign-commit",
          reason: "\($foreign[0] | short) on \($SB) is no feature's merge, lander commit or verified refresh"}
       elif $own.state == "merged" then $own + {gate: "passed"}
       elif $si.done and ($own.merged_labels | length) == 0 and ([$own.rows[] | select(.state == "OPEN")] | length) == 0 then
         {state: "stopped", action: "-", who: "-", code: "done-not-merged", reason: "closed without landing: Done in Jira, no PR open, none merged"}
       elif $n == 0 then {state: "collecting", action: "-", who: "-", code: "-", reason: "no features yet"}
       elif $m < $n then {state: "collecting", action: "-", who: "-", code: "-", reason: "\($m) of \($n) features merged: repos.sh story \($S) lists them"}
       elif ($vsdev | map(select(. == "behind" or . == "conflict" or . == "gitlink")) | length) > 0 then
         {state: "refresh", action: "refresh", who: "script", code: "-",
          reason: "every feature merged; \($F.config.base) moved since: refresh the story from it before QA (R4)"}
       elif ($qa | index("invalid")) then
         {state: "stopped", action: "decide", who: "user", code: "record-invalid", reason: "the jsw/qa status on \($SB) isn't one this machine posted"}
       elif $F.config.qa == "off" then $own + {gate: "passed"}
       elif ($qa | length) > 0 and ($qa | all(. == "success")) then $own + {gate: "passed"}
       elif ($qa | index("error")) then
         {state: "stopped", action: "decide", who: "user", code: "qa-incomplete", reason: "QA round \($round) couldn't run every plan: decide"}
       elif ($qa | index("failure")) and $F.config.qa == "reported" then $own + {gate: "passed"}
       elif ($qa | index("failure")) and $round >= $F.config.rounds then
         {state: "stopped", action: "decide", who: "user", code: "qa-rounds", reason: "QA failed \($round) rounds (JST_STORY_QA_ROUNDS=\($F.config.rounds)): decide"}
       elif ($qa | index("failure")) then
         {state: "failed", action: "confirm-fixes", who: "user", code: "-",
          reason: "QA round \($round) failed: confirm a fixes feature, or dismiss findings"}
       # Until the QA record (3d): a story whose own PRs are already open has passed its gate the old way.
       elif ([$own.rows[] | select(.state == "OPEN" or .state == "MERGED")] | length) > 0 then $own + {gate: "passed"}
       elif $F.worktrees[$SB] != null then
         {state: "qa", action: "qa", who: "model", code: "-", reason: "QA every feature's plan and the open findings in \($F.worktrees[$SB])"}
       else
         {state: "qa", action: "cut", who: "script", code: "-", reason: "every feature merged and the story is current: cut its worktree for QA"}
       end) as $l2
    # after the gate: the story's own branch, by layer 1, said as a story's
    | (if ($l2.gate // "") == "passed" then
         (if $l2.state == "in-progress" and $l2.action == "execute" and ($own.merged_labels | length) == 0
             and ([$own.rows[] | select(.state == "OPEN")] | length) == 0 then
            $l2 + {action: "review", who: "model", reason: "past its QA gate: open the story's PRs into \($F.config.base) and review the whole"}
          elif $l2.state == "approved" then
            $l2 + {reason: "QA passed and a jsw/review success covers the story's heads: land it into \($F.config.base) (user.sh land)"}
          else $l2 end)
       else $l2 + {from: "-", branch: $SB, behind: (if $SB == null then "-" elif ($vsdev | map(select(. == "behind" or . == "conflict" or . == "gitlink")) | length) > 0 then "yes" else "no" end), rows: $own.rows} end) as $story
    | {story: $S, branch: $SB, layer: (if ($l2.gate // "") == "passed" then 1 else 2 end),
       moves: ($own.moves // []), land_base: ($own.land_base // null),
       state: $story.state, action: ($story.action // "-"), who: ($story.who // "-"), code: ($story.code // "-"),
       from: ($story.from // "-"), reason: $story.reason, behind: ($story.behind // "-"), rows: $story.rows,
       done: $si.done, qa: $F.config.qa, round: $round, rounds: $F.config.rounds,
       findings: [$findings[] | {id, first}],
       waiting: [$features[] | if .code == "done-not-merged" then "\(.key) Done in Jira, nothing merged"
                               elif .code == "closed-pr" then "\(.key) its PR was closed without merging"
                               elif (.outer | length) > 0 then "\(.key) depends on \(.outer | andjoin), which \(if (.outer | length) == 1 then "is" else "are" end) not in the story"
                               else empty end],
       features: $features};

# --- the answer ------------------------------------------------------------------------------------------
  (if $F.kind == "story" then
     story_answer($F.key) as $a
     | {key: $F.key, kind: "story", story: "-", branch: ($a.branch // "-"), base: $F.config.base,
        moves: (if $a.layer == 1 then $a.moves else [] end), land_base: (if $a.layer == 1 then $a.land_base else null end),
        state: $a.state, action: $a.action, who: $a.who, code: $a.code, from: $a.from, refresh: "at-gates",
        behind: $a.behind, blocked_by: "-", reason: $a.reason, rows: $a.rows,
        notice: (if $a.state == "merged" and ($a.done | not) then "ready-for-done" else "-" end), story_read: $a}
   elif $F.kind == "feature" then
     story_answer($F.story) as $a
     | ([$a.features[] | select(.key == $F.key)] | first) as $u
     | if $u == null then {key: $F.key, kind: "feature", refused: "\($F.key) isn't a sub-task of \($F.story) in Jira"}
       else
         # eager refresh (§6): a feature behind its story's branch is refreshed before its review and merge
         (if ($u.state == "in-review" or $u.state == "approved") and $u.behind == "yes" then
            $u + {action: "refresh", who: "script", reason: "\($u.reason); behind \($SB): refresh it first"}
          else $u end) as $u
         | {key: $F.key, kind: "feature", story: $F.story, branch: ($u.branch // "-"), base: ($SB // "-"),
            state: $u.state, action: $u.action, who: $u.who, code: $u.code, from: $u.from, refresh: "eager",
            behind: $u.behind, blocked_by: (if ($u.by | length) > 0 then ($u.by | join(",")) else "-" end),
            reason: (if $u.state == "blocked" and ($u.outer | length) == 0 and $SB != null
                     then "\($u.reason) to merge into the story branch"
                     elif $u.state == "ready" then "\($u.reason): cut it from the story branch" else $u.reason end),
            rows: $u.rows, notice: (if $u.state == "merged" and ($u.done | not) then "ready-for-done" else "-" end),
            moves: $u.moves, land_base: $u.land_base, story_read: $a}
       end
   elif $F.kind == "-" then
     {key: $F.key, kind: "-", story: "-", branch: "-", base: $F.config.base, state: "unknown", action: "retry", who: "-",
      code: "-", from: "-", refresh: "-", behind: "-", blocked_by: "-", reason: $F.jira.reason, notice: "-",
      rows: [$F.repos[] | {repo, slug, pr: "-", state: (if .ok then "none" else "error" end), base: "-", head: "-", review: "-", ci: "-"}]}
   else
     unit($F.key; "single"; ($I[$F.key].done // false); ($I[$F.key].summary // "")) as $u
     | ($u + (if $u.state == "ready" then {reason: "no branch yet: cut it (the assigner, or by hand: jira-api-reference.md §12)"} else {} end)) as $u
     | {key: $F.key, kind: "single", story: "-", branch: ($u.branch // "-"),
        base: (([$F.repos[] | select(.role == "root") | .base] | first) // $F.config.base),
        state: $u.state, action: $u.action, who: $u.who, code: $u.code, from: $u.from, refresh: "at-gates",
        behind: $u.behind, blocked_by: "-",
        reason: (if $u.state == "merged" and ($u.done | not) then "\($u.reason): ready for Done" else $u.reason end),
        rows: $u.rows, notice: (if $u.state == "merged" and ($u.done | not) then "ready-for-done" else "-" end),
        moves: $u.moves, land_base: $u.land_base}
   end) as $A
  | ($A + {exit: (if $A.refused then 1 elif $A.state == "unknown" then 4 elif $A.state == "stopped" then 5
                  elif $A.state == "blocked" then 3 else 0 end)}) as $A
  | ($A | if .kind == "story" and .notice == "ready-for-done" then .reason = "\(.reason): ready for Done" else . end) as $A
  | if $view == "decision" then $A
    elif $A.refused then "error=\($A.refused)\nexit=1"
    elif $view == "next" then
      ([ "key=\($A.key)", "kind=\($A.kind)", "story=\($A.story)", "branch=\($A.branch)", "base=\($A.base)",
         "state=\($A.state)", "action=\($A.action)", "who=\($A.who)", "code=\($A.code)", "from=\($A.from)",
         "refresh=\($A.refresh)", "behind=\($A.behind)", "blocked_by=\($A.blocked_by)", "notice=\($A.notice)",
         "reason=\($A.reason)", "repo\tslug\tpr\tstate\tbase\thead\treview\tci" ]
       + [$A.rows[] | [.repo, .slug, .pr, .state, .base, .head, .review, .ci] | join("\t")]
       + ["exit=\($A.exit)"]) | join("\n")
    else   # story
      if $A.kind != "story" or ($A.story_read.features | length) == 0 then
        "error=\($A.key) is not a Story with sub-tasks: repos.sh next \($A.key) reads it\nexit=1"
      else
        $A.story_read as $s
        | ([ "story=\($s.story)", "branch=\($s.branch // "-")", "state=\($A.state)", "action=\($A.action)", "who=\($A.who)",
             "code=\($A.code)", "qa=\($s.qa)", "round=\($s.round)", "rounds=\($s.rounds)", "findings=\($s.findings | length)" ]
           + [$s.waiting[] | "waiting=\(.)"]
           + [$s.findings[] | "finding=\(.id) \(.first)"]
           + ["key\tkind\tstate\taction\twho\tcode\tby\treason"]
           + [$s.features[] | [.key, .kind, .state, .action, .who, .code,
                               (if (.by | length) > 0 then (.by | join(",")) else "-" end), .reason] | join("\t")]
           + ["exit=\(if $A.state == "unknown" then 4 else 0 end)"]) | join("\n")
      end
    end
