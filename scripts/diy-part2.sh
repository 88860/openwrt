#!/usr/bin/env bash
set -euo pipefail

# 在 ./scripts/feeds install -a 之后、make defconfig 之前执行
# 绝对原生原则：零新增自定义守护进程/init 服务，仅使用 OpenWrt 原生 uci-defaults / sysctl.d / hotplug.d / modules.d
# 1. 自定义默认 LAN IP 与主机名
# 2. 彻底剔除 LuCI「系统 -> LED 配置」与「系统 -> 插件」菜单（leds / plugins）
# 3. 写入 Linux 7.3.8 现代大小包转发 + 双栈防溢出 + 7×24 长期稳态 sysctl
# 4. 写入物理网卡热插拔稳态调优（安全封顶 Ring Buffer <= 1024 + 关闭 2.5G EEE 节能）
# 5. 通过 OpenWrt 原生 /etc/modules.d/ 传参设置 nf_conntrack 4:1 hashsize（零自定义 init 服务）
# 6. 写入全链路 IPv4/IPv6 双栈与双栈 DNS、firewall4 Flow Offloading + FullCone NAT 默认配置
# 7. 双平台多核调度特调（x86_64: irqbalance + RPS；R66S: 双 2.5G 精确 SMP 硬中断绑核 + RPS/XPS）

LAN_IP="${OPENWRT_LAN_IP:-192.168.1.1}"
HOSTNAME="${OPENWRT_HOSTNAME:-OpenWrt}"
TARGET_PROFILE="${OPENWRT_TARGET:-x86_64}"

if [ "${TARGET_PROFILE}" = "r66s" ]; then
  # 兼顾 R66S 1GB/2GB 内存版本：65536 条连接 + 16384 哈希桶（精确 4:1，约占 22MB，无内存压力）
  CONNTRACK_MAX="65536"
  CONNTRACK_HASH="16384"
  TW_BUCKETS="16384"
else
  # x86_64 软路由：131072 条连接 + 32768 哈希桶（精确 4:1）
  CONNTRACK_MAX="131072"
  CONNTRACK_HASH="32768"
  TW_BUCKETS="32768"
fi

echo "[diy-part2] Target: ${TARGET_PROFILE}, LAN IP: ${LAN_IP}, Hostname: ${HOSTNAME}, Conntrack: ${CONNTRACK_MAX}/${CONNTRACK_HASH}"

# 1. 设置默认 LAN IP 与主机名
if [ "${LAN_IP}" != "192.168.1.1" ] && [ -f package/base-files/files/bin/config_generate ]; then
  sed -i "s/192\.168\.1\.1/${LAN_IP}/g" package/base-files/files/bin/config_generate
fi

if [ "${HOSTNAME}" != "OpenWrt" ] && [ -f package/base-files/files/bin/config_generate ]; then
  sed -i "s/hostname='OpenWrt'/hostname='${HOSTNAME}'/g" package/base-files/files/bin/config_generate
fi

# 2. 彻底剔除 LuCI「系统 -> LED 配置」与「系统 -> 插件」菜单及前端视图
MENU_JSON="feeds/luci/modules/luci-mod-system/root/usr/share/luci/menu.d/luci-mod-system.json"
LEDS_VIEW="feeds/luci/modules/luci-mod-system/htdocs/luci-static/resources/view/system/leds.js"
PLUGINS_VIEW="feeds/luci/modules/luci-mod-system/htdocs/luci-static/resources/view/system/plugins.js"
if [ -f "${MENU_JSON}" ]; then
  python3 - "${MENU_JSON}" << 'PYEOF'
import json, sys
from pathlib import Path

p = Path(sys.argv[1])
data = json.loads(p.read_text(encoding="utf-8"))
changed = False
for key in ("admin/system/leds", "admin/system/plugins"):
    if key in data:
        del data[key]
        changed = True
        print(f"[diy-part2] Removed {key} from luci-mod-system.json")
    else:
        print(f"[diy-part2] {key} already absent")
