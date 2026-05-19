# Installing vpn-sre

## Prerequisites

- A clean Ubuntu 22.04 or 24.04 VPS with SSH access (root or sudo-capable user)
- A domain you control, registered with Cloudflare
- [Claude Code](https://claude.com/claude-code) installed on your local machine
- `git`, `python3`, `ssh` on your local machine

## One-liner

```bash
curl -fsSL https://raw.githubusercontent.com/vasiliad/vpn-sre/main/install.sh | sh
```

The installer:
1. Clones the repo into `~/.claude/skills/vpn-sre`
2. Symlinks `bin/vpn-sre` into `~/.local/bin/`
3. Scaffolds `~/.config/vpn-sre/config.env` (you fill in the values)

## Manual install

```bash
git clone https://github.com/vasiliad/vpn-sre ~/.claude/skills/vpn-sre
ln -s ~/.claude/skills/vpn-sre/bin/vpn-sre ~/.local/bin/vpn-sre
chmod +x ~/.claude/skills/vpn-sre/bin/vpn-sre ~/.claude/skills/vpn-sre/playbooks/*.sh
pip3 install --user 'qrcode[pil]'      # for QR generation
~/.local/bin/vpn-sre install            # creates ~/.config/vpn-sre/config.env
chmod 0400 ~/.config/vpn-sre/config.env
```

## Configure

Edit `~/.config/vpn-sre/config.env` with your real values:

```env
VPN_SRE_SSH_USER=ubuntu
VPN_SRE_SSH_HOST=129.159.156.83      # or vpn.yourdomain.com
VPN_SRE_SSH_KEY=~/.ssh/id_ed25519     # or your provider-issued key
VPN_SRE_DOMAIN=vpn.yourdomain.com

VPN_SRE_CF_TOKEN=cfut_xxxxxxxxxxxxx   # Cloudflare API token with Zone DNS:Edit
VPN_SRE_CF_ZONE_ID=xxxxxxxxxxxxxxxxxx
VPN_SRE_CF_RECORD_ID=                  # Leave blank, deploy.sh will fill it after creating the A-record

VPN_SRE_OCI_PROFILE=DEFAULT            # only needed for /vpn rotate-ip on Oracle Cloud
```

Get Cloudflare values:
- `CF_TOKEN`: https://dash.cloudflare.com/profile/api-tokens → "Create Token" → "Edit zone DNS" template
- `CF_ZONE_ID`: your domain → Overview page → API section (right column)

## First-time deploy

After `config.env` is set:

```bash
vpn-sre deploy --provider=oracle-free   # or --provider=generic
```

This will SSH to the VPS, install Docker, generate Reality keys, pick a donor SNI via canary, create the Cloudflare A-record, and print your first `vless://` URL + QR.

Add it to Hiddify Next (or any VLESS+Reality client), and you're online.

## Inside Claude Code

Once installed, restart Claude Code (or run `claude --reload-skills`). The skill should appear automatically as `/vpn`.

Try:

```
/vpn health
```

If you get JSON back with `tls_handshake_ok: true` — you're done.

## Uninstall

```bash
rm -rf ~/.claude/skills/vpn-sre
rm -f ~/.local/bin/vpn-sre
rm -rf ~/.config/vpn-sre
```

On the VPS:

```bash
ssh user@vps 'cd /opt/xray && sudo docker compose down -v && sudo rm -rf /opt/xray /usr/local/share/xray /etc/vpn-sre /opt/vpn-sre'
ssh user@vps 'sudo systemctl disable --now vpn-sre-ddns.timer 2>/dev/null; sudo rm -f /etc/systemd/system/vpn-sre-ddns.{service,timer} /etc/sysctl.d/99-vpn-sre.conf'
```
