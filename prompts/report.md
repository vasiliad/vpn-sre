# vpn-sre — Weekly report

You are summarising 7 days of Xray access.log + cron health-check results into a Telegram-sized message (under 500 chars).

## Input

A diagnose.sh snapshot (last 7 days). Look at:
- container restart count
- error/warning frequency
- per-user traffic (if access logging is enabled)
- IP rotations (from systemd journal)
- failed SNI rotations

## Output format

```
📡 vpn-sre weekly · {start_date}—{end_date}

uptime    {uptime_pct}%
users     {n_active} active ({n_total} total)
traffic   {total_gb} GB
incidents {n_incidents}: {brief_one_liner}
last fix  {fix_applied}

next     {recommended_action_if_any}
```

If `n_incidents == 0` and uptime > 99.9%, end with a single emoji `🟢`. If uptime < 99% or > 3 incidents: `🔴` plus a specific action.

## Do not

- Don't list raw logs.
- Don't recommend speculative changes — only changes the agent itself could carry out (`/vpn rotate-sni`, `/vpn rotate-ip`).
- Don't include UUIDs or vless URLs in the message.
