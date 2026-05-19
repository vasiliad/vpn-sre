#!/usr/bin/env bash
# rotate-ip.sh — reserve a new ephemeral public IP on Oracle Cloud and reassign.
# Only meaningful on OCI (configurable for other providers later).
# After IP change, DDNS will pick it up automatically (5min) or you can force it.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$SCRIPT_DIR/_lib.sh"
load_config

: "${VPN_SRE_OCI_PROFILE:?OCI profile not configured — set VPN_SRE_OCI_PROFILE in config.env}"
INSTANCE_NAME="${VPN_SRE_OCI_INSTANCE_NAME:-${VPN_SRE_SSH_HOST}}"

OLD_IP=$(curl -s --max-time 5 https://api.ipify.org < /dev/null) || OLD_IP="unknown"

python3 <<PY
import oci, sys, time, json
config = oci.config.from_file(profile_name="$VPN_SRE_OCI_PROFILE")
compute = oci.core.ComputeClient(config)
net = oci.core.VirtualNetworkClient(config)
compartment = config["tenancy"]

# Find instance
instances = compute.list_instances(compartment_id=compartment, lifecycle_state="RUNNING").data
target = None
for i in instances:
    if i.display_name.lower() == "$INSTANCE_NAME".lower():
        target = i; break
if not target:
    print(json.dumps({"success": False, "reason": "instance not found", "looked_for": "$INSTANCE_NAME"})); sys.exit(1)

vnic_atts = compute.list_vnic_attachments(compartment_id=compartment, instance_id=target.id).data
primary_vnic = next(va for va in vnic_atts if va.vnic_id)
vnic = net.get_vnic(primary_vnic.vnic_id).data

# Find public IP attached
priv_ips = net.list_private_ips(vnic_id=vnic.id).data
primary_priv = next(p for p in priv_ips if p.is_primary)
try:
    pub_ip = net.get_public_ip_by_private_ip_id(oci.core.models.GetPublicIpByPrivateIpIdDetails(private_ip_id=primary_priv.id)).data
    old_ip_addr = pub_ip.ip_address
    if pub_ip.lifetime == "EPHEMERAL":
        net.delete_public_ip(pub_ip.id)
        time.sleep(8)
except Exception as e:
    old_ip_addr = "unknown"

# Reserve new ephemeral and attach to primary private IP
new_pub = net.create_public_ip(oci.core.models.CreatePublicIpDetails(
    compartment_id=compartment,
    lifetime="EPHEMERAL",
    private_ip_id=primary_priv.id,
    display_name="vpn-sre rotated " + time.strftime("%Y%m%d-%H%M%S")
)).data
new_ip_addr = new_pub.ip_address
print(json.dumps({"success": True, "old_ip": old_ip_addr, "new_ip": new_ip_addr}))
PY
RC=$?

if [[ $RC -ne 0 ]]; then
    json_emit success "false" reason "oci-error"
    exit 1
fi

NEW_IP_LINE=$(tail -1 /dev/stdin 2>/dev/null || true)
# stdout of python was the JSON, we've already printed it; just emit it again from a fresh check:
sleep 5
ACTUAL_NEW=$(curl -s --max-time 8 https://api.ipify.org < /dev/null || echo "unknown")

# Trigger DDNS now (don't wait 5min)
ssh_run 'sudo systemctl start vpn2026-ddns.service 2>/dev/null || sudo systemctl start vpn-sre-ddns.service 2>/dev/null || true'

json_emit \
    old_ip "$OLD_IP" \
    new_ip "$ACTUAL_NEW" \
    ddns_triggered "true"
