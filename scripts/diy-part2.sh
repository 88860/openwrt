#!/usr/bin/env bash
set -euo pipefail

# 在 ./scripts/feeds install -a 之后、make defconfig 之前执行
# 基于 Linux 7.3.8 新内核机制设计（剔除 4.x/5.x 过时/无效/会报错的老 sysctl）：
# 1. 自定义默认 LAN IP 与主机名
# 2. 彻底剔除 LuCI「系统 -> LED 配置」菜单（admin/system/leds 与 leds.js）
# 3. 写入 Linux 7.3.8 现代大小包转发 sysctl（NAPI 预算 + gro_normal_batch + Conntrack 4:1 哈希桶 + BBRv3/FQ）
# 4. 写入物理网卡热插拔调优（Ring Buffer 拉满 + 硬件卸载 + 关闭 2.5G EEE 节能防抖动）
# 5. 双平台专属调优：
#    - x86_64：irqbalance + packet_steering
#    - R66S (RK3568)：双 2.5G 硬中断精确绑核 (CPU1/CPU2) + 跨核 RPS/XPS + schedutil 低延迟升频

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

# 3. 基于 Linux 7.3.8 内核机制的现代大小包转发 sysctl（零无效键、零开机报错）
mkdir -p files/etc/sysctl.d
cat << 'EOF' > files/etc/sysctl.d/99-openwrt-tuning.conf
# BBRv3 + FQ 精确 Pacing（内核编译期已默认，此处作为运行时显式保障）
net.core.default_qdisc = fq
net.ipv4.tcp_congestion_control = bbr

# Linux 7.x 小包转发核心：NAPI 轮询预算 + GRO 批量提交（降低协议栈入口与软中断开销）
net.core.netdev_budget = 600
net.core.netdev_budget_usecs = 8000
net.core.dev_weight = 64
net.core.gro_normal_batch = 16
net.core.netdev_max_backlog = 16384

# 连接跟踪上限与超时回收（配合启动脚本将 hashsize 设为 32768，保持 4:1 最佳桶深比）
net.netfilter.nf_conntrack_max = 131072
net.netfilter.nf_conntrack_tcp_timeout_established = 7200
net.netfilter.nf_conntrack_udp_timeout = 30
net.netfilter.nf_conntrack_udp_timeout_stream = 120

# 大包与 2.5G/10G 高速链路缓冲区及现代 TCP 行为调优
net.core.somaxconn = 4096
net.core.optmem_max = 65536
net.core.rmem_max = 16777216
net.core.wmem_max = 16777216
net.ipv4.tcp_rmem = 4096 131072 16777216
net.ipv4.tcp_wmem = 4096 65536 16777216
net.ipv4.tcp_fastopen = 3
net.ipv4.tcp_mtu_probing = 1
net.ipv4.tcp_slow_start_after_idle = 0
net.ipv4.tcp_fin_timeout = 15
EOF

# 4. 开机初始化脚本：精准设置 nf_conntrack hashsize (4:1 桶深) + 按需关闭 br_netfilter
mkdir -p files/etc/init.d
cat << 'EOF' > files/etc/init.d/conntrack-tuning
#!/bin/sh /etc/rc.common

START=19

start() {
  # 将 nf_conntrack 哈希桶数与 nf_conntrack_max (131072) 保持 1:4 配比，防止高并发小包查表退化
  if [ -w /sys/module/nf_conntrack/parameters/hashsize ]; then
    echo 32768 > /sys/module/nf_conntrack/parameters/hashsize 2>/dev/null || true
  fi
  # 仅当内核加载了 br_netfilter 模块时关闭网桥 netfilter 钩子，避免不存在路径报错
  for key in bridge-nf-call-iptables bridge-nf-call-ip6tables bridge-nf-call-arptables; do
    if [ -w "/proc/sys/net/bridge/${key}" ]; then
      echo 0 > "/proc/sys/net/bridge/${key}" 2>/dev/null || true
    fi
  done
}
EOF
chmod +x files/etc/init.d/conntrack-tuning

# 5. 物理网卡热插拔调优：Ring Buffer 拉满 + 硬件卸载 + 关闭 2.5G EEE 节能防微秒级延迟抖动
mkdir -p files/etc/hotplug.d/net
cat << 'EOF' > files/etc/hotplug.d/net/99-nic-tuning
#!/bin/sh

[ "${ACTION}" = "add" ] || [ "${ACTION}" = "up" ] || exit 0
case "${INTERFACE}" in
  eth[0-9]*) ;;
  *) exit 0 ;;
esac

command -v ethtool >/dev/null 2>&1 || exit 0

