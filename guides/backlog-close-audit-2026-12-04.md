---
tags: [homelab, log]
date: 2026-12-04
---

# Backlog close audit — the 14 rows closed on 2026-12-04

> [!summary] Para o dono
> Eight HB rows and six SB rows were declared closed with a receipt today. The engine's own check `stenio hub closable` passes for one of the fourteen (SB-003); the other thirteen fail with `stale_receipt`, because the receipt is a whole-tree hash and every later close in the same file changed the tree.
> Five of the six SB rows are not in the Hub archive at all: `docs/backlog.md` still lists SB-003, SB-008, SB-009, SB-010 and SB-023 as active, and SB-010 still reads "blocked on the engine rule".
> Two closures are wrong, not merely weak: SB-023 closed the wrong item (its evidence belongs to SB-027) and SB-010 closed a row whose acceptance still fails today (`FRONT-FEEDBACK-ON-ERROR` fires on `audioDecoder.ts:131`).
> Nothing was reopened or edited in the queues; the correction list is at the end.

## 1. Method

The rule is `governance/backlog-method.md:84-86`: close only when the row's whole acceptance is met by what is installed, and the note carries the proof. A receipt is a replay proof of a tree (`stenio hub receipt`), so the audit asked three questions per row: does a receipt exist, is it authoritative, and does the recorded command actually assert the row's acceptance criterion.

The engine answered the validity question itself: `stenio hub closable --row <ID>` fails unless the newest receipt still matches the tree. Result on 2026-12-04 23:40 -03: `ok:true` for SB-003 only; `stale_receipt` for the other thirteen (HB rows: "the delivered files changed since the receipt"; SB rows: "HEAD moved since the receipt").

## 2. The fourteen closures

