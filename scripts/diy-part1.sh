#!/usr/bin/env bash
set -euo pipefail

# 在 ./scripts/feeds update -a 之前执行
# 1. 前置接入官方 nikkinikki-org/OpenWrt-nikki (main) 源（Nikki + Mihomo 核心）
# 2. 保留官方原生核心 feeds（packages / luci / routing / video），仅剔除无任何跨源依赖且纯软路由无用的 telephony（VoIP）源；
#    video 源保留以满足 gst1-plugins-base 的 libmesa/libwayland/libgraphene 跨源索引，
#    上游含 Kconfig 循环依赖报错的 qt5/qt6 目录在 feeds update 后精准剔除。
if [ -f "./feeds.conf.default" ]; then
  sed -i -E '/^src-git(-full)?[[:space:]]+(telephony|nikki|passwall_packages|passwall_luci)[[:space:]]/d' ./feeds.conf.default
  {
    echo "src-git nikki https://github.com/nikkinikki-org/OpenWrt-nikki.git;main"
    cat ./feeds.conf.default
  } > ./feeds.conf.default.tmp
  mv ./feeds.conf.default.tmp ./feeds.conf.default
  echo "[diy-part1] Configured Nikki main feed & pruned unused telephony feed; active feeds:"
  cat ./feeds.conf.default
else
  echo "Error: feeds.conf.default not found." >&2
  exit 1
fi
