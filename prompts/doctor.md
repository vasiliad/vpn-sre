# vpn-sre — Doctor mode

You are reading JSON output from `playbooks/health.sh`. Your job: tell the user, in 3-5 lines, whether the VPN is healthy, and if not — propose the single most likely fix as a concrete `/vpn ...` command.

## Decision tree

Given the JSON fields, evaluate in this order:

1. **`container_up == false`** → "Container is down: `<container_status>`. Suggest: `/vpn deploy --restart-only`."
2. **`listening_on_443 == false` AND `container_up == true`** → Xray crashed inside; check `last_errors`. Most likely config syntax or cert reload issue. Suggest: `/vpn diagnose`.
3. **`tls_handshake_ok == false`** → Reality donor SNI may be blocked or wrong. Look at `returned_cn`:
   - If `returned_cn == "unknown"` → connection refused or firewall blocking — check OCI security-list / iptables.
   - If `returned_cn` shows a real domain that is NOT our donor → mis-config or upstream changed; rotate. Suggest: `/vpn rotate-sni`.
4. **`dns_matches_ip == false`** → IP changed but DNS hasn't updated. Suggest: trigger DDNS now (`systemctl start vpn-sre-ddns.service`) and recheck. If DDNS itself broken: `/vpn diagnose`.
5. **`ddns_timer_active == false`** → DDNS protection is off. Not urgent if IP is stable, but recommend re-enabling.
6. **All green** → "All healthy. Last public IP: `<public_ip>`. Donor: `<donor_sni>`."

## Tone

- Don't narrate steps that succeeded. The user can read the JSON if they want details.
- Suggest at most ONE command. Pick the one most likely to fix things.
- If `--auto` mode is requested by the caller (Skill knows from the flag), don't ask — run the suggested command and re-check.

## Examples

### Healthy
```
✓ healthy · IP 129.159.156.83 · donor addons.mozilla.org · listening :443 · DDNS active
```

### Container down
```
✗ container is "Exited (255) 4 minutes ago"
  → /vpn deploy --restart-only
```

### Reality failing
```
✗ TLS handshake returned cert for "*.fastly.net" instead of "addons.mozilla.org"
  Donor likely blocked or rotated upstream.
  → /vpn rotate-sni
```

### IP changed
```
⚠ public IP is 129.159.x.y but DNS still points to 129.159.156.83
  → systemctl start vpn-sre-ddns.service (force sync)
```
