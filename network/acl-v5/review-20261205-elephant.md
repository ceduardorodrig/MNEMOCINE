---
tags: [homelab, network, acl, review]
pending: []
---

# ACL v5 — the elephant review, and what held up (2026-12-05)

> [!warning] v5 is not applicable. Four reviewers failed it, and the guard is weaker than it claimed.
> A heavy-model reviewer (`gpt-6-luna`) and three flash lenses, all blind, returned **FAIL**. Two
> findings are risks that **predate v5** and belong to the owner; the rest are v5's own: a guard that
> reads one of seven sections, three ways to walk around it with the list regenerated, and an apply
> order that cannot run as written. One form of the first defect was fixed and kept as `mutations/M5`;
> the class is not closed, and **v6 is the rewrite that closes it**. Nothing was applied to the
> tailnet.

## The defect v5 introduced — and why the first fix was not enough

The spec claimed a regenerated expected-port list could never legitimise a server-plane range. The
structural rule that was supposed to guarantee it matched grants whose selectors were **exactly**
`["tag:server"]` (`contrib/check-ports.sh:75-78`), so a grant that merely *contained* `tag:server`
next to another selector stepped out of the rule.

Reproduced by the parent: adding `tag:monitoring` to grant (5)'s source and `tcp:1-2374` to its
ports — **and** the matching edit to the expected list — returned `OK 31 grants, 127 port entries`.
The claim in the spec was false. Fixed by testing membership instead of equality, and the case kept
as `mutations/M5`.

**That fix closed one form and not the class.** Three reviewers then found the same rule passing
`udp:*` on the same grant with the list regenerated (`OK 31 grants, 127 port entries`, measured by
the parent), and the wider hole behind it: the check reads **only `grants[].{src,dst,ip}`**. Verified
by the parent on the same copies, each returning `OK`:

| edit | what it does | caught? |
|---|---|---|
| `udp:*` added to grant (5) + list regenerated | every UDP port between all servers | **no** |
| `tagOwners["tag:server"] += autogroup:member` | any phone may tag itself into the server plane | **no** |
| `hosts.kavure` re-pointed (or set to a CIDR) | DNS, Homepage, Grafana, NFS follow another device | **no** |
| `ssh[].action` changed, or `autogroup:member` added to its src | root shell on every server, without re-auth | **no** |
| `autoApprovers.routes += autogroup:member` | any member advertises the LAN route | **no** |
| legacy `acls` block inserted | grants by another name | **no** |
| `contrib/check-ports.sh` replaced with `exit 0` | the gate neutralises itself | **no** |
| a `deny` pin deleted, artifact re-sliced by the same script | `--verify` prints `identical` | **no** |

## What this means for the shape

Two rounds have now failed on different classes, which is the signal that the artefact — not the
prose — is wrong. Two reviewers independently proposed the same replacement, and it is the contract
for v6:

- **one artefact instead of two:** a `policy.lock` holding the sha256 of the canonical whole document
  (`jq -S -c` over the comment-stripped file), not of `.grants[]`. Any semantic change — hosts,
  ssh, tagOwners, autoApprovers, nodeAttrs, a legacy `acls` block — fails until the lock is
  regenerated, and the regeneration diff shows the **entire** widening in one place;
- **syntax rules beside it:** every `ip` entry matches `^(tcp|udp):[0-9]+(-[0-9]+)?$` or
  `^(icmp|58):\*$`; `"*"` is legal only for a short explicit list of grants; every `hosts` value is a
  single `/32`; no range and no wildcard inside a server-plane grant, by membership not equality;
- the deletion of `acl-ports.expected.hujson`, of the positional diff and of its three evasions.

## The operational defects, unrelated to the guard

The operator review found the apply order cannot run: the policy repository has no `contrib/` and no
expected list, no step installs the gated workflow, the ETag fetch omits `-a "$TS_API_KEY:"` (401 →
`If-Match: ""` → 412, so the only restore is dead), the capture writes a 31-byte error body over the
rollback artefact without `set -e`, `git revert -m 1` uses a local HEAD that is stale after a UI
merge, and the "member" probes run from the tagged desk. Each is one line to fix and each is written
down in the v6 brief.

## What held up

Confirmed by running: the local evaluator answers 93 assertions with 0 failing on the candidate; the
four original mutations are refused; separating named-path tests from the port-set check is the right
design because the vendor's `tests` cannot express "no port beyond this set"; the rollback design
(recorded body + fresh ETag) is correct even though its implementation was not; and the `hosts`
alias is the documented mechanism, with the reviewer noting that the collision worry in §9.9 is
misplaced — a bare token can only resolve through `hosts`.

## The two risks that predate v5 (owner decisions, not v5 regressions)

1. **Root SSH between servers.** v5 accepts `users: [autogroup:nonroot, root]` from `tag:server` to
   `tag:server`. Measured against the live policy: **the same rule is already there**, so one
   compromised server can already seek root on every other. v5 neither adds nor removes it.
2. **Member wildcards.** Every member device holds `ip:["*"]` to `192.168.3.0/24` and to every other
   member device — 273,674,160 port-address pairs — until the device is deleted from the tailnet,
   and tagged devices never expire.

## State

The live policy is unchanged; no tag, device or node was touched. v5 stays as a proposal with its
guard fixed for one form; **v6 is the rewrite under the contract above**. What it needs next is not
another polish: it is the owner's answer on the two decisions, and then one application with the
lock and the syntax rules already proven.
