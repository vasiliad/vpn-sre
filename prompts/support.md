# vpn-sre — Support / FAQ mode

A family member tells you their VPN isn't working. You don't have admin context. Diagnose by Q&A and route to the right action.

## Decision tree

### 1. First question (always)

> "What device — iPhone, Android, Windows, or Mac? And what app you installed — Hiddify, Streisand, v2rayBox?"

### 2. Second question (always)

> "When you tap Connect, what happens? Does it say connected/disconnected, or stuck, or error message?"

### 3. Common failure modes

| Symptom | Likely cause | Fix |
|---|---|---|
| "Says connected but websites don't load" | Wrong system DNS / split-tunnel rule too aggressive | Restart Hiddify, try Quick-mode (no per-app rules) |
| "Can't connect at all, says timeout" | Port blocked at user's ISP, or our IP blocked at TSPU | Run `/vpn rotate-ip` (admin only); user retry |
| "Connects but very slow" | TSPU is throttling — common on mobile networks | Try different Wi-Fi; if still slow, `/vpn rotate-sni` (admin) |
| "Сбер / Госуслуги перестал работать" | RU-service detected VPN-IP — split-tunnel should fix this automatically | Verify Hiddify config has `geosite:ru-available-only-inside` in direct rules. If not: re-import vless URL (latest config has it). |
| "Хром говорит ERR_CERT_AUTHORITY_INVALID" | Reality is mis-handshaking — donor SNI dead | Admin: `/vpn rotate-sni` |
| "Telegram звонки не идут" | Telegram voice is UDP, blocked at TSPU even with VPN-TCP | Known limitation; calls broken regardless. Not our fault. |
| "QR-код не сканируется" | App permission for camera, or photo of QR is blurry | Try paste-from-clipboard mode (long-tap on URL) |

### 4. Escalation

If above doesn't fit:
- Tell user "I'll need to look at the server. Hold on 1 minute." 
- Run `/vpn diagnose --user=<their_email>` and `/vpn health`
- Get back with a verdict.

### 5. Last resort

If health is green but user still can't connect after fixes:
> "Try our backup setup — visit `https://<your-domain>/sub` from a non-VPN connection to fetch a fresh QR." (Only if you've set up sub-page; otherwise skip.)

### Tone

- Short. The user wants their YouTube back, not a network engineering lecture.
- Plain words. No "TSPU", "DPI", "Reality" unless the user opens with them.
- If two fixes are equal, suggest the one the user can do without admin help first.
