#!/usr/bin/env bash
# vpn-sre installer — clones the repo into ~/.claude/skills/vpn-sre, symlinks bin.
# Usage: curl -fsSL https://raw.githubusercontent.com/vasiliad/vpn-sre/main/install.sh | sh
set -euo pipefail

REPO="${VPN_SRE_REPO:-https://github.com/vasiliad/vpn-sre.git}"
SKILLS_DIR="${HOME}/.claude/skills"
DEST="${SKILLS_DIR}/vpn-sre"
BIN_DIR="${VPN_SRE_BIN_DIR:-${HOME}/.local/bin}"

echo "==> Installing vpn-sre"
echo "    repo:  $REPO"
echo "    dest:  $DEST"
echo "    bin:   $BIN_DIR/vpn-sre"
echo

mkdir -p "$SKILLS_DIR" "$BIN_DIR"

if [[ -d "$DEST/.git" ]]; then
    echo "==> updating existing clone"
    git -C "$DEST" pull --ff-only
else
    echo "==> cloning"
    git clone --depth=1 "$REPO" "$DEST"
fi

chmod +x "$DEST/bin/vpn-sre" "$DEST"/playbooks/*.sh
ln -sf "$DEST/bin/vpn-sre" "$BIN_DIR/vpn-sre"

case ":$PATH:" in
    *":$BIN_DIR:"*) ;;
    *) echo
       echo "⚠  $BIN_DIR is not on \$PATH. Add this to your shell rc:"
       echo "    export PATH=\"$BIN_DIR:\$PATH\""
       ;;
esac

echo
echo "==> Python deps for QR generation"
if command -v pip3 >/dev/null; then
    pip3 install --user --quiet 'qrcode[pil]' || echo "  (skipped — install \`qrcode[pil]\` manually for QR support)"
fi

echo
echo "==> Setting up ~/.config/vpn-sre/config.env (scaffold only — fill in real values)"
"$DEST/bin/vpn-sre" install

echo
echo "==> Done."
echo "    1. Edit ~/.config/vpn-sre/config.env (SSH host, Cloudflare token, etc.)"
echo "    2. Run: vpn-sre health        (read-only check)"
echo "    3. Run: vpn-sre deploy        (first-time provisioning on a fresh VPS)"
echo
echo "Inside Claude Code, the skill is auto-discovered as /vpn — try /vpn health."