if changed:
    p.write_text(json.dumps(data, indent="\t", ensure_ascii=False) + "\n", encoding="utf-8")
PYEOF
fi
for view_file in "${LEDS_VIEW}" "${PLUGINS_VIEW}"; do
  if [ -f "${view_file}" ]; then
    rm -f "${view_file}"
    echo "[diy-part2] Removed ${view_file}"
  fi
done

# 2b. 直接改造官方 ddns-scripts 主包：断开 ddns-scripts-services 强制依赖，内置 5 家主流服务商
#     (aliyun.com / cloudflare.com-v4 / dnspod.com 国际版 / dnspod.cn / dnspod.cn-v3)，不再安装任何独立子包
DDNS_DIR="feeds/packages/net/ddns-scripts"
if [ -f "${DDNS_DIR}/Makefile" ] && [ -f "${DDNS_DIR}/files/usr/lib/ddns/update_dnspod_cn.sh" ]; then
  cat << 'DNSPODCOMEOF' > "${DDNS_DIR}/files/usr/lib/ddns/update_dnspod_com.sh"
#!/bin/sh
# DNSPod International (https://api.dnspod.com) DDNS update script
# Uses Domain.Info (domain -> domain_id) + Record.List / Record.Create / Record.Modify (record_line=default)

[ -z "$username" ] && write_log 14 "Configuration error! [User name] cannot be empty"
[ -z "$password" ] && write_log 14 "Configuration error! [Password] cannot be empty"

[ -n "$CURL_SSL" ] || write_log 13 "Dnspod communication require cURL with SSL support. Please install"
[ -n "$CURL_PROXY" ] || write_log 13 "cURL: libcurl compiled without Proxy support"

__URLBASE="https://api.dnspod.com"

[ "${domain:0:2}" = "@." ] && domain="${domain/./}"
[ "$domain" = "${domain/@/}" ] && domain="${domain/./@}"
__HOST="${domain%%@*}"
__DOMAIN="${domain#*@}"
[ -z "$__HOST" ] || [ "$__HOST" = "$__DOMAIN" ] && __HOST=@

[ "$use_ipv6" = 0 ] && __TYPE=A || __TYPE=AAAA

build_command() {
	__CMDBASE="$CURL -Ss"
	if [ -n "$bind_network" ]; then
		local __DEVICE
		network_get_device __DEVICE "$bind_network" || write_log 13 "Can not detect local device using 'network_get_device $bind_network' - Error: '$?'"
		write_log 7 "Force communication via device '$__DEVICE'"
		__CMDBASE="$__CMDBASE --interface $__DEVICE"
	fi
	if [ "$force_ipversion" = 1 ]; then
		[ "$use_ipv6" = 0 ] && __CMDBASE="$__CMDBASE -4" || __CMDBASE="$__CMDBASE -6"
	fi
	if [ "$use_https" = 1 ]; then
		if [ "$cacert" = IGNORE ]; then
			__CMDBASE="$__CMDBASE --insecure"
		elif [ -f "$cacert" ]; then
			__CMDBASE="$__CMDBASE --cacert $cacert"
		elif [ -d "$cacert" ]; then
			__CMDBASE="$__CMDBASE --capath $cacert"
		elif [ -n "$cacert" ]; then
			write_log 14 "No valid certificate(s) found at '$cacert' for HTTPS communication"
		fi
	fi
	[ -z "$proxy" ] && __CMDBASE="$__CMDBASE --noproxy '*'"
	__CMDBASE="$__CMDBASE -d"
}

