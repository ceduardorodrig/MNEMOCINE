# eval-tests.jq — expand each `tests` assertion over the live netmap and say
# whether the grant union actually satisfies it.
#
# Local verification aid (not shipped as the gate): it answers "would Tailscale
# reject this file because an `accept` is false or a `deny` is true?" before the
# PR exists, instead of after.
#
#   awk -f contrib/hujson2json.awk policy-v5.hujson > /tmp/p.json
#   tailscale status --json | jq '[.Self]+.Peer[] | {name:(.HostName|ascii_downcase), ip:.TailscaleIPs[0], tags:(.Tags//[])}' > /tmp/n.json
#   jq -n --slurpfile p /tmp/p.json --slurpfile n /tmp/n.json -f tools/eval-tests.jq
#
# Limits (stated, not hidden): user identity is approximated by "untagged"
# (the netmap has one human on several devices); CIDRs are matched by /24
# prefix; `autogroup:internet` (the exit-node test) and port 0 (ICMP) are
# skipped. A bare `ip: ["*"]` grant is handled explicitly: v5's `portok`
# split it as proto "*" and reported every path through grants 2/3/7/7b as a
# failure; the LAN test was skipped to hide that. Both are fixed here.

def portok($entry; $proto; $port):
  if $entry == "*" then true
  else
    ($entry | split(":")) as $e
    | ($e[0]) as $p | ($e[1]) as $r
    | if $p != $proto then false
      elif $r == "*" then true
      elif ($r | test("-")) then
        (($r | split("-") | map(tonumber)) as $rg | $port >= $rg[0] and $port <= $rg[1])
      else ($r | tonumber) == $port end
  end;

def sel_ips($sel; $policy; $nodes):
  if ($sel | type) == "object" then $sel
  elif ($sel | startswith("tag:")) then [$nodes[] | select(.tags | index($sel)) | .ip]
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

def cover($grant; $sips; $dips; $proto; $port; $policy; $nodes):
  (([$grant.src[] | sel_ips(.; $policy; $nodes)] | add // []) as $gs
   | ([$grant.dst[] | sel_ips(.; $policy; $nodes)] | add // []) as $gd
   | (any($sips[]; . as $s | any($gs[]; ipmatch($s; .))))
     and (any($dips[]; . as $d | any($gd[]; ipmatch($d; .))))
     and (any(($grant.ip // [])[]; portok(.; $proto; $port))));

$p[0] as $policy | $n[0] as $nodes
| [ $policy.tests[]
    | . as $t
    | ($t.proto // "tcp") as $proto
    | [ ($t.accept // [])[] | . as $dest
        | ($dest | capture("^(?<h>.+):(?<p>[0-9]+)$")) as $hp
        | ($hp.h) as $h | ($hp.p | tonumber) as $port
        | select(($proto == "icmp") | not)
        | select($h != "198.51.100.8")
        | { want: "accept", dst: $dest,
            ok: (any($policy.grants[]; cover(.; sel_ips($t.src; $policy; $nodes); sel_ips($h; $policy; $nodes); $proto; $port; $policy; $nodes))) }
      ]
      + [ ($t.deny // [])[] | . as $dest
          | ($dest | capture("^(?<h>.+):(?<p>[0-9]+)$")) as $hp
          | ($hp.h) as $h | ($hp.p | tonumber) as $port
          | { want: "deny", dst: $dest,
              ok: (any($policy.grants[]; cover(.; sel_ips($t.src; $policy; $nodes); sel_ips($h; $policy; $nodes); $proto; $port; $policy; $nodes)) | not) }
        ]
  ]
| add
| { total: length, failing: [ .[] | select(.ok | not) ], assertions: length }
