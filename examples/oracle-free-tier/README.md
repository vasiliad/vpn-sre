# Example: Oracle Always-Free Tier

This is the reference deployment vpn-sre was first proven against.

## Why Oracle Always-Free

- **Free forever** (not a trial). Two AMD VMs (1/8 OCPU, ~1 GB RAM) + an ARM A1.Flex up to 4 OCPU / 24 GB RAM, total across both architectures.
- The ARM instance (`VM.Standard.A1.Flex`) is what we want for an Xray node — 4 OCPUs and 24 GB RAM is overkill for a family VPN.
- Multi-region: pick the region closest to your users (Frankfurt for European users, Jerusalem for Eastern European, etc.). Avoid sanctioned regions per your jurisdiction.

## Constraints

- **Ephemeral public IP** by default — it can change if you stop/start the instance. vpn-sre includes `ddns.py` + systemd timer to keep your Cloudflare A-record synced automatically (every 5 min).
- **Security list** — Oracle's stateful firewall is in front of the OS firewall. `deploy.sh --provider=oracle-free` opens 443/tcp via OCI API.

## Setup steps

1. **Create an Always-Free tenant**: https://www.oracle.com/cloud/free/
2. **Launch an ARM A1.Flex instance** with Ubuntu 22.04 or 24.04 ARM image. Note the public IP.
3. **Set up OCI Python SDK** locally: `pip install oci`, then `~/.oci/config` per [OCI docs](https://docs.oracle.com/iaas/Content/API/Concepts/sdkconfig.htm). Profile name → `DEFAULT` (or whatever you put in `VPN_SRE_OCI_PROFILE`).
4. **Create the Cloudflare A-record manually first time** (deploy.sh expects it to exist; will fill in `RECORD_ID` automatically in v0.2).
5. **Fill `~/.config/vpn-sre/config.env`** with SSH details + CF token + OCI profile.
6. **Run** `vpn-sre deploy --provider=oracle-free`

That's it. About 90 seconds from `deploy` invocation to first vless URL printed.

## What you'll see on the VPS

```
/opt/xray/
├── config.json              # active Xray config
├── config.json.bak          # last known-good (before rotate-sni)
├── docker-compose.yml
├── .reality_public.txt      # cached so add-user.sh can build vless URLs without re-running x25519
└── .donor_sni.txt           # cached current donor

/usr/local/share/xray/
├── geosite.dat              # 68 MB — RU split-tunnel rules
└── geoip.dat                # 21 MB

/etc/sysctl.d/99-vpn-sre.conf  # BBR + buffer tuning
/etc/systemd/system/vpn-sre-ddns.{service,timer}
/opt/vpn-sre/ddns.py
/etc/vpn-sre/ddns.env (0400)  # CF credentials for DDNS
```

Container: single `xray` container, `network_mode: host`, `restart: unless-stopped`.

## Real-world numbers

From the original test deployment (Jerusalem ARM A1.Flex, 4 OCPU / 24 GB):

| Metric | Value |
|---|---|
| Cold deploy time (deploy.sh start → first vless URL) | ~85 sec |
| Memory in use (Xray) | ~30 MB |
| Bandwidth lama → Cloudflare speedtest | 320 Mbps |
| TLS handshake latency (Moscow → Jerusalem, mobile) | ~95 ms |
| TLS handshake latency (Moscow → Jerusalem, home wifi) | ~85 ms |

## Cost

$0/month (Always-Free), forever. The only thing that costs money is a domain (~$10/year if you don't have one yet).
