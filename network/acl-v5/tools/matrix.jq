# matrix.jq — the desk and a pure server against the 45 reviewed endpoints.
#   jq -n --slurpfile p POLICY.json --slurpfile n nodes.json \
#         --slurpfile e tools/endpoints-45.json -f tools/matrix.jq
# Also prints the counter-check: kuaray (tag:server, no tag:monitoring) on
# kavure's 23 catalogue ports. "A" = accept, "." = drop.

def portok($entry; $proto; $port):
  ($entry | split(":")) as $e | ($e[0]) as $p | ($e[1]) as $r
  | if $p != $proto then false
    elif $r == "*" then true
    elif ($r | test("-")) then (($r | split("-") | map(tonumber)) as $rg | $port >= $rg[0] and $port <= $rg[1])
    else ($r | tonumber) == $port end;

def sel_ips($sel; $policy; $nodes):
  if ($sel | startswith("tag:")) then [$nodes[] | select(.tags | index($sel)) | .ip]
  elif $sel == "autogroup:member" or $sel == "autogroup:self" or $sel == "autogroup:admin"
    then [$nodes[] | select((.tags | length) == 0) | .ip]
  elif $sel == "autogroup:tagged" then [$nodes[] | select((.tags | length) > 0) | .ip]
  elif ($policy.hosts[$sel] // null) != null then [$policy.hosts[$sel]]
  elif ($sel | test("@")) then [$nodes[] | select((.tags | length) == 0) | .ip]
  else [$sel] end;

def ipmatch($cand; $c):
  if ($c | test("/")) then ($c | sub("/.*$"; "") | split(".") | .[0:3] | join(".")) as $net
    | ($cand | split(".") | .[0:3] | join(".")) == $net
  else $cand == $c end;

def allowed($policy; $nodes; $src; $dstip; $proto; $port):
  any($policy.grants[];
    ([.src[] | sel_ips(.; $policy; $nodes)] | add // []) as $gs
    | ([.dst[] | sel_ips(.; $policy; $nodes)] | add // []) as $gd
    | (any($gs[]; ipmatch(sel_ips($src; $policy; $nodes)[0]; .)))
      and (any($gd[]; ipmatch($dstip; .)))
      and (any((.ip // [])[]; portok(.; $proto; $port))));

$p[0] as $policy | $n[0] as $nodes | $e[0] as $eps
| "psicopompo -> the 45 reviewed endpoints",
  ([ $eps | to_entries[] | .key as $host | .value[] | "\($host):\(.)"
     | . as $d
     | ($d | split(":")) as $hp
     | "\($d)\t\(if allowed($policy; $nodes; "psicopompo"; ($policy.hosts[$hp[0]] // (first($nodes[] | select(.name == $hp[0]) | .ip))); "tcp"; ($hp[1]|tonumber)) then "A" else "." end)" ]
   | . as $rows
   | ($rows | map(select(endswith("A"))) | length) as $a
   | ($rows | join("\n")) + "\nACCEPT \($a)/45"),
  "",
  "counter-check: kuaray -> kavure's 23 catalogue ports",
  ([ $eps.kavure[] | "kavure:\(.)" | . as $d | ($d|split(":")) as $hp
     | "\($d)\t\(if allowed($policy; $nodes; "kuaray"; ($policy.hosts["kavure"]); "tcp"; ($hp[1]|tonumber)) then "A" else "." end)" ]
   | . as $rows | "\(( $rows | map(select(endswith("A"))) | length ))/23")
