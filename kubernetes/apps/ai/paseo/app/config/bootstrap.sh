#!/usr/bin/env bash
set -euo pipefail

TOOLS_REV="v2"
STAMP_FILE="/home/paseo/.bootstrap-tools-version"

mkdir -p \
  /home/paseo/.local/bin \
  /home/paseo/.npm-global/bin \
  /home/paseo/.pi/agent/local \
  /home/paseo/.pi/agent/skills/paseo-orchestrator \
  /home/paseo/.pi/agent/claude \
  /home/paseo/.paseo \
  /home/paseo/.claude \
  /home/paseo/.codex \
  /home/paseo/.ssh \
  /workspace/Development \
  /workspace/Work

chmod 0700 /home/paseo/.ssh
if [[ ! -f /home/paseo/.ssh/id_ed25519_signing ]]; then
  ssh-keygen -t ed25519 -N "" -C "paseo@janpuc.com" -f /home/paseo/.ssh/id_ed25519_signing >/dev/null
  chmod 0600 /home/paseo/.ssh/id_ed25519_signing
  chmod 0644 /home/paseo/.ssh/id_ed25519_signing.pub
fi
printf 'contact@janpuc.com %s\n' "$(cat /home/paseo/.ssh/id_ed25519_signing.pub)" > /home/paseo/.ssh/allowed_signers
chmod 0644 /home/paseo/.ssh/allowed_signers

# Always refresh declarative configs from the GitOps ConfigMap (0644 so Pi can update state files).
install -m 0755 /bootstrap/pi-wrapper.sh /home/paseo/.local/bin/pi
install -m 0755 /bootstrap/delegate.sh /home/paseo/.local/bin/delegate
install -m 0644 /bootstrap/settings.json /home/paseo/.pi/agent/settings.json
install -m 0644 /bootstrap/models.json /home/paseo/.pi/agent/models.json
install -m 0644 /bootstrap/mcp.json /home/paseo/.pi/agent/mcp.json
install -m 0644 /bootstrap/agent-guard.ts /home/paseo/.pi/agent/local/agent-guard.ts
install -m 0644 /bootstrap/claude-5-6.ts /home/paseo/.pi/agent/local/claude-5-6.ts
install -m 0644 /bootstrap/paseo-orchestrator-SKILL.md /home/paseo/.pi/agent/skills/paseo-orchestrator/SKILL.md
install -m 0644 /bootstrap/gitconfig /home/paseo/.gitconfig

# Ensure login shells (sh -lc / bash -lc) preserve the PVC tool PATH and mise trust scope.
cat > /home/paseo/.profile <<'EOF'
export PATH="/home/paseo/.local/bin:/home/paseo/.npm-global/bin:/home/paseo/.local/share/mise/shims:$PATH"
export MISE_TRUSTED_CONFIG_PATHS="/workspace:/home/paseo"
EOF
cp /home/paseo/.profile /home/paseo/.bashrc

# Reclaim npm tarball cache if left over from an earlier install.
rm -rf /home/paseo/.npm/_cacache

# Seed minimal Paseo config only on first boot so UI tweaks persist across restarts.
if [[ ! -f /home/paseo/.paseo/config.json ]]; then
  cat > /home/paseo/.paseo/config.json <<'EOF'
{
  "daemon": {
    "tools": {
      "enabled": false
    }
  },
  "agents": {
    "providers": {
      "codex": {
        "enabled": false
      },
      "claude": {
        "enabled": false
      },
      "antigravity": {
        "enabled": false
      }
    }
  }
}
EOF
fi

if [[ -f "$STAMP_FILE" ]] && [[ "$(cat "$STAMP_FILE")" == "$TOOLS_REV" ]] && [[ -x /home/paseo/.npm-global/bin/pi ]]; then
  echo "[bootstrap] tools already installed at ${TOOLS_REV}"
  exit 0
fi

echo "[bootstrap] installing Pi, Claude Code, Codex, Antigravity CLI, and mise tools (${TOOLS_REV})"
export NPM_CONFIG_PREFIX=/home/paseo/.npm-global

npm install -g --no-audit --no-fund \
  "@earendil-works/pi-coding-agent@1.12.0" \
  "@anthropic-ai/claude-code@2.1.358" \
  "@anthropic-ai/claude-agent-sdk@0.3.358" \
  "@openai/codex@0.180.0"

ARCH="$(uname -m)"
case "$ARCH" in
  x86_64|amd64) AGY_ARCH="x64" ;;
  aarch64|arm64) AGY_ARCH="arm64" ;;
  *) echo "[bootstrap] unsupported arch: $ARCH" >&2; exit 1 ;;
esac

AGY_VERSION="1.6.5"
curl -fsSL "https://github.com/google-antigravity/antigravity-cli/releases/download/${AGY_VERSION}/agy_cli_linux_${AGY_ARCH}.tar.gz" \
  | tar -xz -C /home/paseo/.local/bin antigravity
mv -f /home/paseo/.local/bin/antigravity /home/paseo/.local/bin/agy
chmod 0755 /home/paseo/.local/bin/agy
ln -sf /home/paseo/.local/bin/agy /home/paseo/.local/bin/antigravity

if [[ ! -x /home/paseo/.local/bin/mise ]]; then
  MISE_INSTALL_PATH=/home/paseo/.local/bin/mise curl -fsSL https://mise.run | sh
else
  /home/paseo/.local/bin/mise self-update -y || true
fi

/home/paseo/.local/bin/mise use -g \
  kubectl@latest \
  flux2@latest \
  gh@latest \
  ripgrep@latest \
  jq@latest \
  go@latest
(cd /home/paseo && /home/paseo/.local/bin/mise upgrade --prune)

# Pre-warm Pi extensions so the first interactive chat turn starts cleanly.
(cd /home/paseo && /home/paseo/.local/bin/pi --list-models >/dev/null 2>&1 || true)
rm -rf /home/paseo/.npm/_cacache

printf '%s\n' "$TOOLS_REV" > "$STAMP_FILE"
echo "[bootstrap] complete (${TOOLS_REV})"
