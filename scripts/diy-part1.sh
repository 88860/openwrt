#!/usr/bin/env bash
set -euo pipefail

# 在 ./scripts/feeds update -a 之前执行
# 1. 前置接入官方 Openwrt-Passwall 最新 main 双源（优先使用最新 xray-core / sing-box / hysteria / geoview / v2ray-geodata）
# 2. 保留官方原生核心 feeds（packages / luci / routing / video），仅剔除无任何跨源依赖且纯软路由无用的 telephony（VoIP）源；
#    video 源保留以满足 gst1-plugins-base 的 libmesa/libwayland/libgraphene 跨源索引，
#    上游含 Kconfig 循环依赖报错的 qt5/qt6 目录在 feeds update 后精准剔除。
if [ -f "./feeds.conf.default" ]; then
  sed -i -E '/^src-git(-full)?[[:space:]]+(telephony|passwall_packages|passwall_luci)[[:space:]]/d' ./feeds.conf.default
  {
    echo "src-git passwall_packages https://github.com/Openwrt-Passwall/openwrt-passwall-packages.git;main"
    echo "src-git passwall_luci https://github.com/Openwrt-Passwall/openwrt-passwall.git;main"
    cat ./feeds.conf.default
  } > ./feeds.conf.default.tmp
  mv ./feeds.conf.default.tmp ./feeds.conf.default
  echo "[diy-part1] Configured PassWall main feeds & pruned unused telephony feed; active feeds:"
  cat ./feeds.conf.default
else
  echo "Error: feeds.conf.default not found." >&2
  exit 1
fi
