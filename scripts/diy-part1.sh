#!/usr/bin/env bash
set -euo pipefail

# Configure upstream feeds before feeds update
if [ -f "./feeds.conf.default" ]; then
  sed -i -E '/^src-git(-full)?[[:space:]]+(telephony|nikki|passwall_packages|passwall_luci)[[:space:]]/d' ./feeds.conf.default
  {
    echo "src-git nikki https://github.com/nikkinikki-org/OpenWrt-nikki.git;main"
    cat ./feeds.conf.default
  } > ./feeds.conf.default.tmp
  mv ./feeds.conf.default.tmp ./feeds.conf.default
  cat ./feeds.conf.default
else
  echo "Error: feeds.conf.default not found." >&2
  exit 1
fi
