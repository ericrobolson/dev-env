#!/usr/bin/env bash
# Installs a pinned Playwright and its Chromium for web.mjs, outside any project.
# Safe to rerun: it skips whatever is already there.
set -euo pipefail

version=1.66.1
home="${F_INTEGRATION_HOME:-$HOME/.cache/f-integration-test}"

for tool in node npm ffmpeg ffprobe python3; do
    command -v "$tool" >/dev/null || { echo "Missing $tool. Install it and rerun." >&2; exit 1; }
done

mkdir -p "$home"
cd "$home"
[[ -f package.json ]] || echo '{"private": true}' > package.json
installed=$(node -p "require('./node_modules/playwright/package.json').version" 2>/dev/null || true)
[[ "$installed" == "$version" ]] || npm install --no-audit --no-fund "playwright@$version"
npx playwright install chromium
echo "Playwright $version ready in $home"
