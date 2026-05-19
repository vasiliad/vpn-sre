#!/usr/bin/env bash
# health.sh — read-only health check of the VPN node. Emits one JSON line.
# Usage: ./health.sh [--json]   (json is the default; --human prints summary)
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=_lib.sh
. "$SCRIPT_DIR/_lib.sh"
load_config

MODE=json
[[ "${1:-}" == "--human" ]] && MODE=human

# 1) Container status + port :443 listen + process name
remote_out=$(ssh_run 'set +e
echo "===CONTAINER==="
sudo docker ps --filter name=xray --format "{{.Status}}" 2>/dev/null
echo "===LISTEN==="
sudo ss -tlnp 2>/dev/null | awk "/:443[[:space:]]/{print \$0; found=1} END{if(!found) print \"NONE\"}"
echo "===LAST_LOGS==="
sudo docker logs --tail=20 xray 2>&1 | grep -iE "error|warning|fail" | tail -5 || true
echo "===PUBLIC_IP==="
curl -s --max-time 5 https://api.ipify.org || echo "ipify_failed"
' 2>/dev/null || true)

container_status=$(printf '%s\n' "$remote_out" | awk '/^===CONTAINER===/{f=1;next} /^===/{f=0} f' | head -1)
listen_line=$(printf '%s\n' "$remote_out" | awk '/^===LISTEN===/{f=1;next} /^===/{f=0} f' | head -1)
last_errors=$(printf '%s\n' "$remote_out" | awk '/^===LAST_LOGS===/{f=1;next} /^===/{f=0} f' | tr '\n' ';' | head -c 500)
public_ip=$(printf '%s\n' "$remote_out" | awk '/^===PUBLIC_IP===/{f=1;next} /^===/{f=0} f' | head -1)

container_up=false
[[ "$container_status" =~ ^Up ]] && container_up=true

listening_on_443=false
[[ "$listen_line" =~ :443 ]] && [[ "$listen_line" != "NONE" ]] && listening_on_443=true

# 2) End-to-end TLS handshake from local side, expecting donor cert
tls_ok=false
returned_cn="unknown"
returned_issuer="unknown"
donor_sni="${VPN_SRE_DONOR_SNI:-addons.mozilla.org}"
if [[ "$listening_on_443" == "true" ]]; then
    tls_out=$(timeout 10 openssl s_client -connect "$VPN_SRE_SSH_HOST:443" -servername "$donor_sni" -alpn h2 </dev/null 2>/dev/null || true)
    returned_cn=$(printf '%s\n' "$tls_out" | grep -m1 '^subject=' | sed 's/^subject=//; s/.*CN *= *//' | head -c 100)
    returned_issuer=$(printf '%s\n' "$tls_out" | grep -m1 '^issuer=' | sed 's/^issuer=//' | head -c 100)
    # Heuristic: if returned CN contains the donor SNI hostname (or a wildcard match), TLS-handshake OK
    donor_base="${donor_sni#*.}"
    if [[ "$returned_cn" == *"$donor_base"* ]] || [[ "$returned_cn" == *"$donor_sni"* ]]; then
        tls_ok=true
    fi
fi

# 3) DNS resolution matches actual public IP
dns_ip=$(getent hosts "${VPN_SRE_DOMAIN:-$VPN_SRE_SSH_HOST}" 2>/dev/null | awk 'NR==1{print $1}' || true)
dns_matches=false
[[ -n "$dns_ip" && "$dns_ip" == "$public_ip" ]] && dns_matches=true

# 4) DDNS systemd timer (if exists)
ddns_timer_active=false
ddns_check=$(ssh_run 'systemctl is-active vpn2026-ddns.timer 2>/dev/null || systemctl is-active vpn-sre-ddns.timer 2>/dev/null || echo inactive' 2>/dev/null || echo inactive)
[[ "$ddns_check" == "active" ]] && ddns_timer_active=true

if [[ "$MODE" == "human" ]]; then
    echo "container:      $container_status"
    echo "listening:443:  $listening_on_443"
    echo "tls_handshake:  $tls_ok (donor returned CN: $returned_cn)"
    echo "public_ip:      $public_ip"
    echo "dns_resolves:   $dns_ip"
    echo "dns_matches:    $dns_matches"
    echo "ddns_timer:     $ddns_timer_active"
    echo "recent_errors:  $last_errors"
else
    json_emit \
        container_up "$container_up" \
        container_status "$container_status" \
        listening_on_443 "$listening_on_443" \
        tls_handshake_ok "$tls_ok" \
        donor_sni "$donor_sni" \
        returned_cn "$returned_cn" \
        returned_issuer "$returned_issuer" \
        public_ip "$public_ip" \
        dns_resolves_to "$dns_ip" \
        dns_matches_ip "$dns_matches" \
        ddns_timer_active "$ddns_timer_active" \
        last_errors "$last_errors"
fi