dnspod_transfer() {
	__CNT=0
	case "$1" in
	d) __A="$__CMDBASE '$__POST_DOMAIN' $__URLBASE/Domain.Info" ;;
	0) __A="$__CMDBASE '$__POST' $__URLBASE/Record.List" ;;
	1) __A="$__CMDBASE '$__POST1' $__URLBASE/Record.Create" ;;
	2) __A="$__CMDBASE '$__POST1&record_id=$__RECID&ttl=$__TTL' $__URLBASE/Record.Modify" ;;
	esac

	write_log 7 "#> $__A"
	while ! __TMP=$(eval "$__A" 2>&1); do
		write_log 3 "[$__TMP]"
		if [ "$VERBOSE" -gt 1 ]; then
			write_log 4 "Transfer failed - detailed mode: $VERBOSE - Do not try again after an error"
			return 1
		fi
		__CNT=$((__CNT + 1))
		[ "$retry_max_count" -gt 0 ] && [ "$__CNT" -gt "$retry_max_count" ] && write_log 14 "Transfer failed after $retry_max_count retries"
		write_log 4 "Transfer failed - $__CNT Try again in $RETRY_SECONDS seconds"
		sleep "$RETRY_SECONDS" &
		PID_SLEEP=$!
		wait "$PID_SLEEP"
		PID_SLEEP=0
	done
	__ERR=$(jsonfilter -s "$__TMP" -e "@.status.code")
	[ "$__ERR" = 1 ] && return 0
	[ "$__ERR" = 10 ] && [ "$1" = 0 ] && return 0
	__TMP=$(jsonfilter -s "$__TMP" -e "@.status.message")
	local A="$(date +%H%M%S) ERROR : [$__TMP] - Terminate process"
	logger -p user.err -t "ddns-scripts[$$]" "$SECTION_ID: ${A:15}"
	printf "%s\n" " $A" >>"$LOGFILE"
	exit 1
}

add_domain() {
	dnspod_transfer 1
	printf "%s\n" " $(date +%H%M%S)       : Record add successfully: [$([ "$__HOST" = @ ] || echo "$__HOST.")$__DOMAIN],[IP:$__IP]" >>"$LOGFILE"
	return 0
}

update_domain() {
	dnspod_transfer 2
	printf "%s\n" " $(date +%H%M%S)       : Record modified successfully: [$([ "$__HOST" = @ ] || echo "$__HOST.")$__DOMAIN],[IP:$__IP],[TTL:$__TTL]" >>"$LOGFILE"
	return 0
}

describe_domain() {
	ret=0
	__POST_DOMAIN="login_token=$username,$password&format=json&domain=$__DOMAIN"
	dnspod_transfer d
	__DOMAIN_ID=$(jsonfilter -s "$__TMP" -e "@.domain.id")
	[ -z "$__DOMAIN_ID" ] && write_log 14 "Could not detect domain_id for '$__DOMAIN' on api.dnspod.com"

	__POST="login_token=$username,$password&format=json&domain_id=$__DOMAIN_ID&sub_domain=$__HOST"
	__POST1="$__POST&value=$__IP&record_type=$__TYPE&record_line=default"
	dnspod_transfer 0
	__RAW="$__TMP"
	__TMP=$(jsonfilter -s "$__RAW" -e "@.records[@.type='$__TYPE' && @.line='Default']")
	[ -z "$__TMP" ] && __TMP=$(jsonfilter -s "$__RAW" -e "@.records[@.type='$__TYPE' && @.line='default']")
	if [ -z "$__TMP" ]; then
		printf "%s\n" " $(date +%H%M%S)       : Record not exist: [$([ "$__HOST" = @ ] || echo "$__HOST.")$__DOMAIN]" >>"$LOGFILE"
		ret=1
	else
		__RECIP=$(jsonfilter -s "$__TMP" -e "@.value")
		if [ "$__RECIP" != "$__IP" ]; then
			__RECID=$(jsonfilter -s "$__TMP" -e "@.id")
			__TTL=$(jsonfilter -s "$__TMP" -e "@.ttl")
			printf "%s\n" " $(date +%H%M%S)       : Record needs to be updated: [Record IP:$__RECIP] [Local IP:$__IP]" >>"$LOGFILE"
			ret=2
		fi
	fi
}

build_command
describe_domain
if [ "$ret" = 1 ]; then
	sleep 3
	add_domain
elif [ "$ret" = 2 ]; then
	sleep 3
	update_domain
