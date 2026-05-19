# vpn-sre

> Claude Code SRE for your personal VPN.
> One agent that deploys, monitors, diagnoses, and self-heals your own VLESS+Reality VPN.

[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)
[![Claude Code Skill](https://img.shields.io/badge/Claude%20Code-Skill-blue)](SKILL.md)
[![Status](https://img.shields.io/badge/status-alpha-orange)]()

**Stop being your own pager.** Run your own VPN on free-tier hardware (Oracle Always-Free / Hetzner / generic VPS) and let an LLM agent be the SRE that watches it, fixes it when it breaks, and onboards new users — all from inside Claude Code.

---

## What it does

Five commands inside Claude Code, each backed by a deterministic bash playbook + LLM analysis:

| Command | What it does |
|---|---|
| `/vpn deploy <provider>` | Provision Xray-core + VLESS+Reality+Vision on a fresh Ubuntu VPS. Generates Reality keys, picks a working donor SNI, returns the first `vless://` link. |
| `/vpn health` | Checks container, port :443, TLS-handshake, DNS, IP. If something is off — LLM reads logs and proposes a fix; with `--auto` it applies it. |
| `/vpn add-user <name>` | Adds a new client UUID to the live config, returns a QR code and the `vless://` URL. |
| `/vpn rotate-sni` | Tests donor-SNI candidates against canary, switches Reality to the best one. Rolls back on failure. |
| `/vpn rotate-ip` | Reserves a fresh ephemeral IP (Oracle Cloud API), updates Cloudflare A-record, verifies connectivity. |
| `/vpn diagnose "<symptom>"` | LLM doctor mode — Q&A by symptom, no domain expertise required from the user. |

Plus a cron-mode (`bin/vpn-sre cron-tick`) for daily auto-heal and weekly Telegram summary.

---

## Why this exists

The TSPU / DPI landscape in Russia (and similar regimes) requires:
- VLESS+Reality with carefully chosen donor SNI
- Periodic SNI / IP rotation when blocks land
- Health monitoring (16 KB freeze attack, mobile SNI whitelist)
- Fast onboarding for new household members

Existing tools either:
- assume you're a network engineer (`Xray-core` raw),
- or push you into a multi-component panel you don't need for 5 users (Remnawave, Marzban, 3X-UI),
- or are commercial black-boxes (NordVPN AI Threat Manager, ExpressVPN ML server selection).

**vpn-sre is the in-between**: deterministic scripts for everything that must work the same way every time, plus an LLM agent for the messy parts (reading logs, comparing alternatives, choosing what to do when canary says "blocked").

State of the art research (May 2026):
- Real-time LLM-driven DPI evasion → still vapor ([Amoeba RL agent](https://arxiv.org/abs/2310.20469) is research, not prod)
- Production-ready LLM pattern → **Claude Code Skills for deploy/rotation** ([Habr 1014170](https://habr.com/ru/articles/1014170/))
- Public open-source "Claude-managed personal VPN" before this repo: **none**

---

## Quick start

### Requirements

- A clean Ubuntu 22.04/24.04 VPS (Oracle Always-Free recommended — see [examples/oracle-free-tier](examples/oracle-free-tier))
- Cloudflare account + a domain in it (for DNS-only `vpn.yourdomain.com`)
- [Claude Code](https://claude.com/claude-code) installed locally
- `ssh`, `curl`, `python3` on your local machine

### Install

```bash
# One-liner
curl -fsSL https://raw.githubusercontent.com/vasiliad/vpn-sre/main/install.sh | sh

# Or manual
git clone https://github.com/vasiliad/vpn-sre ~/.claude/skills/vpn-sre
cp ~/.claude/skills/vpn-sre/bin/vpn-sre /usr/local/bin/
```

The installer:
1. Clones the repo into `~/.claude/skills/vpn-sre`
2. Symlinks `bin/vpn-sre` into `$PATH`
3. Walks you through a one-time `config.env` (SSH host, CF token, OCI profile if applicable)

### First deploy

```bash
# Inside Claude Code
/vpn deploy oracle-free
```

Or from any shell:

```bash
vpn-sre deploy oracle-free
```

The agent will:
1. SSH into your VPS, install Docker + Xray-core
2. Generate Reality x25519 keypair + UUID + short ID
3. Run a canary test against 8 candidate donor SNIs, pick the best
4. Apply OCI security-list / iptables ingress for :443
5. Create the Cloudflare DNS A record (DNS-only — Cloudflare proxy throttles VPN traffic to 16 KB in Russia)
6. Return your first `vless://` URL + QR

You import it into [Hiddify Next](https://github.com/hiddify/hiddify-app) (iOS / Android / Windows / macOS / Linux) and tap Connect.

---

## Architecture

```
┌─────────────────────────────────────────────────────────────────────┐
│  YOUR MACHINE (Claude Code)                                         │
│                                                                     │
│   /vpn <command>   →   vpn-sre Skill   →   playbooks/*.sh           │
│                              ↓                       ↓              │
│                         prompts/*.md           (deterministic       │
│                         (LLM analyzes JSON      bash, SSH,          │
│                          from playbooks)        idempotent)         │
│                                                                     │
└──────────────────────────────────┬──────────────────────────────────┘
                                   │ SSH
                                   ▼
┌─────────────────────────────────────────────────────────────────────┐
│  YOUR VPS (Oracle Free / Hetzner / generic Ubuntu 22.04+)           │
│                                                                     │
│   Docker → ghcr.io/xtls/xray-core:latest                            │
│            VLESS + Reality + Vision on :443                         │
│            geosite/geoip from runetfreedom/russia-v2ray-rules-dat   │
│            sysctl: BBR + fq + large buffers                         │
│                                                                     │
│   systemd timer → /opt/vpn-sre/ddns.py (5min)                       │
│                                                                     │
└─────────────────────────────────────────────────────────────────────┘
                                   │
                                   ▼
                          Cloudflare DNS (vpn.yourdomain.com, DNS-only)
```

Hybrid pattern: **bash for things that must be deterministic** (deploy, rotate, restart), **LLM for things that need judgement** (which SNI to pick next, what does this log mean, what should the user do).

---

## What this is NOT

- Not a Telegram-bot VPN reseller. There's no billing, no users-as-customers.
- Not a multi-node enterprise panel. One VPS, one config, one family.
- Not magic DPI evasion. Reality + sensible SNI choice does ~95% of the work; the LLM helps with the other 5%.
- Not a substitute for testing. If a censor rolls out a new block, the agent will tell you about it, but humans still iterate the playbook.

---

## Compared to

| | Marzban / Remnawave / 3X-UI | Raw Xray-core | vpn-sre |
|---|---|---|---|
| Setup time | 1-3 hours | 30-60 min | 5 min |
| Components | Panel + DB + Redis + node | Xray-core | Xray-core |
| Resource use | 500 MB - 2 GB RAM | ~30 MB | ~30 MB |
| Add user | Web UI form | Edit `config.json` + restart | `/vpn add-user wife` |
| Health monitoring | Panel dashboard | None | LLM-analyzed daily report |
| SNI rotation | Manual | Manual | `/vpn rotate-sni` with canary |
| Target audience | Commercial VPN reseller | Power-user | Family / friends |

---

## Contributing

Early-stage project. Issues, PRs, and "I made this work on $other_provider" reports very welcome.

License: MIT.

---

## Acknowledgements

- [XTLS/Xray-core](https://github.com/XTLS/Xray-core) — the engine
- [runetfreedom/russia-v2ray-rules-dat](https://github.com/runetfreedom/russia-v2ray-rules-dat) — geosite/geoip rules
- [Hiddify Next](https://github.com/hiddify/hiddify-app) — the client we recommend
- [Anthropic Claude Code](https://claude.com/claude-code) — the agent runtime
- [Habr 1014170](https://habr.com/ru/articles/1014170/) — the Skill pattern that inspired this
