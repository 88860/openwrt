#!/usr/bin/env bash
set -euo pipefail

# 在 ./scripts/feeds install -a 之后、make defconfig 之前执行
# 默认仅做最轻量的本地化设置（时区 Asia/Shanghai + 简体中文默认界面），保留原生 OpenWrt 行为

LAN_IP="${OPENWRT_LAN_IP:-192.168.1.1}"
HOSTNAME="${OPENWRT_HOSTNAME:-OpenWrt}"

echo "[diy-part2] LAN IP: ${LAN_IP}, Hostname: ${HOSTNAME}"

# 1. 设置默认 LAN IP（如自定义非 192.168.1.1）
if [ "${LAN_IP}" != "192.168.1.1" ] && [ -f package/base-files/files/bin/config_generate ]; then
  sed -i "s/192\.168\.1\.1/${LAN_IP}/g" package/base-files/files/bin/config_generate
fi

# 2. 设置默认主机名
if [ "${HOSTNAME}" != "OpenWrt" ] && [ -f package/base-files/files/bin/config_generate ]; then
  sed -i "s/hostname='OpenWrt'/hostname='${HOSTNAME}'/g" package/base-files/files/bin/config_generate
fi

# 3. 首次启动默认时区设为 Asia/Shanghai（CST-8）
mkdir -p files/etc/uci-defaults
cat << 'EOF' > files/etc/uci-defaults/99-custom-defaults
#!/bin/sh
uci set system.@system[0].timezone='CST-8'
uci set system.@system[0].zonename='Asia/Shanghai'
uci commit system
exit 0
EOF
chmod +x files/etc/uci-defaults/99-custom-defaults
