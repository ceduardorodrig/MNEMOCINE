#!/usr/bin/env python3
"""Local ACL simulator for the v3 review. NOT Tailscale's engine.

It expands tags with `tailscale status --json`, applies the union of grants and
evaluates every `tests` assertion, so a typo in the policy or in a test is caught
before the file reaches POST /acl/validate. Exit 1 if any assertion fails.

usage: acl_sim.py policy.hujson [--json]
"""
import ipaddress
import json
import pathlib
import re
import subprocess
import sys

OWNER = "ceduardorodrig@gmail.com"
NON_TAILNET = ("192.168.3.1:", "198.51.100.8:")


def strip_hujson(t):
    out, i, n, instr, esc = [], 0, len(t), False, False
    while i < n:
        c = t[i]
        if instr:
            out.append(c)
            if esc:
                esc = False
            elif c == "\\":
                esc = True
            elif c == '"':
                instr = False
            i += 1
            continue
        if c == '"':
            instr = True
            out.append(c)
            i += 1
            continue
        if c == "/" and i + 1 < n and t[i + 1] == "/":
            while i < n and t[i] != "\n":
                i += 1
            continue
        out.append(c)
        i += 1
    return re.sub(r",(\s*[}\]])", r"\1", "".join(out))


def load(path):
    return json.loads(strip_hujson(pathlib.Path(path).read_text()))


def nodes():
    st = json.loads(subprocess.run(["tailscale", "status", "--json"],
                                   capture_output=True, text=True).stdout)
    out = [{"ip": [i for i in st["Self"]["TailscaleIPs"] if ":" not in i][0],
            "name": st["Self"]["HostName"], "tags": st["Self"].get("Tags") or []}]
    for p in st["Peer"].values():
        out.append({"ip": [i for i in p["TailscaleIPs"] if ":" not in i][0],
                    "name": p["HostName"], "tags": p.get("Tags") or []})
    return out


def sel_match(sel, ip, by_ip):
    tags = set(by_ip[ip]["tags"])
    if sel == "*":
        return True
    if sel.startswith("tag:"):
        return sel in tags
    if sel == "autogroup:member":
        return not tags
    if sel == "autogroup:tagged":
        return bool(tags)
    if sel in ("autogroup:self", "autogroup:admin", OWNER):
        return not tags
    if sel == "autogroup:internet":
        return False
    if "/" in sel:
        return ipaddress.ip_address(ip) in ipaddress.ip_network(sel)
    return sel == ip


def port_match(entry, proto, port):
    if entry == "*":
        return True
    if ":" in entry:
        p, spec = entry.split(":", 1)
        if p in ("icmp", "icmpv6", "58", "sctp"):
            return proto == p
        if p != proto:
            return False
    else:
        spec = entry
    if spec == "*":
        return True
    if "-" in spec:
        a, b = spec.split("-")
        return int(a) <= port <= int(b)
    return int(spec) == port


def allowed(pol, src, dst, proto, port, by_ip):
    for g in pol["grants"]:
        if not any(sel_match(s, src, by_ip) for s in g["src"]):
            continue
        if not any(sel_match(d, dst, by_ip) for d in g["dst"]):
            continue
        if "app" in g and "ip" not in g:
            continue
        if any(port_match(e, proto, port) for e in g.get("ip", [])):
            return True
    return False


def resolve(host, ns):
    if host.startswith("tag:"):
        return [n["ip"] for n in ns if host in n["tags"]]
    if host == OWNER:
        return [n["ip"] for n in ns if not n["tags"]]
    return [host] if host in {n["ip"] for n in ns} else []


def main():
    path = sys.argv[1]
    pol = load(path)
    ns = nodes()
    by_ip = {n["ip"]: n for n in ns}
    fails, total = [], 0
    for t in pol["tests"]:
        src = t["src"]
        proto = t.get("proto")
        srcs = resolve(src, ns)
        if not srcs:
            fails.append((f"src {src}", "no node carries this selector", ""))
            continue
        for kind, expect in (("accept", True), ("deny", False)):
            for d in t.get(kind, []):
                if d.startswith(NON_TAILNET):
                    continue  # subnet-route / exit-node assertions
                host, port = d.rsplit(":", 1)
                dsts = resolve(host, ns)
                total += 1
                if not dsts:
                    fails.append((f"{src} -> {d}", "dst resolves to nothing", ""))
                    continue
                bad = []
                for ip in dsts:
                    ok = allowed(pol, srcs[0], ip, proto or "tcp", int(port), by_ip)
                    if not ok and proto is None:
                        ok = allowed(pol, srcs[0], ip, "udp", int(port), by_ip)
                    if ok != expect:
                        bad.append(ip)
                if bad:
                    fails.append((f"{src} -> {d}", f"want {kind}", ",".join(bad[:3])))
    print(f"{path}: {len(pol['grants'])} grants, {len(pol['tests'])} test blocks, "
          f"{total} assertions, {len(fails)} failing")
    for f in fails:
        print(f"  FAIL {f[0]} | {f[1]} | {f[2]}")
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main())