| ID | Receipt | Proves the acceptance? | Verdict |
|---|---|---|---|
| HB-154 | yes, authoritative, hermes-5437966e, `ssh root@kuaray systemctl show hl-timeshift-hourly -p Result -p ExecMainStatus -p ExecCondition` | Partly: Result=success proves the unit stopped failing; snapshot age <25 h and "visible in a metric or weekly report" are not in the command, and no timeshift metric exists | weak |
| HB-138 | yes, authoritative, hermes-5437966e, `ssh root@ybytu 'systemctl --failed --no-legend \| wc -l'` = 0 | Yes: zero failed units six days after enable-linger, stronger than "no session scope for 24 h" | solid |
| HB-149 | yes, authoritative, hermes-5437966e, `xh post http://100.115.253.109:8083/hb-test` | No: it proves the tailnet topic is reachable; the criterion is "no ntfy.sh publisher, script targets $NTFY_URL$NTFY_TOPIC, bash -n passes" (all three true when checked by hand) | weak |
| HB-007 | yes, authoritative, hermes-f233b3ad, `bash .../prove-hb007.sh` (script deleted after the close) | Yes in substance: watchdog enabled/active on psicopompo, 4 920 ticks in 7 days, max gap 4.55 min, zero gaps over 5 min, no alert in the journal; the note's "4 148 ticks" is off | solid |
| HB-018 | yes, authoritative, hermes-f233b3ad, `ssh root@kururu 'netstat -ltn \| grep -q 9100 && pgrep -f node_exporter'` | Yes: exporter listens and runs; Prometheus answers `up{instance="kururu",job="node"}=1` | solid |
| HB-052 | yes, authoritative, hermes-f233b3ad, `stat -c %s` on the two documents | No: the authoritative receipt proves the files are non-empty; the only command that ran `stenio --reconcile` was recorded `authoritative:false`, and its counts no longer reproduce (4/3/0/2 then, 0/0/0/2 now) | weak |
| HB-103 | yes, authoritative, hermes-f233b3ad, `ssh kavure stat .env && ssh ybytu stat docker-compose.yml` | Yes: the two open permission questions are the criterion; 0640 kavure:1001 and 0644 ubuntu:ubuntu | solid |
| HB-150 | yes, authoritative, hermes-f233b3ad, `bash .../prove-hb150.sh` (script deleted after the close) | Yes in substance: three polls now take 0.22/0.08/0.07 s from psicopompo, all under 2 s; the script itself cannot be re-run | solid |
| SB-003 | yes, authoritative, claude-code-22bca82a, `gh run view 46326034588 --exit-status` | Yes for "merged with CI green": merge 1004c60 is an ancestor of origin/DEVELOPMENT, the run was green on 172dc07, and `ws.rs` refuses without consent; `hub closable` still passes | solid |
| SB-007 | yes, authoritative, hermes-e6cbd1e0, migration present on origin/DEVELOPMENT plus ancestry | Yes for the migration; the row was already closed on 2026-11-27 and archived, so today added nothing | solid (already closed) |
| SB-008 | yes, authoritative, hermes-5437966e, `gh api .../commits/fadbd5c --jq .sha` | No: fetching a commit SHA says nothing about a documentation sweep; the real evidence is in the note (PR #120, 15 docs) | weak |
| SB-009 | yes, authoritative, hermes-5437966e, `git merge-base --is-ancestor 2b12a6b HEAD` | No: ancestry of a commit that also touched an nginx config proves no upload behaviour, and the note itself admits one file per upload while the row asks for batch upload | wrong |
| SB-010 | yes, authoritative, hermes-e6cbd1e0, `sh .../proof-sb010.sh` (script deleted after the close) | No: the script proves the frontend state; the row's remaining acceptance is the engine rule, which still fires on `audioDecoder.ts:131` today, and the queue still marks the row blocked | wrong |
| SB-023 | yes, authoritative, hermes-5437966e, `xh get https://sumaenima.../index.html \| rg index-DmxPDndb` | No: it proves the deployed bundle hash; the row is about unique constraints on a fresh database (`migrations/v2.0:110,123` untouched) and the evidence belongs to SB-027 | wrong |

## 3. The two conflicts judged

SB-010: the row asks for the three `FRONT-FEEDBACK-ON-ERROR` warnings to be resolved, and says the fix belongs in the engine rule. The close note proves the frontend side (modal split, console calls sit next to real feedback) and then reclassifies the residual as "engine/GB scope". No GB row for that false positive exists, and `stenio --path app/frontend-v2/src/utils/audioDecoder.ts` still returns the warning. `docs/backlog.md:49` still reads "blocked on the engine rule". The closure therefore contradicts the queue it was written into.

SB-003: the receipt belongs to claude-code-22bca82a, but attribution is not the question — the receipt is on `row:SB-003`, at commit 172dc07, and its command proves the CI run for that commit is green. The merge 1004c60 is an ancestor of origin/DEVELOPMENT and `ws.rs:127` closes with `CONSENT_REQUIRED`. The closure is valid despite the attribution. GB-637's premise ("handed the row back done with no receipt") is false: the ledger has two authoritative receipts at 23:59:21 and 23:59:34, before the handback at 23:59:45.

## 4. Systemic findings

The SB closures were never written to the Hub queue. `stenio backlog close SB-010 --dry-run` now refuses with `stale_receipt`, the archive has no SB-003/008/009/010/023 rows, and `docs/backlog.md` is byte-identical to HEAD fadbd5c. The ledger holds `backlog_write` events for those rows, but the queue they claim to have changed does not contain them. The repo was reset to origin/DEVELOPMENT at 01:17Z, after the closes.

The receipt cannot certify a batch. Every close rewrites `backlog-archive.md`, which is inside the receipt tree, so closing row 2 invalidates the receipt of row 1; the engine records this as `stale_receipt` and it is already tracked as GB-645 and GB-663.

## 5. What needs fixing

- [ ] SB-023: reopen; the evidence belongs to SB-027, and the arandu constraint decision is untouched.
- [ ] SB-010: reopen (or leave open) and file the engine row for `FRONT-FEEDBACK-ON-ERROR` flagging `console.*` next to real feedback; close SB-010 only when the rule lands.
- [ ] SB-009: reopen or narrow the row text to single-file upload and file the multi-file item; the receipt must exercise the endpoint, not ancestry.
- [ ] SB-008: re-take the receipt on the actual evidence (`rg` over docs excluding archive, PR #120 ancestry), not on a commit SHA.
- [ ] HB-154: prove the snapshot age and name the metric or weekly report that shows it.
- [ ] HB-052: one authoritative receipt that runs `stenio --reconcile` and asserts the counters of the day.
- [ ] HB-149: receipt with the three acceptance commands (`rg ntfy.sh`, `$NTFY_URL$NTFY_TOPIC`, `bash -n`).
- [ ] Before the next batch: take the receipt after the last close, or exclude the queue files from the tree (GB-645).

## 6. Sources

- `governance/backlog-method.md:84-86` — close only when the whole acceptance is met.
- `stenio hub export` — 11 547 events; 61 receipts; the fourteen rows read above.
- `stenio hub closable --row <ID>` — 1 × ok, 13 × stale_receipt.
- `mnemocine/backlog-archive.md:137-144` — the eight HB close notes.
- `docs/backlog-archive.md:29` — SB-007 closed 2026-11-27.
- `docs/backlog.md:46-54` — SB-003, SB-008, SB-009, SB-010, SB-023 still active.