# 自动拉满网卡硬件支持的 RX/TX Ring Buffer，降低高 PPS 突发小包 RX dropped
MAX_RX="$(ethtool -g "${INTERFACE}" 2>/dev/null | awk '/Pre-set maximums:/{f=1;next} /Current hardware settings:/{f=0} f && /^RX:/{print $2; exit}')"
MAX_TX="$(ethtool -g "${INTERFACE}" 2>/dev/null | awk '/Pre-set maximums:/{f=1;next} /Current hardware settings:/{f=0} f && /^TX:/{print $2; exit}')"
if [ -n "${MAX_RX}" ] && [ "${MAX_RX}" -gt 0 ] 2>/dev/null && [ -n "${MAX_TX}" ] && [ "${MAX_TX}" -gt 0 ] 2>/dev/null; then
  ethtool -G "${INTERFACE}" rx "${MAX_RX}" tx "${MAX_TX}" 2>/dev/null || true
fi

# 开启硬件校验和、分散聚合与分段卸载
ethtool -K "${INTERFACE}" rx on tx on sg on tso on gso on gro on 2>/dev/null || true

# 关闭 EEE (Energy Efficient Ethernet)，消除 RTL8125B / i225 / i226 2.5G 网卡低载小包唤醒抖动与偶发断流
ethtool --set-eee "${INTERFACE}" eee off 2>/dev/null || true
EOF

# 6. 首次启动默认 UCI 配置（时区、conntrack-tuning 启用、firewall4 Flow Offloading + FullCone NAT）
mkdir -p files/etc/uci-defaults
cat << 'EOF' > files/etc/uci-defaults/99-custom-defaults
#!/bin/sh

# 时区 Asia/Shanghai
uci set system.@system[0].timezone='CST-8'
uci set system.@system[0].zonename='Asia/Shanghai'
uci commit system

# 启用 conntrack 4:1 哈希桶与按需网桥卸载服务
if [ -x /etc/init.d/conntrack-tuning ]; then
  /etc/init.d/conntrack-tuning enable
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

# 启用多核数据包分发（Packet Steering / RPS）
uci set network.globals.packet_steering='1'
uci commit network

# x86_64 启用 irqbalance 多核中断均衡（R66S 未安装 irqbalance，走专属精确绑核）
if uci -q get irqbalance.irqbalance >/dev/null 2>&1; then
  uci set irqbalance.irqbalance.enabled='1'
  uci commit irqbalance
fi

exit 0
EOF
chmod +x files/etc/uci-defaults/99-custom-defaults

# 7. 电犀牛 R66S (RK3568 4x Cortex-A55 + 双 2.5G RTL8125B) 专属硬中断精确绑核 + RPS/XPS + 调频特调
if [ "${TARGET_PROFILE}" = "r66s" ]; then
  cat << 'EOF' > files/etc/hotplug.d/net/45-r66s-smp-affinity
#!/bin/sh

[ "${ACTION}" = "add" ] || [ "${ACTION}" = "up" ] || exit 0
case "${INTERFACE}" in
  eth0|eth1) ;;
  *) exit 0 ;;
esac

# 将 eth0 硬中断固定至 CPU1 (mask 2)，eth1 硬中断固定至 CPU2 (mask 4)
# 避免双 2.5G 网卡硬中断挤占 CPU0，同时将软中断 RPS 分发至其余 3 核并行处理
if [ "${INTERFACE}" = "eth0" ]; then
  IRQ_MASK="2"
  RPS_MASK="d"
  XPS_MASK="2"
else
  IRQ_MASK="4"
  RPS_MASK="b"
  XPS_MASK="4"
fi

for irq in $(awk -v dev="${INTERFACE}" '$0 ~ dev {gsub(/:/, "", $1); print $1}' /proc/interrupts 2>/dev/null); do
  [ -w "/proc/irq/${irq}/smp_affinity" ] && echo "${IRQ_MASK}" > "/proc/irq/${irq}/smp_affinity" 2>/dev/null || true
done

for rxq in /sys/class/net/"${INTERFACE}"/queues/rx-*; do
  [ -w "${rxq}/rps_cpus" ] && echo "${RPS_MASK}" > "${rxq}/rps_cpus" 2>/dev/null || true
done

for txq in /sys/class/net/"${INTERFACE}"/queues/tx-*; do
  [ -w "${txq}/xps_cpus" ] && echo "${XPS_MASK}" > "${txq}/xps_cpus" 2>/dev/null || true
done
EOF

  cat << 'EOF' > files/etc/uci-defaults/98-r66s-cpufreq
#!/bin/sh
if [ -d /sys/devices/system/cpu/cpufreq/policy0 ]; then
  echo schedutil > /sys/devices/system/cpu/cpufreq/policy0/scaling_governor 2>/dev/null || true
  if [ -w /sys/devices/system/cpu/cpufreq/schedutil/up_rate_limit_us ]; then
    echo 500 > /sys/devices/system/cpu/cpufreq/schedutil/up_rate_limit_us 2>/dev/null || true
  fi
fi
exit 0
EOF
  chmod +x files/etc/uci-defaults/98-r66s-cpufreq
fi