else
	printf "%s\n" " $(date +%H%M%S)       : Record needs not update: [Record IP:$__RECIP] [Local IP:$__IP]" >>"$LOGFILE"
fi

return 0
DNSPODCOMEOF
  chmod 0755 "${DDNS_DIR}/files/usr/lib/ddns/update_dnspod_com.sh"
  cat << 'JSONEOF' > "${DDNS_DIR}/files/usr/share/ddns/default/dnspod.com.json"
{
	"name": "dnspod.com",
	"ipv4": {
		"url": "update_dnspod_com.sh"
	},
	"ipv6": {
		"url": "update_dnspod_com.sh"
	}
}
JSONEOF

  python3 - "${DDNS_DIR}/Makefile" << 'PYEOF'
import re, sys
from pathlib import Path

p = Path(sys.argv[1])
text = p.read_text(encoding="utf-8")

# 1) Replace +ddns-scripts-services dependency on main ddns-scripts package with +curl +openssl-util
new_text, c1 = re.subn(
    r"(DEPENDS:=)\+ddns-scripts-services",
    r"\1+curl +openssl-util",
    text,
    count=1,
)
if c1 != 1:
    raise SystemExit("Failed to update DEPENDS in ddns-scripts/Makefile")

# 2) Append the 5 mainstream provider scripts + JSONs directly into Package/ddns-scripts/install
extra_install = (
    "\n\t$(INSTALL_DIR) $(1)/usr/share/ddns/default\n"
    "\t$(INSTALL_BIN) ./files/usr/lib/ddns/update_aliyun_com.sh $(1)/usr/lib/ddns/\n"
    "\t$(INSTALL_BIN) ./files/usr/lib/ddns/update_cloudflare_com_v4.sh $(1)/usr/lib/ddns/\n"
    "\t$(INSTALL_BIN) ./files/usr/lib/ddns/update_dnspod_cn.sh $(1)/usr/lib/ddns/\n"
    "\t$(INSTALL_BIN) ./files/usr/lib/ddns/update_dnspod_cn_v3.sh $(1)/usr/lib/ddns/\n"
    "\t$(INSTALL_BIN) ./files/usr/lib/ddns/update_dnspod_com.sh $(1)/usr/lib/ddns/\n"
    "\t$(INSTALL_DATA) ./files/usr/share/ddns/default/aliyun.com.json $(1)/usr/share/ddns/default/\n"
    "\t$(INSTALL_DATA) ./files/usr/share/ddns/default/cloudflare.com-v4.json $(1)/usr/share/ddns/default/\n"
    "\t$(INSTALL_DATA) ./files/usr/share/ddns/default/dnspod.cn.json $(1)/usr/share/ddns/default/\n"
    "\t$(INSTALL_DATA) ./files/usr/share/ddns/default/dnspod.cn-v3.json $(1)/usr/share/ddns/default/\n"
    "\t$(INSTALL_DATA) ./files/usr/share/ddns/default/dnspod.com.json $(1)/usr/share/ddns/default/\n"
    "endef"
)
new_text, c2 = re.subn(
    r"(define Package/ddns-scripts/install\n.*?)\nendef",
    lambda m: m.group(1) + extra_install,
    new_text,
    count=1,
    flags=re.DOTALL,
)
if c2 != 1:
    raise SystemExit("Failed to update Package/ddns-scripts/install in ddns-scripts/Makefile")

p.write_text(new_text, encoding="utf-8")
print("[diy-part2] Patched ddns-scripts directly: embedded 5 providers & dropped ddns-scripts-services")
PYEOF
  rm -f tmp/.packageinfo
fi

# 3. 直接写入系统默认 /etc/sysctl.conf（OpenWrt 最后加载、最高优先级，不新建 99-*.conf）
#    覆盖拨号主路由 / 旁路由 / 代理客户端（VLESS TCP + Hysteria2 QUIC/UDP）全场景
mkdir -p files/etc
cat << EOF > files/etc/sysctl.conf
# BBRv3 + FQ 精确 Pacing + ECN 协商（充分发挥 Linux 7.3.8 BBRv3 拥塞响应）
net.core.default_qdisc = fq
net.ipv4.tcp_congestion_control = bbr
net.ipv4.tcp_ecn = 1

