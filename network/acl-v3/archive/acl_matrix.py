#!/usr/bin/env python3
"""Probe matrix: same path, three policy files (live, .proposed, v3)."""
import sys
import pathlib

sys.path.insert(0, "/home/edu/.hermes/cache/scratch")
from acl_sim import load, nodes, allowed  # noqa: E402

FILES = [
    ("live", "/mnt/NVME_PCI/homelab/mnemocine-acl/policy.hujson"),
    ("patch", "/mnt/NVME_PCI/homelab/mnemocine-acl/policy.hujson.proposed"),
    ("v3", "/home/edu/.hermes/cache/scratch/policy-v3.hujson"),
]
ROWS = [
    ("member", "100.89.208.75", "100.124.146.77", 3003, "Homepage dashboard"),
    ("member", "100.89.208.75", "100.124.146.77", 3001, "zomboid-panel"),
    ("member", "100.89.208.75", "100.115.253.109", 8082, "changedetection (dead)"),
    ("member", "100.89.208.75", "100.94.209.99", 8446, "Frappe tile"),
    ("kavure/Homepage", "100.124.146.77", "100.94.209.99", 81, "NPM admin"),
    ("kavure/Homepage", "100.124.146.77", "100.124.146.77", 9091, "Prometheus"),
    ("kavure/Homepage", "100.124.146.77", "100.94.209.99", 9091, "Transmission"),
    ("ybytu/Kuma", "100.115.253.109", "100.94.209.99", 81, "NPM admin"),
    ("ybytu/Kuma", "100.115.253.109", "100.94.209.99", 9091, "Transmission"),
    ("psicopompo", "100.82.51.112", "100.94.209.99", 9091, "Transmission"),
    ("psicopompo", "100.82.51.112", "100.94.209.99", 5432, "postgres"),
    ("psicopompo", "100.82.51.112", "100.94.209.99", 3306, "mysql"),
    ("psicopompo", "100.82.51.112", "100.94.209.99", 5000, "registry (wrong host)"),
    ("psicopompo", "100.82.51.112", "100.94.209.99", 2049, "NFS (wrong host)"),
    ("psicopompo", "100.82.51.112", "100.82.51.112", 2049, "NFS exporter"),
    ("ybytu/Kuma", "100.115.253.109", "100.127.188.45", 22, "kururu SSH"),
]

ns = nodes()
by_ip = {n["ip"]: n for n in ns}
pols = [(label, load(path)) for label, path in FILES]
w = max(len(r[0]) for r in ROWS) + 2
print(f"{'source':{w}} {'destination':24} {'live':5} {'patch':5} {'v3':5}  note")
for src, s, d, port, note in ROWS:
    cells = []
    for _, pol in pols:
        cells.append("A" if allowed(pol, s, d, "tcp", port, by_ip) else ".")
    print(f"{src:{w}} {d + ':' + str(port):24} {cells[0]:5} {cells[1]:5} {cells[2]:5}  # {note}")
print("\nA = Accept, . = Drop. Tags expanded from `tailscale status --json`.")
