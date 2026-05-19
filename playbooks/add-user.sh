#!/usr/bin/env bash
# add-user.sh <name> — add a new VLESS client to the server config and return vless:// + QR.
# Idempotent: if name already exists, returns the existing UUID+URL.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$SCRIPT_DIR/_lib.sh"
load_config

NAME="${1:?usage: add-user.sh <name>}"
SAFE_NAME=$(printf '%s' "$NAME" | tr -c 'A-Za-z0-9._-' '_')

# Fetch current config from server, parse JSON in Python
remote_config=$(ssh_run 'sudo cat /opt/xray/config.json')

# Use python3 to mutate JSON safely (jq isn't always available on Windows local side either)
result=$(python3 <<PY
import json, os, sys, uuid, secrets

cfg = json.loads("""$remote_config""")
inbound = next(i for i in cfg["inbounds"] if i.get("protocol") == "vless")
clients = inbound["settings"]["clients"]
email = "$SAFE_NAME@vpn-sre"

# Check existing
existing = next((c for c in clients if c.get("email") == email), None)
if existing:
    uid = existing["id"]
    added = False
else:
    uid = str(uuid.uuid4())
    clients.append({"id": uid, "email": email, "flow": "xtls-rprx-vision"})
    added = True

reality = inbound["streamSettings"]["realitySettings"]
public_key_env = os.environ.get("VPN_SRE_REALITY_PUBLIC_KEY", "")  # filled by deploy.sh
short_id = reality["shortIds"][0]
donor = reality["serverNames"][0]

out = {
    "uuid": uid,
    "name": "$NAME",
    "email": email,
    "added": added,
    "donor_sni": donor,
    "short_id": short_id,
    "new_config": json.dumps(cfg, indent=2),
}
print(json.dumps(out))
PY
)

UUID_NEW=$(printf '%s' "$result" | python3 -c "import json,sys;print(json.load(sys.stdin)['uuid'])")
ADDED=$(printf '%s' "$result" | python3 -c "import json,sys;print(json.load(sys.stdin)['added'])")
DONOR=$(printf '%s' "$result" | python3 -c "import json,sys;print(json.load(sys.stdin)['donor_sni'])")
SHORT_ID=$(printf '%s' "$result" | python3 -c "import json,sys;print(json.load(sys.stdin)['short_id'])")
NEW_CONFIG=$(printf '%s' "$result" | python3 -c "import json,sys;print(json.load(sys.stdin)['new_config'])")

# Fetch the public Reality key (stored in /opt/xray/.reality_public.txt by deploy.sh)
PUBLIC_KEY=$(ssh_run 'sudo cat /opt/xray/.reality_public.txt 2>/dev/null' || true)
if [[ -z "$PUBLIC_KEY" ]]; then
    log "WARN: /opt/xray/.reality_public.txt missing — vless link will have empty pbk. Run deploy.sh to fix."
fi

# If we actually added a new user, push config and restart
if [[ "$ADDED" == "True" ]]; then
    log "adding user $NAME (uuid=$UUID_NEW)"
    printf '%s\n' "$NEW_CONFIG" | ssh_run 'sudo tee /opt/xray/config.json.new > /dev/null && sudo docker exec xray xray run -test -c /etc/xray/config.json.new 2>&1 | tail -3 && sudo mv /opt/xray/config.json.new /opt/xray/config.json && sudo docker compose -f /opt/xray/docker-compose.yml restart xray'
else
    log "user $NAME already exists (uuid=$UUID_NEW), reusing"
fi

# Compose vless URL
HOST="${VPN_SRE_DOMAIN:-$VPN_SRE_SSH_HOST}"
VLESS_URL="vless://${UUID_NEW}@${HOST}:443?security=reality&pbk=${PUBLIC_KEY}&sid=${SHORT_ID}&sni=${DONOR}&fp=chrome&type=tcp&flow=xtls-rprx-vision&encryption=none#${SAFE_NAME}"

# Generate QR locally
QR_DIR="${VPN_SRE_QR_DIR:-$HOME/vpn-sre/qrs}"
mkdir -p "$QR_DIR"
QR_PATH="$QR_DIR/${SAFE_NAME}.png"
python3 -c "
import qrcode
qrcode.make('''$VLESS_URL''').save(r'$QR_PATH')
" 2>/dev/null || log "WARN: qrcode python lib not installed (pip install qrcode[pil]) — QR not generated"

json_emit \
    name "$NAME" \
    uuid "$UUID_NEW" \
    added "${ADDED,,}" \
    vless_url "$VLESS_URL" \
    qr_path "$QR_PATH" \
    donor_sni "$DONOR"