# Linux 7.x 大小包转发核心：NAPI 轮询预算 + GRO 批量提交
net.core.netdev_budget = 600
net.core.netdev_budget_usecs = 8000
net.core.dev_weight = 64
net.core.gro_normal_batch = 16
net.core.netdev_max_backlog = 16384
net.core.rps_sock_flow_entries = 32768

# 拨号主路由 / 旁路由 / 代理客户端（TPROXY/TUN）全链路双栈转发与防丢包
net.ipv4.ip_forward = 1
net.ipv4.conf.all.rp_filter = 0
net.ipv4.conf.default.rp_filter = 0
net.ipv6.conf.all.forwarding = 1
net.ipv6.conf.default.forwarding = 1

# IPv4/IPv6 邻居表防溢出（解决长期开机 IPv6 隐私扩展 ndisc_cache overflow 断网）
net.ipv4.neigh.default.gc_thresh1 = 512
net.ipv4.neigh.default.gc_thresh2 = 2048
net.ipv4.neigh.default.gc_thresh3 = 4096
net.ipv6.neigh.default.gc_thresh1 = 512
net.ipv6.neigh.default.gc_thresh2 = 2048
net.ipv6.neigh.default.gc_thresh3 = 4096

# 连接跟踪上限与超时回收（配合原生 modules.d 4:1 hashsize；UDP 流 180s 防 HY2/游戏断流）
net.netfilter.nf_conntrack_max = ${CONNTRACK_MAX}
net.netfilter.nf_conntrack_tcp_timeout_established = 7200
net.netfilter.nf_conntrack_udp_timeout = 30
net.netfilter.nf_conntrack_udp_timeout_stream = 180

# UDP / QUIC (Hysteria2) 与 2.5G/10G 高速链路缓冲区调优
net.core.somaxconn = 4096
net.core.optmem_max = 65536
net.core.rmem_default = 1048576
net.core.wmem_default = 1048576
net.core.rmem_max = 16777216
net.core.wmem_max = 16777216
net.ipv4.udp_rmem_min = 16384
net.ipv4.udp_wmem_min = 16384

# TCP (VLESS / TLS / BBRv3) 高并发低延迟调优
net.ipv4.tcp_rmem = 4096 131072 16777216
net.ipv4.tcp_wmem = 4096 65536 16777216
net.ipv4.tcp_notsent_lowat = 131072
net.ipv4.tcp_fastopen = 3
net.ipv4.tcp_mtu_probing = 1
net.ipv4.tcp_slow_start_after_idle = 0
net.ipv4.tcp_max_syn_backlog = 4096
net.ipv4.tcp_tw_reuse = 1
net.ipv4.tcp_max_tw_buckets = ${TW_BUCKETS}
net.ipv4.ip_local_port_range = 10240 65535
net.ipv4.tcp_fin_timeout = 15
net.ipv4.tcp_keepalive_time = 600
net.ipv4.tcp_keepalive_intvl = 30
net.ipv4.tcp_keepalive_probes = 3

# 7x24 长期开机稳定性加固：原子内存预留防 DMA 分配失败、I/O 脏页限流、异常自动复位
vm.min_free_kbytes = 16384
vm.dirty_ratio = 15
vm.dirty_background_ratio = 5
vm.oom_kill_allocating_task = 1
kernel.panic = 10
kernel.panic_on_oops = 1
EOF

# 4. 物理网卡热插拔稳态调优：安全封顶 Ring Buffer (<=1024 防 DMA 耗尽/TX hang) + 关闭 2.5G EEE 节能
mkdir -p files/etc/hotplug.d/net
cat << 'EOF' > files/etc/hotplug.d/net/99-nic-tuning
#!/bin/sh

