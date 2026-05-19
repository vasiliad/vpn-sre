#!/usr/bin/env bash
# diagnose.sh — gather diagnostic data for LLM (or human) analysis.
# Usage:
#   ./diagnose.sh                  # full system snapshot
#   ./diagnose.sh --user=<email>   # focus on one user's access.log entries
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$SCRIPT_DIR/_lib.sh"
load_config

USER_FILTER=""
for arg in "$@"; do
    case "$arg" in
        --user=*) USER_FILTER="${arg#--user=}" ;;
    esac
done

# Gather everything in one SSH call
remote=$(ssh_run "set +e
echo '===UPTIME==='
uptime
echo '===CONTAINER==='
sudo docker ps --filter name=xray --format 'table {{.Names}}\t{{.Status}}\t{{.RunningFor}}'
echo '===RESOURCE==='
free -h | head -2
df -h / | tail -1
echo '===LISTEN==='
sudo ss -tlnp | grep -E ':(443|22)' | head -10
echo '===SYSCTL_BBR==='
sysctl net.ipv4.tcp_congestion_control net.core.default_qdisc
echo '===IPTABLES_443==='
sudo iptables -L INPUT -n 2>/dev/null | grep -E 'dpt:443|policy' | head -5
echo '===XRAY_LOGS_LAST_50==='
sudo docker logs --tail=50 xray 2>&1 | tail -50
echo '===XRAY_LOGS_ERRORS==='
sudo docker logs xray 2>&1 | grep -iE 'error|fail|denied|reject' | tail -10 || echo 'none'
echo '===USER_ACCESS==='
if [[ -n '$USER_FILTER' ]]; then
    sudo docker exec xray sh -c 'cat /var/log/xray/access.log 2>/dev/null || echo no-access-log' | grep -F '$USER_FILTER' | tail -20 || echo no-matches
else
    echo skipped-no-user-filter
fi
echo '===DDNS_LAST==='
sudo journalctl -u vpn2026-ddns.service -u vpn-sre-ddns.service --no-pager -n 3 2>&1 | tail -3
")

json_emit \
    snapshot "\"$(printf '%s' "$remote" | python3 -c 'import sys, json; print(json.dumps(sys.stdin.read()))' | sed 's/^"//;s/"$//')\""
