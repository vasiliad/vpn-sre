#!/usr/bin/env bash
# rotate-sni.sh — probe donor SNI candidates, pick the best, apply or just report.
# Usage:
#   ./rotate-sni.sh                 # full rotation: probe all, apply winner, rollback on fail
#   ./rotate-sni.sh --canary-only   # probe only, print JSON list, don't change anything
#   ./rotate-sni.sh --candidate=<sni>  # apply this specific SNI (still post-checked)
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$SCRIPT_DIR/_lib.sh"
load_config

CANARY_ONLY=false
SPECIFIC=""
for arg in "$@"; do
    case "$arg" in
        --canary-only) CANARY_ONLY=true ;;
        --candidate=*) SPECIFIC="${arg#--candidate=}" ;;
        *) log "unknown arg: $arg"; exit 2 ;;
    esac
done

POOL_FILE="$SCRIPT_DIR/../templates/sni-pool.txt"
[[ -f "$POOL_FILE" ]] || { log "sni-pool.txt not found at $POOL_FILE"; exit 2; }

# Build candidate list
if [[ -n "$SPECIFIC" ]]; then
    candidates=("$SPECIFIC")
else
    mapfile -t candidates < <(grep -vE '^\s*(#|$)' "$POOL_FILE")
fi

# Probe each: TCP connect + TLS handshake. We're probing the donor's REAL endpoint
# (not our VPS) because we want to know "does Reality on this donor still pass TSPU".
results_json="["
first=1
best_sni=""
best_latency=99999

for sni in "${candidates[@]}"; do
    log "probing $sni..."
    start=$(date +%s%3N)
    out=$(timeout 8 openssl s_client -connect "$sni:443" -servername "$sni" -alpn h2 </dev/null 2>/dev/null || true)
    end=$(date +%s%3N)
    latency=$((end - start))

    cn=$(printf '%s\n' "$out" | grep -m1 '^subject=' | sed 's/^subject=//; s/.*CN *= *//' | head -c 80)
    handshake_ok=false
    base="${sni#*.}"
    if [[ "$cn" == *"$base"* ]] || [[ "$cn" == *"$sni"* ]]; then
        handshake_ok=true
    fi

    [[ $first -eq 1 ]] && first=0 || results_json+=","
    results_json+="{\"sni\":\"$sni\",\"latency_ms\":$latency,\"handshake_ok\":$handshake_ok,\"cn\":\"$cn\"}"

    if [[ "$handshake_ok" == "true" && $latency -lt $best_latency ]]; then
        best_sni="$sni"
        best_latency=$latency
    fi
done
results_json+="]"

if [[ -z "$best_sni" ]]; then
    json_emit \
        success "false" \
        reason "all-candidates-failed" \
        results "$results_json"
    exit 1
fi

if [[ "$CANARY_ONLY" == "true" ]]; then
    json_emit \
        canary_only "true" \
        best_sni "$best_sni" \
        best_latency_ms "$best_latency" \
        results "$results_json"
    exit 0
fi

# Apply: read current config, swap dest + serverNames, validate, restart with rollback
log "applying $best_sni to /opt/xray/config.json"
ssh_run "set -e
sudo cp /opt/xray/config.json /opt/xray/config.json.bak
sudo python3 -c \"
import json
with open('/opt/xray/config.json') as f:
    cfg = json.load(f)
inbound = next(i for i in cfg['inbounds'] if i.get('protocol') == 'vless')
rs = inbound['streamSettings']['realitySettings']
old = rs['serverNames'][0]
rs['dest'] = '$best_sni:443'
rs['serverNames'] = ['$best_sni']
with open('/opt/xray/config.json.new', 'w') as f:
    json.dump(cfg, f, indent=2)
print('old=' + old + ' new=$best_sni')
\"
sudo docker exec xray xray run -test -c /etc/xray/config.json 2>&1 | tail -3 || true
sudo mv /opt/xray/config.json.new /opt/xray/config.json
sudo docker compose -f /opt/xray/docker-compose.yml restart xray
sleep 3
# Post-check: handshake to OUR server with new SNI must return that donor's cert
out=\$(timeout 8 openssl s_client -connect 127.0.0.1:443 -servername $best_sni </dev/null 2>/dev/null || true)
cn=\$(echo \"\$out\" | grep -m1 '^subject=' | sed 's/^subject=//; s/.*CN *= *//' | head -c 80)
base='${best_sni#*.}'
if [[ \"\$cn\" == *\"\$base\"* ]] || [[ \"\$cn\" == *'$best_sni'* ]]; then
    echo POST_CHECK_OK
else
    echo POST_CHECK_FAILED rolling-back
    sudo mv /opt/xray/config.json.bak /opt/xray/config.json
    sudo docker compose -f /opt/xray/docker-compose.yml restart xray
fi
" 2>&1 | tee /tmp/vpn-sre-rotate-sni.log

if grep -q POST_CHECK_OK /tmp/vpn-sre-rotate-sni.log; then
    json_emit \
        success "true" \
        new_sni "$best_sni" \
        latency_ms "$best_latency" \
        results "$results_json"
else
    json_emit \
        success "false" \
        reason "post-check-failed-rolled-back" \
        attempted_sni "$best_sni" \
        results "$results_json"
    exit 1
fi