[ "${ACTION}" = "add" ] || [ "${ACTION}" = "up" ] || exit 0
case "${INTERFACE}" in
  eth[0-9]*) ;;
  *) exit 0 ;;
esac

command -v ethtool >/dev/null 2>&1 || exit 0

# 读取网卡允许的最大 Ring Buffer，并安全封顶在 1024（兼顾 2.5G 小包突发与长期 DMA 内存稳定性）
MAX_RX="$(ethtool -g "${INTERFACE}" 2>/dev/null | awk '/Pre-set maximums:/{f=1;next} /Current hardware settings:/{f=0} f && /^RX:/{print $2; exit}')"
MAX_TX="$(ethtool -g "${INTERFACE}" 2>/dev/null | awk '/Pre-set maximums:/{f=1;next} /Current hardware settings:/{f=0} f && /^TX:/{print $2; exit}')"
CUR_RX="$(ethtool -g "${INTERFACE}" 2>/dev/null | awk '/Current hardware settings:/{f=1;next} f && /^RX:/{print $2; exit}')"
CUR_TX="$(ethtool -g "${INTERFACE}" 2>/dev/null | awk '/Current hardware settings:/{f=1;next} f && /^TX:/{print $2; exit}')"
if [ -n "${MAX_RX}" ] && [ "${MAX_RX}" -gt 0 ] 2>/dev/null && [ -n "${MAX_TX}" ] && [ "${MAX_TX}" -gt 0 ] 2>/dev/null; then
  TARGET_RX="${MAX_RX}"
  TARGET_TX="${MAX_TX}"
  [ "${TARGET_RX}" -gt 1024 ] && TARGET_RX=1024
  [ "${TARGET_TX}" -gt 1024 ] && TARGET_TX=1024
  if [ "${CUR_RX}" != "${TARGET_RX}" ] || [ "${CUR_TX}" != "${TARGET_TX}" ]; then
    ethtool -G "${INTERFACE}" rx "${TARGET_RX}" tx "${TARGET_TX}" 2>/dev/null || true
  fi
fi

# 关闭 EEE (Energy Efficient Ethernet)，消除 2.5G RTL8125B / i225 / i226 低载小包唤醒抖动与偶发断流
ethtool --set-eee "${INTERFACE}" eee off 2>/dev/null || true
EOF

# 5. 首次启动默认 UCI 与原生 modules.d 配置（一次性执行后由 OpenWrt 自动清理，零自定义常驻服务）
mkdir -p files/etc/uci-defaults
cat << EOF > files/etc/uci-defaults/99-custom-defaults
#!/bin/sh

# 时区 Asia/Shanghai + 固定 128KB 内存环形日志（保护 TF 卡寿命、防止长期开机日志撑爆内存）
uci set system.@system[0].timezone='CST-8'
uci set system.@system[0].zonename='Asia/Shanghai'
uci set system.@system[0].log_size='128'
uci commit system

# 默认主题保持官方 bootstrap，界面保留中英双语且默认简体中文
if uci -q get luci.main >/dev/null 2>&1; then
  uci set luci.main.lang='zh_cn'
  uci commit luci
fi

# 使用 OpenWrt 原生 /etc/modules.d/ 传参机制设置 nf_conntrack 4:1 hashsize（零自定义 init 服务）
if [ -f /etc/modules.d/nf-conntrack ]; then
  sed -i 's/^nf_conntrack.*/nf_conntrack hashsize=${CONNTRACK_HASH}/' /etc/modules.d/nf-conntrack
fi
if [ -w /sys/module/nf_conntrack/parameters/hashsize ]; then
  echo ${CONNTRACK_HASH} > /sys/module/nf_conntrack/parameters/hashsize 2>/dev/null || true
fi

