#!/usr/bin/env bash
# Common helpers for all playbooks. Source this at top.
set -euo pipefail

VPN_SRE_CONFIG="${VPN_SRE_CONFIG:-$HOME/.config/vpn-sre/config.env}"

load_config() {
    if [[ ! -f "$VPN_SRE_CONFIG" ]]; then
        echo "ERROR: $VPN_SRE_CONFIG not found. Copy templates/config.env.example to ~/.config/vpn-sre/config.env" >&2
        exit 2
    fi
    perms=$(stat -c '%a' "$VPN_SRE_CONFIG" 2>/dev/null || stat -f '%Lp' "$VPN_SRE_CONFIG" 2>/dev/null || echo "")
    if [[ -n "$perms" && "$perms" != "400" && "$perms" != "600" ]]; then
        echo "ERROR: $VPN_SRE_CONFIG has perms $perms — chmod 0400 it." >&2
        exit 3
    fi
    set -a; . "$VPN_SRE_CONFIG"; set +a
    : "${VPN_SRE_SSH_USER:?missing}"
    : "${VPN_SRE_SSH_HOST:?missing}"
    : "${VPN_SRE_SSH_KEY:=$HOME/.ssh/id_ed25519}"
    SSH_OPTS=(-i "$VPN_SRE_SSH_KEY" -o BatchMode=yes -o ConnectTimeout=10 -o StrictHostKeyChecking=accept-new)
}

ssh_run() {
    ssh "${SSH_OPTS[@]}" "$VPN_SRE_SSH_USER@$VPN_SRE_SSH_HOST" "$@"
}

ssh_copy() {
    scp "${SSH_OPTS[@]}" "$@"
}

json_emit() {
    # json_emit key1 val1 key2 val2 ...  (vals quoted as strings)
    local out="{"
    local first=1
    while [[ $# -gt 0 ]]; do
        [[ $first -eq 1 ]] && first=0 || out+=","
        local k="$1"; local v="$2"; shift 2
        if [[ "$v" =~ ^(true|false|null|-?[0-9]+(\.[0-9]+)?)$ ]] || [[ "$v" =~ ^\[.*\]$ ]] || [[ "$v" =~ ^\{.*\}$ ]]; then
            out+="\"$k\":$v"
        else
            v=${v//\\/\\\\}; v=${v//\"/\\\"}; v=${v//$'\n'/\\n}
            out+="\"$k\":\"$v\""
        fi
    done
    out+="}"
    printf '%s\n' "$out"
}

log() { printf '[vpn-sre %s] %s\n' "$(basename "$0" .sh)" "$*" >&2; }
