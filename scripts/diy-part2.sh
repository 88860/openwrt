#!/usr/bin/env bash
set -euo pipefail

# 在 ./scripts/feeds install -a 之后、make defconfig 之前执行
# 1. 自定义默认 LAN IP 与主机名
# 2. 彻底剔除 LuCI「系统 -> LED 配置」菜单（admin/system/leds 与 leds.js）
# 3. 写入网络协议栈与多核转发 sysctl 调优（BBRv3 + fq、网桥免过防火墙、高连接数、2.5G/10G 缓冲）
# 4. 写入首次启动默认 UCI 优化（时区、irqbalance、packet_steering、Flow Offloading、FullCone NAT、R66S CPU 调频）

LAN_IP="${OPENWRT_LAN_IP:-192.168.1.1}"
HOSTNAME="${OPENWRT_HOSTNAME:-OpenWrt}"
TARGET_PROFILE="${OPENWRT_TARGET:-x86_64}"

echo "[diy-part2] Target: ${TARGET_PROFILE}, LAN IP: ${LAN_IP}, Hostname: ${HOSTNAME}"

# 1. 设置默认 LAN IP 与主机名
if [ "${LAN_IP}" != "192.168.1.1" ] && [ -f package/base-files/files/bin/config_generate ]; then
  sed -i "s/192\.168\.1\.1/${LAN_IP}/g" package/base-files/files/bin/config_generate
fi

if [ "${HOSTNAME}" != "OpenWrt" ] && [ -f package/base-files/files/bin/config_generate ]; then
  sed -i "s/hostname='OpenWrt'/hostname='${HOSTNAME}'/g" package/base-files/files/bin/config_generate
fi

# 2. 彻底剔除 LuCI「系统 -> LED 配置」菜单与前端视图
MENU_JSON="feeds/luci/modules/luci-mod-system/root/usr/share/luci/menu.d/luci-mod-system.json"
LEDS_VIEW="feeds/luci/modules/luci-mod-system/htdocs/luci-static/resources/view/system/leds.js"
if [ -f "${MENU_JSON}" ]; then
  python3 - "${MENU_JSON}" << 'PYEOF'
import json, sys
from pathlib import Path

p = Path(sys.argv[1])
data = json.loads(p.read_text(encoding="utf-8"))
if "admin/system/leds" in data:
    del data["admin/system/leds"]
    p.write_text(json.dumps(data, indent="\t", ensure_ascii=False) + "\n", encoding="utf-8")
    print("[diy-part2] Removed admin/system/leds from luci-mod-system.json")
else:
    print("[diy-part2] admin/system/leds already absent")
PYEOF
fi
if [ -f "${LEDS_VIEW}" ]; then
  rm -f "${LEDS_VIEW}"
  echo "[diy-part2] Removed ${LEDS_VIEW}"
fi

# 3. 网络协议栈与高吞吐 sysctl 调优
mkdir -p files/etc/sysctl.d
cat << 'EOF' > files/etc/sysctl.d/99-openwrt-tuning.conf
# BBRv3 + FQ 队列调度
net.core.default_qdisc = fq
net.ipv4.tcp_congestion_control = bbr

# 关闭网桥冗余 netfilter 钩子，避免 LAN 内网桥接转发白白经过防火墙
net.bridge.bridge-nf-call-arptables = 0
net.bridge.bridge-nf-call-ip6tables = 0
net.bridge.bridge-nf-call-iptables = 0

# 提高连接跟踪与监听队列上限（适配 2.5G/10G 与多设备并发）
net.netfilter.nf_conntrack_max = 131072
net.core.somaxconn = 4096
net.core.netdev_max_backlog = 8192

# TCP Fast Open 与高速链路缓冲区调优
net.ipv4.tcp_fastopen = 3
net.core.rmem_max = 16777216
net.core.wmem_max = 16777216
net.ipv4.tcp_rmem = 4096 131072 16777216
net.ipv4.tcp_wmem = 4096 65536 16777216
net.ipv4.tcp_mtu_probing = 1
EOF

# 4. 首次启动默认 UCI 配置（时区、多核 RPS、irqbalance、Flow Offloading、FullCone NAT）
mkdir -p files/etc/uci-defaults
cat << 'EOF' > files/etc/uci-defaults/99-custom-defaults
#!/bin/sh

# 时区 Asia/Shanghai
uci set system.@system[0].timezone='CST-8'
uci set system.@system[0].zonename='Asia/Shanghai'
uci commit system

# 启用多核数据包分发（Packet Steering / RPS）
uci set network.globals.packet_steering='1'
uci commit network

# 启用 irqbalance 多核中断均衡
if uci -q get irqbalance.irqbalance >/dev/null 2>&1; then
  uci set irqbalance.irqbalance.enabled='1'
  uci commit irqbalance
fi

# 启用 firewall4 原生 Software Flow Offloading 与 FullCone NAT
if uci -q get firewall.@defaults[0] >/dev/null 2>&1; then
  uci set firewall.@defaults[0].flow_offloading='1'
  uci set firewall.@defaults[0].fullcone='1'
  if [ "$(uci -q get firewall.@zone[1].name)" = "wan" ]; then
    uci set firewall.@zone[1].fullcone='1'
  fi
  uci commit firewall
fi

exit 0
EOF
chmod +x files/etc/uci-defaults/99-custom-defaults

# 5. 电犀牛 R66S (RK3568) 专属：优化 schedutil 调频响应，降低轻载突发抖动
if [ "${TARGET_PROFILE}" = "r66s" ]; then
  cat << 'EOF' > files/etc/uci-defaults/98-r66s-cpufreq
#!/bin/sh
if [ -d /sys/devices/system/cpu/cpufreq/policy0 ]; then
  echo schedutil > /sys/devices/system/cpu/cpufreq/policy0/scaling_governor 2>/dev/null || true
fi
exit 0
EOF
  chmod +x files/etc/uci-defaults/98-r66s-cpufreq
fi
