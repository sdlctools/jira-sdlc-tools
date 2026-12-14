# machine/eval.jq — the generic evaluator: ordered rule lists over named facts → an outcome (JSW-103, idea 24).
# A jq module (`include "eval"`), read by machine/answer.jq. It knows the declaration's format and nothing else: no
# word of what the facts are about.
# contract: machine-rules (contracts/machine-rules.txt): the declaration's format, read here.
#
# A declaration (machine/rules/*.json): {id, states, actions, lists, annotations, result}.
#   list        {id, rules, each?, combine?}: its rules in order, the first whose condition holds wins. With
#               `each: <name>` the list is evaluated once per item of the scope's items.<name>, each with the item's
#               own facts; `combine: "first"` makes the first item's outcome the list's, `"all"` keeps every item's.
#               A list where no rule holds has no outcome (null).
#   rule        {id, when, target | use, action?, who?, code?, from?, reason?, append?, notice?}
#               target: the state it decides; use: another list's outcome, taken whole (the rule's own fields
#               override it). reason and append name a text of the scope (append adds to the outcome's reason).
#               code and from: a literal, or "$name" (a param of the scope) or "$list.field" (another list's).
#   condition   true | false | "<fact>" | {all: [c…]} | {any: [c…]} | {not: c} | {layer: <list>, is: <state>}
#               | {layer: <list>, action: <action>} | {layer: <list>, via: <list>}
#   annotation  {id, when, unless_state, append}: appended to the result's reason when it holds.
#
# Three-valued (Kleene): a fact is true, false or null (unknown: the read it depends on was incomplete). all, any and
# not follow Kleene's tables. A rule whose condition is unknown stops its list with state unknown: it might have held.
#
# A scope: {facts, text, params, layers?, items?: {<name>: [scope…]}}. layers are outcomes given from outside (another
# declaration's, evaluated first). An outcome: {state, action, who, code, from, reason, notice, via, unknown_rule,
# path}; path is the rules that made it, through each `use` ("<declaration>/<list>/<rule>").
#
#   evaluate($decl; $scope) → {result: <the result list's outcome, annotated>, lists: {id: outcome}, items: {<name>:
#                              [{<list id>: outcome}…]}}

def kleene_all: if any(. == false) then false elif any(. == null) then null else true end;
def kleene_any: if any(. == true) then true elif any(. == null) then null else false end;
def kleene_not: if . == null then null else (. | not) end;

def cond($c; $facts; $layers):
  if ($c | type) == "boolean" then $c
  elif ($c | type) == "string" then
    (if ($facts | has($c)) then $facts[$c] else error("unknown fact: \($c)") end)
  elif ($c | has("all")) then [$c.all[] as $x | cond($x; $facts; $layers)] | kleene_all
  elif ($c | has("any")) then [$c.any[] as $x | cond($x; $facts; $layers)] | kleene_any
  elif ($c | has("not")) then cond($c.not; $facts; $layers) | kleene_not
  elif ($c | has("layer")) then
    (if ($layers | has($c.layer)) then $layers[$c.layer] else error("list \($c.layer) not evaluated yet") end) as $l
    | if $l == null then false
      elif $l.state == "unknown" and $l.unknown_rule != null then (if $c.is == "unknown" then true else null end)
      elif ($c | has("is")) then $l.state == $c.is
      elif ($c | has("action")) then $l.action == $c.action
      else $l.via == $c.via end
  else error("bad condition: \($c)") end;

# the unknown facts a condition reads, for the reason when a rule can't be decided
def unknowns($c; $facts):
  if ($c | type) == "string" then (if $facts[$c] == null then [$c] else [] end)
  elif ($c | type) == "object" and ($c | has("layer")) then ["\($c.layer)"]
  elif ($c | type) == "object" then [($c.all // $c.any // [$c.not // empty])[] as $x | unknowns($x; $facts)[]]
  else [] end;

def value($v; $scope; $layers):
  if ($v | type) == "string" and ($v | startswith("$")) then
    ($v | ltrimstr("$") | split(".")) as $p
    | if ($p | length) == 2 then $layers[$p[0]][$p[1]] else $scope.params[$p[0]] end
  else $v end;

def outcome($decl; $list; $r; $scope; $layers):
  "\($decl.id)/\($list.id)/\($r.id)" as $at
  | (if $r.use then
       ($layers[$r.use] // error("\($at): list \($r.use) has no outcome")) as $u
       | $u + {via: $r.use, path: ([$at] + ($u.path // []))}
     else
       {state: $r.target, action: "-", who: "-", code: "-", from: "-", reason: "", notice: "-", via: null,
        unknown_rule: null, path: [$at]}
     end)
  | if $r.action then .action = $r.action else . end
  | if $r.who then .who = $r.who else . end
  | if $r.code then .code = value($r.code; $scope; $layers) else . end
  | if $r.from then .from = value($r.from; $scope; $layers) else . end
  | if $r.notice then .notice = $r.notice else . end
  | if $r.reason then .reason = ($scope.text[$r.reason] // error("\($at): no text \($r.reason)")) else . end
  | if $r.append then .reason += ($scope.text[$r.append] // error("\($at): no text \($r.append)")) else . end;

# one list over one scope → its outcome, or null when no rule holds
def run_list($decl; $list; $scope; $layers):
  reduce $list.rules[] as $r ({done: false, out: null};
    if .done then .
    else cond($r.when; $scope.facts; $layers) as $v
      | if $v == true then {done: true, out: outcome($decl; $list; $r; $scope; $layers)}
        elif $v == null then
          {done: true, out: {state: "unknown", action: "retry", who: "-", code: "-", from: "-", notice: "-", via: null,
                             unknown_rule: $r.id, path: ["\($decl.id)/\($list.id)/\($r.id)"],
                             reason: "can't tell whether \($r.id) holds: \(unknowns($r.when; $scope.facts) | join(", ")) unknown"}}
        else . end
    end) | .out;

def evaluate($decl; $scope):
  reduce $decl.lists[] as $l ({lists: ($scope.layers // {}), items: {}};
    if $l.each then
      . as $acc
      | [range(0; ($scope.items[$l.each] // []) | length) as $i
         | $scope.items[$l.each][$i] as $it
         | run_list($decl; $l; $it; $acc.lists + ($it.layers // {}) + ($acc.items[$l.each][$i] // {}))] as $outs
      | .items[$l.each] = [range(0; $outs | length) as $i | (.items[$l.each][$i] // {}) + {($l.id): $outs[$i]}]
      | .lists[$l.id] = (if $l.combine == "first" then ([$outs[] | select(. != null)] | first) else null end)
    else .lists[$l.id] = run_list($decl; $l; $scope; .lists) end)
  | . as $acc
  | ($acc.lists[$decl.result] // error("\($decl.id): no rule of \($decl.result) holds")) as $d
  | {result: (reduce ($decl.annotations // [])[] as $a ($d;
                .state as $s
                | if cond($a.when; $scope.facts; $acc.lists) == true and ((($a.unless_state // []) | index($s)) == null)
                  then .reason += $scope.text[$a.append] else . end)),
     lists: $acc.lists, items: $acc.items};
