---
tags: [homelab, log]
date: 2026-12-04
---

# Backlog close audit — the 14 rows closed on 2026-12-04

> [!summary] For the owner
> Eight HB rows and six SB rows were declared closed with a receipt on 2026-12-04. Three SB closes are wrong, not merely weak: SB-023 closed the wrong item (its receipt proves a deployed frontend bundle, which is SB-027's subject), SB-010 reclassified its own remaining criterion as engine scope without opening the GB row and the rule still fires, and SB-009's receipt proves a commit is an ancestor, not that batch upload exists.
> None of the five SB rows (SB-003, SB-008, SB-009, SB-010, SB-023) reached the Hub queue or the archive: `docs/backlog.md` still lists all five as active and `docs/backlog-archive.md` contains none of them.
> The queue is blocked by `adopt`, so nothing was reopened or edited here. The exact replacement rows are in section 5, ready to paste once the owner adopts.
> The missing engine row for SB-010 now exists as **GB-665** (`FRONT-FEEDBACK-CONSOLE-NEAR-FEEDBACK`), evidence `audioDecoder.ts:131`.
> Of the four weak closes, HB-052 is re-proved solid today with the new binary, HB-149 is re-proved solid by direct commands, HB-154 is still missing the snapshot-age metric, and SB-008 is only provable if its row is narrowed to exclude historical ADRs.

## 1. Method

The rule is `governance/backlog-method.md:84-86`: close only when the row's whole acceptance is met by what is installed, and the note carries the proof.
A receipt is a replay proof of a tree (`stenio hub receipt`), so the audit asked three questions per row: does a receipt exist, is it authoritative, and does the recorded command actually assert the row's acceptance criterion.
The engine answered the validity question itself: `stenio hub closable --row <ID>` fails unless the newest receipt still matches the tree; on 2026-12-05 02:17 UTC it returned `stale_receipt` for SB-023 ("HEAD moved since the receipt (commit 9de1a3f…)").
All commands below were run on 2026-12-04 23:17 -03 / 2026-12-05 02:17 UTC with the released engine `stenio 5.8.1` from `/home/edu/.hermes/cache/scratch/t10/release/stenio`.

## 2. The fourteen closures

| ID | What the recorded receipt actually proves | Verdict today |
|---|---|---|
| HB-154 | `ssh root@kuaray systemctl show hl-timeshift-hourly -p Result -p ExecMainStatus -p ExecCondition` → `Result=success ExitMainStatus=0` rectified on 2026-12-04 23:17 -03: newest snapshot `2026-12-04_13-21-30`, age 9.83 h. The metric/weekly-report half is absent and `mnemocine/servers/kuaray.md:159` itself says "Still open for HB-154: the snapshot-age metric and whether the hourly check stays". | **weak** — age proven, metric missing |
| HB-138 | `ssh root@ybytu 'systemctl --failed --no-legend \| wc -l'` = 0 | solid (prior audit) |
| HB-149 | `xh post http://100.115.253.109:8083/hb-test` only proved reachability. Re-run today: `rg 'ntfy\.sh'` in `mnemocine/security/audit-access-fleet.sh` matches only a comment, the publish target is `$NTFY_URL$NTFY_TOPIC` = `http://100.115.253.109:8083/alerts`, `bash -n` passes. | **solid** — re-proved by direct commands |
| HB-007 | `prove-hb007.sh` (deleted after the close); watchdog enabled, 4 920 ticks in 7 days, max gap 4.55 min | solid in substance (prior audit) |
| HB-018 | `ssh root@kururu 'netstat -ltn \| grep -q 9100 && pgrep -f node_exporter'`; Prometheus `up{instance="kururu",job="node"}=1` | solid (prior audit) |
| HB-052 | `stat -c %s` on the two documents. The only run of `stenio --reconcile` was recorded `authoritative:false`. Re-run today: `stenio --reconcile --path <vault>` (5.8.1) exits 0 and reports REALITY-UNDECLARED 0, DECLARATION-STALE 0, PURPOSE-MISSING 0, POLICY-UNDERIVABLE 2. | **solid** — re-proved today with the new binary |
| HB-103 | `ssh kavure stat .env && ssh ybytu stat docker-compose.yml` (0640 kavure:1001, 0644 ubuntu:ubuntu) | solid (prior audit) |
| HB-150 | `prove-hb150.sh` (deleted); three polls 0.22/0.08/0.07 s, all under 2 s | solid in substance (prior audit) |
| SB-003 | `gh run view 46326034588 --exit-status`; merge 1004c60 is ancestor of origin/DEVELOPMENT, `ws.rs:127` refuses with `CONSENT_REQUIRED` | solid (prior audit; ancestry re-checked) |
| SB-007 | migration present on origin/DEVELOPMENT plus ancestry; already closed 2026-11-27 and archived | solid (already closed) |
| SB-008 | `gh api .../commits/fadbd5c --jq .sha` proves only that the PR #120 merge commit exists. Re-checked today: `fadbd5c` IS an ancestor of origin/DEVELOPMENT and PR #120 (merged 2026-12-04T23:52:24Z) updates 15 live docs, but `git grep -E 'fastapi\|alembic\|uvicorn' origin/DEVELOPMENT -- docs ':!docs/archive'` still returns ~20 ADR files. | **weak** — receipt proved nothing; "purge" needs the row narrowed to live docs |
| SB-009 | `git merge-base --is-ancestor 2b12a6b HEAD` → exit 0. `2b12a6b` is "2gb media upload … single-action placeholder": `uploadAndTranscribeFile(file: File, …)`, `decodeMediaFile(file)`, `TextImportModal fileUpload(e.dataTransfer.files[0])` — one file per action, not batch. | **wrong** — ancestry is not upload behaviour |
| SB-010 | `proof-sb010.sh` (deleted after the close). Remaining criterion is the engine rule, which still fires: `stenio --path app/frontend-v2/src/utils/audioDecoder.ts` → `FRONT-FEEDBACK-ON-ERROR` at `audioDecoder.ts:131`; `useMercadoPagoBrick.ts:254` also fires; `docs/backlog.md:49` is still ⏸. No GB row existed when it was closed. | **wrong** — criterion bypassed |
| SB-023 | Receipt on `row:SB-023`: `xh … get https://sumaenima.chimaera-heptatonic.ts.net/index.html \| rg -q "index-DmxPDndb"`. That is a deployed frontend bundle hash — SB-027's subject. `migrations/v2.0_arandu_schema_and_whatsapp.sql:110` and `:123` are still `UNIQUE (deck_id, carta_id)` and `UNIQUE (usuario_id, carta_id)` on origin/DEVELOPMENT, and no migration was written. | **wrong** — closed the wrong item |

Count: 8 HB + 6 SB = 14.

## 3. The five SB never reached the Hub queue

`docs/backlog.md` (app repo) still lists SB-003 (🏗), SB-008 (⏳), SB-009 (🏗), SB-010 (⏸) and SB-023 (⏳) as active at lines 46–54.
`docs/backlog-archive.md` contains none of the five (`rg -n "SB-0(03|08|09|10|23)" docs/backlog-archive.md` returns nothing).
The ledger has row claims only for SB-009 (fence 722), SB-023 (fence 725) and SB-008 (fence 727), all held by `hermes-5437966e`, none handed back; SB-003 and SB-010 were never claimed.
`stenio hub backlog --id SB-023` against the vault answers `unknown_row` because the SB queue lives in the app repo, not the vault; with `--path /mnt/NVME_PCI/homelab/sumaenimahub/sumaenima-hub` it reads the row as active.
`stenio hub closable --row SB-023` refuses with `stale_receipt`.
Conclusion: the 2026-12-04 "closes" changed the ledger, not the queue the queue is read from.

## 4. The three errors and their correction

### 4.1 SB-023 — closed the wrong item

The receipt proves the deployed bundle contains `index-DmxPDndb`; that is the frontend parity subject owned by SB-027. The row asks for a decision on the arandu UNIQUE constraints and a migration.
`migrations/v2.0_arandu_schema_and_whatsapp.sql:110` and `:123` are intact on origin/DEVELOPMENT; the newest migrations commit is unrelated (`6bc3349 fix(migrations): the chain runs from an empty database`, #122).
Correction: reopen SB-023 with the criterion rewritten to demand a migration applied to both a fresh database and a production copy; the bundle is SB-027's evidence, not this row's.

### 4.2 SB-010 — bypassed the criterion

The close note reclassified the residual `FRONT-FEEDBACK-ON-ERROR` as "engine scope" but opened no GB row. The rule still fires today at `audioDecoder.ts:131` and `useMercadoPagoBrick.ts:254`, and `docs/backlog.md:49` still says ⏸ "blocked on the engine rule".
Correction: reopen SB-010, point it at the new engine row **GB-665**, and close it only when `stenio --path app/frontend-v2/src` returns no FRONT-FEEDBACK-ON-ERROR (or both sites are refactored to pass the rule).

### 4.3 SB-009 — insufficient proof

`git merge-base --is-ancestor 2b12a6b HEAD` being true proves only that a past commit is an ancestor. `2b12a6b` is single-file upload, while the row asks for "async batch upload". The note itself admits "one file per upload".
Correction: reopen SB-009, keep the batch requirement explicit, and require a test that uploads two files in one action; if the intent is only single-file, narrow the row and open a separate batch item.

## 5. Replacement rows (English, ready to paste once `adopt` unblocks)

```text
| **SB-023** | **A fresh database has constraints the production-derived baseline lacks.** `v2.0_arandu_schema_and_whatsapp.sql:110` puts `UNIQUE (deck_id, carta_id)` on `arandu_deck_cartas` and `:123` puts `UNIQUE (usuario_id, carta_id)` on `arandu_wishlist`; `arandu_amizades` has a unique pair plus a self-invite CHECK at `:136-137`. All are still untouched on origin/DEVELOPMENT (verified 2026-12-04). The deck API looks up by category, foil, condition and language, so a second lot of the same card is rejected on a fresh database while the production-derived baseline may lack the constraints. Decide the canonical set and write a migration that applies it identically to a fresh database and to the production-derived baseline. Done when that migration runs on an empty database and on a production copy, and a test inserts a second lot of the same card wherever the canonical set allows it. The 2026-12-04 close is void: its receipt (`index-DmxPDndb`) is a deployed frontend bundle and belongs to SB-027. | [sqlx-migrations.md](sqlx-migrations.md) | 🟡 | ⏳ | Schema comparison while closing SB-006, 2026-11-25; 2026-12-04 close voided by audit | — |
```

```text
| **SB-010** | **Console-only warnings in the gate.** The store modal was split into `features/store/` (Law 29) and the dropdown hook no longer forces layout. Remaining: `FRONT-FEEDBACK-ON-ERROR` still fires on `audioDecoder.ts:131` and `features/store/hooks/useMercadoPagoBrick.ts:254` (verified 2026-12-04 with `stenio --path`). Both paths already give visual feedback (error state, or the status callback before the server fallback), but the rule flags every `console.error`/`console.warn`, even next to a toast; the logs stay (Law 16). The fix belongs in the engine rule and is tracked as GB-665 (`FRONT-FEEDBACK-CONSOLE-NEAR-FEEDBACK`). Done when the rule tolerates a console call that sits next to real feedback and `stenio --path app/frontend-v2/src` reports no FRONT-FEEDBACK-ON-ERROR, or each of the two sites is refactored to satisfy the rule. The 2026-12-04 close is void: it reclassified the residual as engine scope without opening the GB row and left the rule firing. | [ui-ux.md](ui-ux.md) | 🟡 | ⏳ | `stenio_check --strict`, 2026-10-30; 2026-12-04 close voided, blocker filed as GB-665 | — |
```

```text
| **SB-009** | **File upload in StênioREC.** Today the upload path takes one file per action: `useFileUploadTranscribe.uploadAndTranscribeFile(file: File, …)` and `RecFileUploadCard` pass a single `File`, and `TextImportModal` reads `e.dataTransfer.files[0]` (verified 2026-12-04 on origin/DEVELOPMENT). The row asks for async batch upload (.mp3, .wav, .m4a, .mp4) for transcription and purification, beyond the live microphone stream. Either build a queue that accepts several files, transcribes them sequentially with a per-file status and retry, or narrow this row to single-file upload and open a separate item for the batch queue. Done when a test uploads two files in one action and both are transcribed, each with its own status and error handling. The 2026-12-04 close is void: `git merge-base --is-ancestor 2b12a6b origin/DEVELOPMENT` proves only that a past commit is an ancestor, and that commit is single-file. | [transcription.md](transcription.md) | 🟡 | ⏳ | Feature expansion, 2026-10-22; 2026-12-04 close voided by audit | — |
```

## 6. The four weak closes, re-proof attempt today

| ID | Re-provable now? | What was run | Result / what is missing |
|---|---|---|---|
| HB-052 | Yes, with the new binary | `stenio --reconcile --path <vault>` (5.8.1) | exit 0; REALITY-UNDECLARED 0, DECLARATION-STALE 0, PURPOSE-MISSING 0, POLICY-UNDERIVABLE 2. The four invariants run on real sources → solid. |
| HB-149 | Yes, by direct commands (the binary has no ntfy check) | `rg 'ntfy\.sh' mnemocine/security/audit-access-fleet.sh`; `rg 'NTFY_URL\|NTFY_TOPIC'`; `bash -n` | only a comment mentions `ntfy.sh`; target is `http://100.115.253.109:8083/alerts`; `bash -n` OK → solid. |
| HB-154 | No | `ssh root@kuaray` reads unit state and `/timeshift/snapshots` | `Result=success`, snapshot age 9.83 h (<25 h), but no snapshot-age metric or weekly report exists and `mnemocine/servers/kuaray.md:159` says it is still open; GB-557 also notes the timer duplicates a cron entry. Missing: the metric/report and the decision on the hourly check. |
| SB-008 | No as written | `gh pr view 120`; `git merge-base --is-ancestor fadbd5c origin/DEVELOPMENT`; `git grep` over `docs` excluding archive | PR #120 merge is an ancestor and 15 live docs were aligned, but ~20 historical ADRs still mention FastAPI/Alembic/uvicorn. "Purge" is unsatisfiable without rewriting decision history. Missing: narrow the row to live docs (exclude `docs/adr/**` and `docs/archive/**`). |

## 7. What needs doing next

- [ ] Owner runs `stenio backlog adopt --queue GB` / the SB queue so the queue accepts writes again.
- [ ] Paste the three replacement rows from section 5 (do not hand-edit while `adopt` is pending).
- [ ] Close SB-010 only after GB-665 lands and `stenio --path app/frontend-v2/src` is clean.
- [ ] HB-154: add the snapshot-age metric or weekly report, then re-close.
- [ ] SB-008: narrow the row to live docs, then take a receipt on `gh pr view 120` + `git grep` over `docs` excluding `adr/` and `archive/`.
- [ ] Take the receipt after the last close, or exclude the queue files from the receipt tree (GB-645).

## 8. Sources

- `governance/backlog-method.md:84-86` — close only when the whole acceptance is met.
- `stenio hub closable --row SB-023` → `stale_receipt` (HEAD moved since commit 9de1a3f).
- `stenio hub export` — receipt on `row:SB-023` is `xh … index.html | rg -q "index-DmxPDndb"`; receipt on `row:SB-009` is `git merge-base --is-ancestor 2b12a6b HEAD`.
- `stenio --path app/frontend-v2/src/utils/audioDecoder.ts` → FRONT-FEEDBACK-ON-ERROR at `audioDecoder.ts:131`; `useMercadoPagoBrick.ts:254` also fires.
- `git show origin/DEVELOPMENT:migrations/v2.0_arandu_schema_and_whatsapp.sql` — `:110` and `:123` UNIQUE intact.
- `git show --stat 2b12a6b` — "2gb media upload … single-action placeholder", single-file path.
- `docs/backlog.md:46-54` — SB-003, SB-008, SB-009, SB-010, SB-023 still active.
- `docs/backlog-archive.md` — no SB-003/008/009/010/023 rows.
- `mnemocine/servers/kuaray.md:159` — HB-154 snapshot-age metric still open.
- `gh pr view 120` — MERGED 2026-12-04T23:52:24Z, 15 docs; merge `fadbd5c` ancestor of origin/DEVELOPMENT.
