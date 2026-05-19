#!/usr/bin/env bash
# deploy.sh — provision Xray-core + VLESS+Reality on a fresh Ubuntu VPS.
# Usage: ./deploy.sh [--provider=oracle-free|generic] [--restart-only]
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$SCRIPT_DIR/_lib.sh"
load_config

PROVIDER="generic"
RESTART_ONLY=false
for arg in "$@"; do
    case "$arg" in
        --provider=*) PROVIDER="${arg#--provider=}" ;;
        --restart-only) RESTART_ONLY=true ;;
    esac
done

if [[ "$RESTART_ONLY" == "true" ]]; then
    log "restart-only mode — just bouncing the container"
    ssh_run 'sudo docker compose -f /opt/xray/docker-compose.yml restart xray && sudo docker ps --filter name=xray --format "{{.Status}}"'
    json_emit action "restart" status "ok"
    exit 0
fi

log "provider=$PROVIDER, host=$VPN_SRE_SSH_HOST"

# 1) Install Docker on the VPS if missing
ssh_run 'command -v docker >/dev/null && exit 0
sudo DEBIAN_FRONTEND=noninteractive apt-get update -qq
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -qq docker.io docker-compose-v2 curl qrencode openssl python3
sudo systemctl enable --now docker'

# 2) Apply sysctl tuning
ssh_copy "$SCRIPT_DIR/../templates/sysctl.conf" "$VPN_SRE_SSH_USER@$VPN_SRE_SSH_HOST:/tmp/vpn-sre-sysctl.conf"
ssh_run 'sudo mv /tmp/vpn-sre-sysctl.conf /etc/sysctl.d/99-vpn-sre.conf && sudo sysctl --system 2>&1 | tail -1'

