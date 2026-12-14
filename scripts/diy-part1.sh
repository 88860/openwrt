#!/usr/bin/env bash
set -euo pipefail

# 在 ./scripts/feeds update -a 之前执行
# 保留官方原生核心 feeds（packages / luci / routing），
# 剔除纯软路由无用的 video（Qt5/Qt6/DRM/X11，且上游含 Kconfig 循环依赖报错）与 telephony（VoIP）源。
if [ -f "./feeds.conf.default" ]; then
  sed -i -E '/^src-git(-full)?[[:space:]]+(video|telephony)[[:space:]]/d' ./feeds.conf.default
  echo "[diy-part1] Pruned unused feeds (video, telephony); active feeds:"
  cat ./feeds.conf.default
else
  echo "Error: feeds.conf.default not found." >&2
  exit 1
fi
