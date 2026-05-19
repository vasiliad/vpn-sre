# vpn-sre — architecture

## Hybrid agent pattern

The core decision: **what should be deterministic vs. what should the LLM decide?**

| Concern | Pattern | Why |
|---|---|---|
| SSH, Docker, OCI/CF API calls | bash playbooks | Must be byte-identical each run; LLM hallucinating an OCI parameter is a bricked VPN |
| Reading Xray logs, summarising errors | LLM prompt | Logs are unstructured; LLM excels at "what does this mean" |
| Choosing donor SNI | hybrid: bash probes, LLM tie-breaks | Latency is measurable; "which is least suspicious to TSPU right now" is judgement |
| Writing weekly summary | LLM prompt | Natural language output for humans |
| Cron health-check | bash with LLM-fallback | Run bash; only invoke LLM if anomaly detected |

This is the same pattern as [Habr 1014170 — AI Skill for Xray VPN](https://habr.com/ru/articles/1014170/): the Skill = bash plumbing + small LLM prompts at the seams.

## Components

### `playbooks/`

Bash scripts, one per top-level operation. All:
- start with `set -euo pipefail`
- source `_lib.sh` for `load_config` and `ssh_run`
- emit a single JSON line at end-of-success (consumed by LLM or piped to other tools)
- never store secrets

### `prompts/`

Markdown prompts loaded by Claude Code when the skill runs. Each prompt has:
- a strict decision tree (so the LLM doesn't free-style)
- input format (JSON keys it should expect)
- output format (one-line status line)
- tone constraints (terse, no narration)

### `templates/`

- `config.json.tmpl` — Xray VLESS+Reality config with `__placeholders__`
- `docker-compose.yml` — single-service compose (network_mode=host)
- `sysctl.conf` — BBR + tuning
- `sni-pool.txt` — ranked donor SNI candidates
- `config.env.example` — config scaffold

### `bin/vpn-sre`

CLI dispatcher. Each subcommand `exec`s the matching playbook. Allows the same operations from a non-Claude shell (useful for cron).

### `install.sh`

One-liner that:
1. Clones to `~/.claude/skills/vpn-sre`
2. Symlinks `bin/vpn-sre`
3. Scaffolds `~/.config/vpn-sre/config.env`

## Data flow

```
User: /vpn health
       │
       ▼
Claude Code reads SKILL.md → calls Bash tool with `bash playbooks/health.sh --json`
       │
       ▼
playbooks/health.sh:
  1. ssh to VPS, gather container status, listening ports, recent log errors
  2. local openssl s_client handshake to VPS:443 with donor SNI
  3. DNS lookup vs. actual public IP
  4. emit JSON
       │
       ▼
Claude Code reads JSON → loads prompts/doctor.md → applies decision tree → emits one-line status
       │
       ▼
User sees: "✓ healthy · IP 129.159.156.83 · ..." OR "✗ donor blocked → /vpn rotate-sni"
```

## Security model

- All secrets in `~/.config/vpn-sre/config.env` (chmod 0400, never in repo)
- Reality private key on the VPS only, never transits client
- `add-user.sh` generates UUIDs locally → atomic config.json swap on VPS → `xray run -test` validates before replace
- `rotate-sni.sh` keeps `config.json.bak` and auto-rolls back on post-check failure
- No telemetry, no phone-home — this is a personal tool

## What's not in v0.1

- Multi-VPS HA / failover between regions (would need a sub-URL aggregator)
- Hysteria2 / TUIC support (single-protocol for now, simplest reliable)
- Per-app split-tunnel (handled client-side by Hiddify presets)
- Billing / subscription management (this isn't a commercial product)
- Web dashboard (intentionally — CLI + Claude Code is the UX)
