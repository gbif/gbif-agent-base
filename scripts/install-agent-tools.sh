#!/bin/sh
set -eu

apt-get update
apt-get install -y --no-install-recommends ca-certificates
update-ca-certificates
rm -rf /var/lib/apt/lists/*

# Follow upstream releases for all three agent CLIs.
npm_cache=$(mktemp -d)
trap 'rm -rf "$npm_cache"' EXIT
npm install --global --cache "$npm_cache" --no-audit --no-fund \
    @anthropic-ai/claude-code \
    @openai/codex \
    @google/gemini-cli

# The home volume outlives the container and its app-server process.
install -d -m 0755 /etc/codex
cat > /etc/codex/config.toml <<'EOF'
[features]
daemon_auto_start = false
EOF
