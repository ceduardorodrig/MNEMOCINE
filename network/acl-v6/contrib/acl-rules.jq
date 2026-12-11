# acl-rules.jq — the semantic invariants of ACL v6, independent of policy.lock.
#
# Input: the strict JSON produced by hujson2json.awk. Output: one line per
# violation, nothing on success. The lock in policy.lock owns "the document is
# the one that was reviewed"; this file owns the shape rules that must survive
# a deliberate lock regeneration. Keeping them separate is the point: a
# widening that re-locks still has to pass these.
#
# Rules (each names itself in the output):
#   TOP-LEVEL      only the sections the vendor defines; a legacy `acls` block
#                  is refused even when it is added next to `grants`.
#   IP-SYNTAX      every grant ip is proto:port, proto:port-port, icmp:* or 58:*.
#   WILDCARD       a bare "*" is legal only on the four owner grants.
#   SERVER-PLANE   a grant that CONTAINS tag:server on BOTH sides has no range
#                  and no tcp/udp wildcard (membership, not array equality).
#   HOSTS          a hosts value is one address (/32 or bare), never a CIDR.
#   TAGOWNERS      only autogroup:admin or a user e-mail may own a tag (a
#                  group could contain a member, so it is refused too).
#   SSH            no autogroup:member/group:* src to tag:server; root to
#                  tag:server is `check` unless the src is tag:server.
#   AUTOAPPROVERS  a route is approvable only by autogroup:admin or a user.

def ip4:
  split(".") as $o
  | ($o | length) == 4
    and all($o[]; test("^[0-9]{1,3}$") and (tonumber <= 255));

def hostok:
  if test("/") then
    (split("/") as $p
     | ($p | length) == 2 and $p[1] == "32" and ($p[0] | ip4))
  else ip4 end;

def entryok:
  . == "*"
  or test("^(tcp|udp):[0-9]+(-[0-9]+)?$")
  or test("^(icmp|58):\\*$");

def has($x): any(.[]; . == $x);

def sig: {src: (.src | sort), dst: (.dst | sort)};

[
  # 1. top-level sections
  (keys[] as $k
   | select(["groups", "tagOwners", "hosts", "grants", "autoApprovers", "ssh",
             "nodeAttrs", "tests", "sshTests", "postures", "defaultSrcPosture"]
            | index($k) | not)
   | "TOP-LEVEL: section `\($k)` is not allowed (legacy `acls` and unknown sections are refused)"),

  # 2. grant ip syntax
  (.grants | to_entries[] | .key as $i | .value as $g
   | ($g.ip // [])[] as $ip
   | select(($ip | entryok) | not)
   | "IP-SYNTAX: grant \($i + 1) carries `\($ip)`; only proto:port[-port] or icmp:*/58:*"),

  # 3. bare wildcard allow-list (the four owner decisions)
  (.grants[]
   | select((.ip // []) | index("*"))
   | select((sig) as $s
            | [{"src": ["autogroup:member"], "dst": ["autogroup:internet"]},
               {"src": ["autogroup:member"], "dst": ["192.168.3.0/24"]},
               {"src": ["autogroup:member"], "dst": ["autogroup:self"]},
               {"src": ["autogroup:member"], "dst": ["autogroup:member"]}]
            | index($s) | not)
   | "WILDCARD: `*` is legal only on the four owner grants; this one is \(sig | tojson)"),

  # 4. server plane — membership test, not equality
  (.grants | to_entries[] | .key as $i | .value as $g
   | select(($g.src | has("tag:server")) and ($g.dst | has("tag:server")))
   | ($g.ip // [])[] as $ip
   | select(($ip | test("^(tcp|udp):[0-9]+-[0-9]+$"))
            or $ip == "tcp:*" or $ip == "udp:*" or $ip == "*")
   | "SERVER-PLANE: grant \($i + 1) contains tag:server on both sides and carries `\($ip)`"),

  # 5. hosts are single addresses
  (.hosts // {} | to_entries[]
   | select((.value | hostok) | not)
   | "HOSTS: `\(.key)` = `\(.value)`; a host is one address (/32 or bare), never a CIDR"),

  # 6. tag ownership cannot be handed to a member (or to a group that contains one)
  (.tagOwners | to_entries[] | .key as $t | .value[] as $o
   | select((($o == "autogroup:admin") or ($o | test("@"))) | not)
   | "TAGOWNERS: `\($t)` may not be owned by `\($o)`; only autogroup:admin or a user"),

  # 7. SSH invariants
  (.ssh[] | select(.action != "check" and .action != "accept")
   | "SSH: action `\(.action)` is not check|accept"),
  (.ssh[] | select((.dst | has("tag:server"))
                   and ((.src | has("autogroup:member")) or any(.src[]; startswith("group:"))))
   | "SSH: autogroup:member and group:* may not be an ssh src to tag:server"),
  (.ssh[] | select((.dst | has("tag:server")) and (.users | has("root"))
                   and .action == "accept" and ((.src | has("tag:server")) | not))
   | "SSH: root to tag:server must be `check` unless the src is tag:server (owner decision)"),

  # 8. route auto-approval stays with an admin or a named user
  (.autoApprovers.routes // {} | to_entries[] | .key as $r | .value[] as $v
   | select((($v == "autogroup:admin") or ($v | test("@"))) | not)
   | "AUTOAPPROVERS: route \($r) may not be approvable by `\($v)`; only autogroup:admin or a user")
]
| .[]