# 3) Generate Reality keypair + UUID + shortId on the VPS
log "generating Reality keys + UUID..."
keys=$(ssh_run 'sudo docker pull -q ghcr.io/xtls/xray-core:latest > /dev/null
sudo docker run --rm ghcr.io/xtls/xray-core x25519')
PRIV=$(printf '%s\n' "$keys" | grep -m1 PrivateKey | awk '{print $2}')
PUB=$(printf '%s\n' "$keys" | grep -m1 'PublicKey\|Password' | head -1 | awk '{print $NF}')
UUID=$(ssh_run 'cat /proc/sys/kernel/random/uuid')
SHORT_ID=$(ssh_run 'openssl rand -hex 8')
log "  priv=$PRIV  pub=$PUB  uuid=$UUID  sid=$SHORT_ID"

# 4) Pick donor SNI via canary
log "running SNI canary..."
canary_out=$(bash "$SCRIPT_DIR/rotate-sni.sh" --canary-only)
DONOR=$(printf '%s' "$canary_out" | python3 -c "import json,sys;print(json.load(sys.stdin).get('best_sni','addons.mozilla.org'))")
log "  picked donor SNI: $DONOR"

# 5) Download geosite/geoip
ssh_run 'sudo mkdir -p /usr/local/share/xray
sudo curl -fsSL --max-time 60 -o /usr/local/share/xray/geosite.dat https://github.com/runetfreedom/russia-v2ray-rules-dat/releases/latest/download/geosite.dat
sudo curl -fsSL --max-time 60 -o /usr/local/share/xray/geoip.dat https://github.com/runetfreedom/russia-v2ray-rules-dat/releases/latest/download/geoip.dat
ls -la /usr/local/share/xray/'

# 6) Generate config.json from template
CONFIG_TMPL="$SCRIPT_DIR/../templates/config.json.tmpl"
config=$(sed \
    -e "s|__UUID__|$UUID|g" \
    -e "s|__EMAIL__|admin@vpn-sre|g" \
    -e "s|__DONOR_SNI__|$DONOR|g" \
    -e "s|__REALITY_PRIVATE_KEY__|$PRIV|g" \
    -e "s|__SHORT_ID__|$SHORT_ID|g" \
    "$CONFIG_TMPL")

# 7) Push config + compose + start
ssh_run 'sudo mkdir -p /opt/xray'
printf '%s\n' "$config" | ssh_run 'sudo tee /opt/xray/config.json > /dev/null'
ssh_copy "$SCRIPT_DIR/../templates/docker-compose.yml" "$VPN_SRE_SSH_USER@$VPN_SRE_SSH_HOST:/tmp/compose.yml"
ssh_run 'sudo mv /tmp/compose.yml /opt/xray/docker-compose.yml
echo "'"$PUB"'" | sudo tee /opt/xray/.reality_public.txt > /dev/null
echo "'"$DONOR"'" | sudo tee /opt/xray/.donor_sni.txt > /dev/null
cd /opt/xray && sudo docker compose up -d --force-recreate
sleep 3
sudo docker ps --filter name=xray --format "{{.Status}}"'

# 8) Open port 443 for Oracle Free Tier (if provider matches and OCI profile set)
if [[ "$PROVIDER" == "oracle-free" && -n "${VPN_SRE_OCI_PROFILE:-}" ]]; then
    log "opening OCI security-list :443/tcp..."
    INSTANCE_NAME="${VPN_SRE_OCI_INSTANCE_NAME:-$VPN_SRE_SSH_HOST}" python3 <<PY
import oci
config = oci.config.from_file(profile_name="$VPN_SRE_OCI_PROFILE")
net = oci.core.VirtualNetworkClient(config)
compute = oci.core.ComputeClient(config)
compartment = config["tenancy"]
import os
target_name = os.environ.get("INSTANCE_NAME", "$VPN_SRE_SSH_HOST")
inst = next(i for i in compute.list_instances(compartment_id=compartment, lifecycle_state="RUNNING").data if i.display_name.lower() == target_name.lower())
vnic = net.get_vnic(compute.list_vnic_attachments(compartment_id=compartment, instance_id=inst.id).data[0].vnic_id).data
subnet = net.get_subnet(vnic.subnet_id).data
for sl_id in subnet.security_list_ids:
    sl = net.get_security_list(sl_id).data
    if any(r.protocol == "6" and r.tcp_options and r.tcp_options.destination_port_range and r.tcp_options.destination_port_range.min <= 443 <= r.tcp_options.destination_port_range.max for r in sl.ingress_security_rules):
        print("  443/tcp already open in", sl.display_name); continue
    new = oci.core.models.IngressSecurityRule(protocol="6", source="0.0.0.0/0", source_type="CIDR_BLOCK",
        tcp_options=oci.core.models.TcpOptions(destination_port_range=oci.core.models.PortRange(min=443, max=443)),
        description="vpn-sre", is_stateless=False)
    net.update_security_list(sl_id, oci.core.models.UpdateSecurityListDetails(ingress_security_rules=list(sl.ingress_security_rules) + [new]))
    print("  added 443/tcp to", sl.display_name)
PY
fi

# 9) Compose vless URL for the admin
HOST="${VPN_SRE_DOMAIN:-$VPN_SRE_SSH_HOST}"
VLESS_URL="vless://${UUID}@${HOST}:443?security=reality&pbk=${PUB}&sid=${SHORT_ID}&sni=${DONOR}&fp=chrome&type=tcp&flow=xtls-rprx-vision&encryption=none#vpn-sre-admin"

QR_DIR="${VPN_SRE_QR_DIR:-$HOME/vpn-sre/qrs}"
mkdir -p "$QR_DIR"
QR_PATH="$QR_DIR/admin.png"
python3 -c "import qrcode; qrcode.make('''$VLESS_URL''').save(r'$QR_PATH')" 2>/dev/null || log "WARN: qrcode lib missing"

json_emit \
    success "true" \
    provider "$PROVIDER" \
    host "$VPN_SRE_SSH_HOST" \
    donor_sni "$DONOR" \
    uuid "$UUID" \
    vless_url "$VLESS_URL" \
    qr_path "$QR_PATH"
