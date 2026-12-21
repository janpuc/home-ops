#!/usr/bin/env bash
set -euo pipefail

TOOLS_REV="v1"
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
  /workspace/Development \
  /workspace/Work

# Always refresh declarative configs from the GitOps ConfigMap.
cp /bootstrap/pi-wrapper.sh /home/paseo/.local/bin/pi
chmod 0755 /home/paseo/.local/bin/pi
cp /bootstrap/settings.json /home/paseo/.pi/agent/settings.json
cp /bootstrap/models.json /home/paseo/.pi/agent/models.json
cp /bootstrap/mcp.json /home/paseo/.pi/agent/mcp.json
cp /bootstrap/agent-guard.ts /home/paseo/.pi/agent/local/agent-guard.ts
cp /bootstrap/paseo-orchestrator-SKILL.md /home/paseo/.pi/agent/skills/paseo-orchestrator/SKILL.md
cp /bootstrap/gitconfig /home/paseo/.gitconfig

# Seed minimal Paseo config only on first boot so UI tweaks persist across restarts.
if [[ ! -f /home/paseo/.paseo/config.json ]]; then
  cat > /home/paseo/.paseo/config.json <<'EOF'
{
  "daemon": {
    "tools": {
      "enabled": false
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
  "@earendil-works/pi-coding-agent@1.10.0" \
  "@anthropic-ai/claude-code@2.1.352" \
  "@anthropic-ai/claude-agent-sdk@0.3.352" \
  "@openai/codex@0.179.0"

ARCH="$(uname -m)"
case "$ARCH" in
  x86_64|amd64) AGY_ARCH="x64" ;;
  aarch64|arm64) AGY_ARCH="arm64" ;;
  *) echo "[bootstrap] unsupported arch: $ARCH" >&2; exit 1 ;;
esac

AGY_VERSION="1.6.0"
curl -fsSL "https://github.com/google-antigravity/antigravity-cli/releases/download/${AGY_VERSION}/agy_cli_linux_${AGY_ARCH}.tar.gz" \
  | tar -xz -C /home/paseo/.local/bin antigravity
mv -f /home/paseo/.local/bin/antigravity /home/paseo/.local/bin/agy
chmod 0755 /home/paseo/.local/bin/agy
ln -sf /home/paseo/.local/bin/agy /home/paseo/.local/bin/antigravity

if [[ ! -x /home/paseo/.local/bin/mise ]]; then
  MISE_INSTALL_PATH=/home/paseo/.local/bin/mise curl -fsSL https://mise.run | sh
fi

/home/paseo/.local/bin/mise use -g \
  kubectl@latest \
  flux2@latest \
  gh@latest \
  ripgrep@latest \
  jq@latest \
  go@latest

# Pre-warm Pi extensions so the first interactive chat turn starts cleanly.
/home/paseo/.npm-global/bin/pi update || true

printf '%s\n' "$TOOLS_REV" > "$STAMP_FILE"
echo "[bootstrap] complete (${TOOLS_REV})"
