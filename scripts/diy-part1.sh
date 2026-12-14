#!/usr/bin/env bash
set -euo pipefail

# 在 ./scripts/feeds update -a 之前执行
# 默认保持 100% 官方原生 feeds，不注入第三方魔改源
# 如需追加官方或自定义 feed，可在此取消注释并写入 feeds.conf.default
echo "[diy-part1] Keeping official vanilla OpenWrt feeds."