# 全链路双栈网络配置：LAN 分配 /64 公网前缀，WAN6 自动申请地址与前缀，开启 Packet Steering
uci set network.globals.packet_steering='1'
uci set network.lan.ip6assign='64'
# 关闭 br-lan STP，消除内核 failed to start userspace STP 日志并加快网桥启动
idx=0
while uci -q get "network.@device[\$idx]" >/dev/null 2>&1; do
  if [ "\$(uci -q get "network.@device[\$idx].name")" = "br-lan" ]; then
    uci set "network.@device[\$idx].stp=0"
  fi
  idx=\$((idx + 1))
done
if uci -q get network.wan6 >/dev/null 2>&1; then
  uci set network.wan6.reqaddress='try'
  uci set network.wan6.reqprefix='auto'
fi
uci commit network

# 全链路双栈 DNS 与 RA/DHCPv6 服务（dnsmasq-full + odhcpd-ipv6only）
if uci -q get dhcp.@dnsmasq[0] >/dev/null 2>&1; then
  uci set dhcp.@dnsmasq[0].filter_aaaa='0'
  uci set dhcp.@dnsmasq[0].localservice='1'
  uci set dhcp.@dnsmasq[0].rebind_protection='1'
  uci set dhcp.@dnsmasq[0].rebind_localhost='1'
  uci set dhcp.@dnsmasq[0].cachesize='4096'
fi
if uci -q get dhcp.lan >/dev/null 2>&1; then
  uci set dhcp.lan.ra='server'
  uci set dhcp.lan.dhcpv6='server'
  uci set dhcp.lan.ra_slaac='1'
  uci set dhcp.lan.ra_default='0'
  uci set dhcp.lan.ra_lifetime='1800'
  uci set dhcp.lan.dns_service='1'
  uci -q delete dhcp.lan.ra_flags
  uci add_list dhcp.lan.ra_flags='managed-config'
  uci add_list dhcp.lan.ra_flags='other-config'
fi
uci commit dhcp

# 启用 firewall4 原生 Software Flow Offloading、FullCone NAT 与 WAN MSS/MTU 钳制（保障双栈 PPPoE 正常）
if uci -q get firewall.@defaults[0] >/dev/null 2>&1; then
  uci set firewall.@defaults[0].flow_offloading='1'
  uci set firewall.@defaults[0].fullcone='1'
  if [ "\$(uci -q get firewall.@zone[1].name)" = "wan" ]; then
    uci set firewall.@zone[1].fullcone='1'
    uci set firewall.@zone[1].mtu_fix='1'
  fi
  uci commit firewall
fi

# x86_64 启用 irqbalance 多核中断均衡（R66S 未安装 irqbalance，走专属精确绑核）
if uci -q get irqbalance.irqbalance >/dev/null 2>&1; then
  uci set irqbalance.irqbalance.enabled='1'
  uci commit irqbalance
fi

exit 0
EOF
chmod +x files/etc/uci-defaults/99-custom-defaults

# 6. 电犀牛 R66S (RK3568 4x Cortex-A55 + 双 2.5G RTL8125B) 专属硬中断精确绑核 + RPS/XPS + 调频特调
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
  [ -w "${rxq}/rps_flow_cnt" ] && echo 4096 > "${rxq}/rps_flow_cnt" 2>/dev/null || true
done

for txq in /sys/class/net/"${INTERFACE}"/queues/tx-*; do
  [ -w "${txq}/xps_cpus" ] && echo "${XPS_MASK}" > "${txq}/xps_cpus" 2>/dev/null || true
done
EOF

  # 使用 OpenWrt 原生 /etc/rc.local 持久化写入 Linux 7.3 schedutil rate_limit_us=500
  # （schedutil 调度器本身已在内核编译期设为默认，重启持久生效且零自定义 init 服务）
  mkdir -p files/etc
  cat << 'EOF' > files/etc/rc.local
# Put your custom commands here that should be executed once
# the system init finished. By default this file does nothing.

if [ -w /sys/devices/system/cpu/cpufreq/schedutil/rate_limit_us ]; then
	echo 500 > /sys/devices/system/cpu/cpufreq/schedutil/rate_limit_us 2>/dev/null || true
fi

exit 0
EOF
fi
