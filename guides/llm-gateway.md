---
tags: [homelab, governance, network, stenio]
pending: []
---

# LLM Gateway — Runbook

> **Summary:** every model call leaves through one declared gateway (`hl-infer` or `stenio-hub`), never from a service, a unit or a script that happens to hold a provider key. The owner's paid quota is interactive use; automation does not spend it. `HOMELAB-LLM-GATEWAY` reports a workload that breaks this, and the consumer allowlist is a data file.

This is the LLM counterpart of [`gpu-centralization.md`](gpu-centralization.md): one scarce paid resource, one entry point, an allowlist kept in `mnemocine/network/`, and a static rule that fails on drift.

## The rule

**A model call goes through the declared gateway.** `hl-infer` and `stenio-hub` are the only workloads allowed to name a vendor endpoint (`api.openai.com`, `api.anthropic.com`, `generativelanguage.googleapis.com`, `openrouter.ai`, `api.deepseek.com`, `api.groq.com`, `opencode.ai`, and peers) or to hold the provider credential.

The owner's decision is recorded in the routing doctrine: the paid quota is interactive use, so automation minimises consumption and never spends it on its own ([`../governance/opencode-models.md`](../governance/opencode-models.md) § Golden Rule, "minimise consumption of the $30 weekly quota").

A workload that only consumes the gateway (a `HL_INFER_URL`, a provider key plus a base URL pointing at the gateway) is declared in the allowlist and stays silent.

## What the rule looks at

| Surface | What is read | Reported when |
|---|---|---|
| Compose service | `image`, `command`, `entrypoint`, `environment`, `env_file` | a vendor endpoint is named, or a model consumer is not declared |
| Systemd unit | the whole unit (`Environment=`, `ExecStart=`) | same |
| Shell script | the whole `*.sh` | same |

Compose files are checked on the vault tree and on the NAS mirror; units and scripts only in our own tree (`code_debt`) and never in `golden/` copies. Severity is **WARNING** during rollout.

## Registering a new consumer

1. Route the workload through the gateway: point its base URL at `http://hl-infer:9095` (or `stenio-hub`) and give it a gateway credential, not a vendor key.
2. Add its name to **`mnemocine/network/llm-consumers.txt`** (a data edit — never an engine change; the engine falls back to a built-in list only when that file is missing).
3. Matching is case-insensitive substring against the compose service, the unit base name or the script stem, so `sumaenima-socialmedia-autopilot` is covered by `autopilot`.

> **A declaration is not a license to call a vendor.** Being listed means the workload may consume the gateway. Naming a provider host is still the bypass the rule reports, because the gateway is the only place the credential and the spend decision live.

## Debt the rule already reports (measured 2026-12-04)

Running `stenio --scope homelab` on the vault reports two honest findings, both scripts run by the owner:

| File | Why it fires |
|---|---|
| `scripts/sync-opencode-go-models.sh` | reads `https://opencode.ai/zen/go/v1/models` to refresh the live catalogue |
| `scripts/miracena-assistant-smoke.sh` | defaults its probe to `https://opencode.ai/zen/go/v1/chat/completions` |

They are catalog and smoke reads, not inference, and they run interactively. They stay WARNING until either the gateway serves that path or the owner accepts them as declared exceptions; promoting the rule to ERROR needs a fleet audit with zero false positives.

## Enforcement layers

| Layer | Where |
|---|---|
| **Static** | StenioSentinel rule `HOMELAB-LLM-GATEWAY` (`stenio --explain HOMELAB-LLM-GATEWAY`) |
| **Data** | `mnemocine/network/llm-consumers.txt` |
| **Dynamic** | the gateway's own request ledger (`hl-infer`, `stenio-hub`) |

## Sources

- [`../governance/opencode-models.md`](../governance/opencode-models.md) — routing doctrine and the paid-quota rule.
- [`./gpu-centralization.md`](gpu-centralization.md) — the analog single-entry-point pattern this rule copies.
- [`../network/gpu-consumers.txt`](../network/gpu-consumers.txt) — the allowlist format, shared by both rules.
- `governance/stenio/README.md` — the rule catalogue row; `stenio --explain HOMELAB-LLM-GATEWAY` — the long rationale.
