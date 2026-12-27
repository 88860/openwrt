#!/usr/bin/env bash
set -euo pipefail

# 在 ./scripts/feeds install -a 之后、make defconfig 之前执行
# 纯编译期固化原则：所有系统/网络/防火墙/LuCI/面板/内核参数均在编译期直接写入源码与静态配置文件，
# 固件内零自定义 uci-defaults、零自定义 rc.local、零自定义 hotplug.d、零自定义 /etc/init.d/ 开机脚本。
# 1. 编译期固化默认 LAN IP、主机名、时区、数据包引导(全部 CPU)、双栈网络/DNS、LuCI 中文与 irqbalance
# 2. 彻底剔除 LuCI「系统 -> LED 配置」与「系统 -> 插件」菜单（leds / plugins）
# 2b. 改造 ddns-scripts 主包内嵌 5 家主流服务商
# 2c. 首页原生系统概览扩展（rpcd-mod-ucode，零常驻进程）：CPU 使用率 / CPU 温度 / 硬盘温度
# 2d. Nikki 仅保留 Zashboard 单一面板并在编译期预置离线面板文件
# 3. 编译期直接写入静态 /etc/sysctl.conf 与 /etc/modules.d/nf-conntrack（零开机脚本）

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

# 1. 编译期直接固化系统、网络、双栈 DNS、LuCI 语言与 irqbalance 默认配置（零开机脚本）
CFG_GEN="package/base-files/files/bin/config_generate"
if [ -f "${CFG_GEN}" ]; then
  if [ "${LAN_IP}" != "192.168.1.1" ]; then
    sed -i "s/192\.168\.1\.1/${LAN_IP}/g" "${CFG_GEN}"
  fi
  if [ "${HOSTNAME}" != "OpenWrt" ]; then
    sed -i "s/hostname='OpenWrt'/hostname='${HOSTNAME}'/g" "${CFG_GEN}"
  fi
  python3 - "${CFG_GEN}" << 'PYEOF'
import sys
from pathlib import Path

p = Path(sys.argv[1])
text = p.read_text(encoding="utf-8")

# 1a) 时区固化为 Asia/Shanghai (CST-8)
text = text.replace("set system.@system[-1].timezone='GMT0'", "set system.@system[-1].timezone='CST-8'", 1)
text = text.replace("set system.@system[-1].zonename='UTC'", "set system.@system[-1].zonename='Asia/Shanghai'", 1)

# 1b) 数据包引导默认开启全部 CPU (packet_steering='2')
old_globals = "\t\tset network.globals.dhcp_default_duid='auto'\n"
new_globals = "\t\tset network.globals.dhcp_default_duid='auto'\n\t\tset network.globals.packet_steering='2'\n"
if "packet_steering='2'" not in text:
    if old_globals not in text:
        raise SystemExit("Failed to find network.globals anchor in config_generate")
    text = text.replace(old_globals, new_globals, 1)

# 1c) LAN 默认分配 /64 公网前缀
text = text.replace("uci set network.$1.ip6assign='60'", "uci set network.$1.ip6assign='64'", 1)

# 1d) WAN6 默认自动申请地址与前缀 (reqaddress=try, reqprefix=auto)
old_wan6 = "\t\t\t\t\tset network.${1}6.proto='dhcpv6'\n"
new_wan6 = (
    "\t\t\t\t\tset network.${1}6.proto='dhcpv6'\n"
    "\t\t\t\t\tset network.${1}6.reqaddress='try'\n"
    "\t\t\t\t\tset network.${1}6.reqprefix='auto'\n"
)
if "reqaddress='try'" not in text and old_wan6 in text:
    text = text.replace(old_wan6, new_wan6)

p.write_text(text, encoding="utf-8")
print("[diy-part2] Baked timezone, packet_steering=2 (all CPUs), ip6assign=64 & wan6 into config_generate")
PYEOF
fi

DHCP_CONF="package/network/services/dnsmasq/files/dhcp.conf"
if [ -f "${DHCP_CONF}" ]; then
  python3 - "${DHCP_CONF}" << 'PYEOF'
import sys
from pathlib import Path

p = Path(sys.argv[1])
text = p.read_text(encoding="utf-8")
text = text.replace("option cachesize\t1000", "option cachesize\t4096", 1)
text = text.replace("\toption ra\tserver\n", "\toption ra\thybrid\n", 1)
old_lan = "\toption dhcpv6\tserver\n"
new_lan = (
    "\toption dhcpv6\thybrid\n"
    "\toption ndp\thybrid\n"
    "\toption ra_default\t0\n"
    "\toption ra_lifetime\t1800\n"
    "\toption dns_service\t1\n"
)
if "option ra_default" not in text:
    if old_lan not in text:
        raise SystemExit("Failed to find dhcp lan anchor in dhcp.conf")
    text = text.replace(old_lan, new_lan, 1)
if "config dhcp wan6" not in text:
    text = text.rstrip() + (
        "\n\nconfig dhcp wan6\n"
        "\toption interface\twan6\n"
        "\toption ignore\t1\n"
        "\toption master\t1\n"
        "\toption ra\thybrid\n"
        "\toption dhcpv6\thybrid\n"
        "\toption ndp\thybrid\n"
        "\nconfig dhcp wan_6\n"
        "\toption interface\twan_6\n"
        "\toption ignore\t1\n"
        "\toption master\t1\n"
        "\toption ra\thybrid\n"
        "\toption dhcpv6\thybrid\n"
        "\toption ndp\thybrid\n"
    )
p.write_text(text, encoding="utf-8")
print("[diy-part2] Baked dual-stack DNS & native IPv6 hybrid (server/relay auto) into dhcp.conf")
PYEOF
fi

ODHCPD_DEF="package/network/services/odhcpd/files/odhcpd.defaults"
if [ -f "${ODHCPD_DEF}" ]; then
  python3 - "${ODHCPD_DEF}" << 'PYEOF'
import sys
from pathlib import Path

p = Path(sys.argv[1])
text = p.read_text(encoding="utf-8")
if "V6MODE=server" in text:
    text = text.replace("V6MODE=server", "V6MODE=hybrid", 1)
if "set dhcp.lan.ndp=" not in text:
    anchor = "set dhcp.lan.ra=$V6MODE\n"
    if anchor not in text:
        raise SystemExit("Failed to find dhcp.lan.ra anchor in odhcpd.defaults")
    text = text.replace(anchor, anchor + "set dhcp.lan.ndp=$V6MODE\n", 1)
p.write_text(text, encoding="utf-8")
print("[diy-part2] Patched odhcpd.defaults to preserve IPv6 hybrid mode on first boot")
PYEOF
fi

ODHCPD_PATCH_DIR="package/network/services/odhcpd/patches"
if [ -d "package/network/services/odhcpd" ]; then
  mkdir -p "${ODHCPD_PATCH_DIR}"
  cat << 'ODHCPD_PATCH_EOF' > "${ODHCPD_PATCH_DIR}/900-relay-rewrite-dns-when-dns-service-enabled.patch"
From: OpenWrt Custom <noreply@openwrt.org>
Subject: [PATCH] relay: rewrite relayed RA/DHCPv6 DNS to local interface when dns_service is enabled

In RA/DHCPv6 relay (and hybrid-without-PD) mode, upstream routers often
advertise their WAN-side link-local address (fe80::/10) as RDNSS/DNS, which is
unreachable from LAN clients across L2 boundaries (openwrt/odhcpd#218).
When dns_service=1 is enabled on the downstream interface, rewrite relayed
DNS entries to the local interface IPv6 address (or configured list dns),
matching server-mode behavior.

--- a/src/router.c
+++ b/src/router.c
@@ -1359,7 +1359,7 @@ static void forward_router_advertisement(const struct interface *iface, uint8_t
 		}
 
 		/* If we have to rewrite DNS entries */
-		if (c->always_rewrite_dns && dns_addrs6 && dns_addrs6_cnt > 0) {
+		if ((c->always_rewrite_dns || c->dns_service) && dns_addrs6 && dns_addrs6_cnt > 0) {
 			const struct in6_addr *rewrite = c->dns_addrs6;
 			struct in6_addr addr;
 			size_t rewrite_cnt = c->dns_addrs6_cnt;
--- a/src/dhcpv6.c
+++ b/src/dhcpv6.c
@@ -966,7 +966,7 @@ static void relay_client_response(uint8_t *buf, size_t len,
 	}
 
 	/* Rewrite DNS servers if requested */
-	if (iface->always_rewrite_dns && dns_addrs6 && dns_addrs6_cnt > 0) {
+	if ((iface->always_rewrite_dns || iface->dns_service) && dns_addrs6 && dns_addrs6_cnt > 0) {
 		if (is_authenticated)
 			return; /* Impossible to rewrite */
 
ODHCPD_PATCH_EOF
  echo "[diy-part2] Added odhcpd patch to rewrite relayed RA/DHCPv6 DNS when dns_service=1"
fi

LUCI_CFG="feeds/luci/modules/luci-base/root/etc/config/luci"
if [ -f "${LUCI_CFG}" ]; then
  python3 - "${LUCI_CFG}" << 'PYEOF'
import sys
from pathlib import Path

p = Path(sys.argv[1])
text = p.read_text(encoding="utf-8")
if "option lang 'auto'" in text:
    text = text.replace("option lang 'auto'", "option lang 'zh_cn'", 1)
elif "option lang 'zh_cn'" not in text:
    raise SystemExit("Failed to find option lang in /etc/config/luci")
if "option en 'English'" not in text:
    anchor = "config internal 'languages'\n"
    if anchor not in text:
        raise SystemExit("Failed to find config internal 'languages' in /etc/config/luci")
    text = text.replace(anchor, anchor + "\toption en 'English'\n", 1)
if "option mediaurlbase '/luci-static/bootstrap'" in text:
    text = text.replace("option mediaurlbase '/luci-static/bootstrap'", "option mediaurlbase '/luci-static/argon'", 1)
p.write_text(text, encoding="utf-8")
print("[diy-part2] Baked default LuCI language zh_cn, bilingual en & Argon theme into /etc/config/luci")
PYEOF
fi

LUCI_LIGHT_MK="feeds/luci/collections/luci-light/Makefile"
if [ -f "${LUCI_LIGHT_MK}" ]; then
  sed -i 's/+luci-theme-bootstrap/+luci-theme-argon/g' "${LUCI_LIGHT_MK}"
  rm -f tmp/.packageinfo
  echo "[diy-part2] Replaced luci-theme-bootstrap with luci-theme-argon in luci-light"
fi

IRQBAL_CFG="feeds/packages/utils/irqbalance/files/irqbalance.config"
if [ "${TARGET_PROFILE}" != "r66s" ] && [ -f "${IRQBAL_CFG}" ]; then
  sed -i "s/option enabled '0'/option enabled '1'/" "${IRQBAL_CFG}"
  echo "[diy-part2] Baked irqbalance enabled=1 for x86_64"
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
for init_file in package/base-files/files/etc/init.d/led package/base-files/files/etc/init.d/gpio_switch; do
  if [ -f "${init_file}" ]; then
    rm -f "${init_file}"
    echo "[diy-part2] Removed ${init_file}"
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

# 2c. LuCI 首页系统状态扩展（原生 rpcd-mod-ucode，零常驻守护进程）：
#     新增 CPU 使用率、CPU 温度与硬盘温度（NVMe/SATA hwmon + smartctl 非唤醒回退）及中英双语翻译
mkdir -p files/usr/share/rpcd/ucode
cat << 'SYSMETRICSEOF' > files/usr/share/rpcd/ucode/luci.sysmetrics
'use strict';

import { readfile, lsdir, realpath, access, popen } from 'fs';

function parse_millideg(path) {
	let s = readfile(path);
	if (!s) return null;
	let v = int(trim(s));
	if (v > 0 && v < 150000)
		return v / 1000.0;
	return null;
}

function read_cpu_stat() {
	let raw = readfile('/proc/stat');
	if (!raw) return null;
	let first = split(raw, '\n')[0];
	if (!first) return null;
	let m = match(first, /^cpu\s+([0-9]+)\s+([0-9]+)\s+([0-9]+)\s+([0-9]+)\s+([0-9]+)\s+([0-9]+)\s+([0-9]+)\s+([0-9]+)/);
	if (!m) return null;
	let user = int(m[1]), nice = int(m[2]), sys = int(m[3]),
	    idle = int(m[4]), iowait = int(m[5]), irq = int(m[6]),
	    softirq = int(m[7]), steal = int(m[8]);
	return {
		total: user + nice + sys + idle + iowait + irq + softirq + steal,
		idle: idle + iowait
	};
}

function read_cpu_temp() {
	let hw_dirs = lsdir('/sys/class/hwmon') || [];
	let hw_prio = [ 'coretemp', 'k10temp', 'zenpower', 'cpu_thermal', 'soc_thermal', 'acpitz' ];
	let hw_found = {};

	for (let d in hw_dirs) {
		let base = `/sys/class/hwmon/${d}`;
		let name = trim(readfile(`${base}/name`) || '');
		if (!(name in hw_prio) || (name in hw_found))
			continue;

		let temp = null;
		if (name == 'coretemp' || name == 'k10temp' || name == 'zenpower') {
			let entries = lsdir(base) || [];
			for (let e in entries) {
				let lm = match(e, /^temp([0-9]+)_label$/);
				if (!lm) continue;
				let lbl = trim(readfile(`${base}/${e}`) || '');
				if (lbl == 'Package id 0' || lbl == 'Tctl' || lbl == 'Tdie') {
					temp = parse_millideg(`${base}/temp${lm[1]}_input`);
					if (temp != null) break;
				}
			}
		}
		if (temp == null)
			temp = parse_millideg(`${base}/temp1_input`);
		if (temp != null)
			hw_found[name] = temp;
	}
	for (let prio in hw_prio) {
		if (prio in hw_found)
			return hw_found[prio];
	}

	let tz_dirs = lsdir('/sys/class/thermal') || [];
	let tz_prio = [ 'x86_pkg_temp', 'soc-thermal', 'cpu-thermal', 'cpu_thermal', 'soc_thermal', 'acpitz' ];
	let tz_found = {};
	let tz_fallback = null;

	for (let d in tz_dirs) {
		if (!match(d, /^thermal_zone[0-9]+$/))
			continue;
		let base = `/sys/class/thermal/${d}`;
		let ttype = trim(readfile(`${base}/type`) || '');
		let temp = parse_millideg(`${base}/temp`);
		if (temp == null)
			continue;
		if (tz_fallback == null)
			tz_fallback = temp;
		if ((ttype in tz_prio) && !(ttype in tz_found))
			tz_found[ttype] = temp;
	}
	for (let prio in tz_prio) {
		if (prio in tz_found)
			return tz_found[prio];
	}
	return tz_fallback;
}

function read_smartctl_temp(dev) {
	if (!access('/usr/sbin/smartctl', 'x'))
		return null;
	for (let flag in [ '', '-d sat ' ]) {
		let fd = popen(`/usr/sbin/smartctl -n standby ${flag}-A /dev/${dev} 2>/dev/null`);
		if (!fd) continue;
		let out = fd.read('all') || '';
		fd.close();
		let m = match(out, /(?:^|\n)\s*(?:194|190)\s+\S+\s+\S+\s+\S+\s+\S+\s+\S+\s+\S+\s+\S+\s+\S+\s+([0-9]+)/);
		if (!m)
			m = match(out, /(?:^|\n)Temperature:\s+([0-9]+)\s+Celsius/);
		if (m) {
			let v = int(m[1]);
			if (v > 0 && v < 120)
				return v + 0.0;
		}
	}
	return null;
}

function read_disk_temps() {
	let seen = {};
	let disks = [];
	let hw_dirs = lsdir('/sys/class/hwmon') || [];

	for (let d in hw_dirs) {
		let base = `/sys/class/hwmon/${d}`;
		let name = trim(readfile(`${base}/name`) || '');
		if (name != 'nvme' && name != 'drivetemp')
			continue;
		let temp = parse_millideg(`${base}/temp1_input`);
		if (temp == null)
			continue;

		let devname = null;
		if (name == 'nvme') {
			let devs = lsdir(`${base}/device`) || [];
			for (let e in devs) {
				if (match(e, /^nvme[0-9]+n[0-9]+$/)) {
					devname = e;
					break;
				}
			}
			if (!devname) {
				let rp = realpath(`${base}/device`);
				if (rp) {
					let parts = split(rp, '/');
					devname = parts[length(parts) - 1];
				}
			}
		} else {
			let blks = lsdir(`${base}/device/block`) || [];
			if (length(blks) > 0)
				devname = blks[0];
		}
		devname = devname || name;
		if (!(devname in seen)) {
			seen[devname] = true;
			push(disks, { name: devname, temp: temp });
		}
	}

	let blk_dirs = lsdir('/sys/block') || [];
	for (let b in blk_dirs) {
		if (!match(b, /^sd[a-z]+$/) || (b in seen))
			continue;
		let temp = read_smartctl_temp(b);
		if (temp != null) {
			seen[b] = true;
			push(disks, { name: b, temp: temp });
		}
	}

	sort(disks, (a, b) => (a.name < b.name) ? -1 : (a.name > b.name ? 1 : 0));
	return disks;
}

const methods = {
	get: {
		call: function() {
			let cpu = read_cpu_stat();
			return {
				cpu_total: cpu ? cpu.total : null,
				cpu_idle: cpu ? cpu.idle : null,
				cpu_temp: read_cpu_temp(),
				disks: read_disk_temps()
			};
		}
	}
};

return { 'luci.sysmetrics': methods };
SYSMETRICSEOF

STATUS_ACL="feeds/luci/modules/luci-mod-status/root/usr/share/rpcd/acl.d/luci-mod-status-index.json"
if [ -f "${STATUS_ACL}" ]; then
  python3 - "${STATUS_ACL}" << 'PYEOF'
import json, sys
from pathlib import Path

p = Path(sys.argv[1])
data = json.loads(p.read_text(encoding="utf-8"))
ubus = data.setdefault("luci-mod-status-index", {}).setdefault("read", {}).setdefault("ubus", {})
ubus["luci.sysmetrics"] = ["get"]
p.write_text(json.dumps(data, indent="\t", ensure_ascii=False) + "\n", encoding="utf-8")
print("[diy-part2] Added luci.sysmetrics ACL to luci-mod-status-index.json")
PYEOF
fi

SYSTEM_JS="feeds/luci/modules/luci-mod-status/htdocs/luci-static/resources/view/status/include/10_system.js"
if [ -f "${SYSTEM_JS}" ]; then
  python3 - "${SYSTEM_JS}" << 'PYEOF'
import sys
from pathlib import Path

p = Path(sys.argv[1])
text = p.read_text(encoding="utf-8")

if "callSysMetrics" not in text:
    decl_anchor = "var callSystemInfo = rpc.declare({\n\tobject: 'system',\n\tmethod: 'info'\n});\n"
    decl_add = decl_anchor + """
var callSysMetrics = rpc.declare({
	object: 'luci.sysmetrics',
	method: 'get'
});

var prevCpu = null;
var lastCpuUsage = null;
"""
    if decl_anchor not in text:
        raise SystemExit("Failed to find callSystemInfo anchor in 10_system.js")
    text = text.replace(decl_anchor, decl_add, 1)

    load_old = """\tload: function() {
\t\treturn Promise.all([
\t\t\tL.resolveDefault(callSystemBoard(), {}),
\t\t\tL.resolveDefault(callSystemInfo(), {}),
\t\t\tL.resolveDefault(callLuciVersion(), { revision: _('unknown version'), branch: 'LuCI' }),
\t\t\tL.resolveDefault(callGetUnixtime(), 0),
\t\t\tuci.load('system')
\t\t]);
\t},"""
    load_new = """\tload: function() {
\t\tvar metricsPromise = L.resolveDefault(callSysMetrics(), {}).then(function(m) {
\t\t\tif (prevCpu == null && m && typeof m.cpu_total === 'number' && typeof m.cpu_idle === 'number') {
\t\t\t\tprevCpu = { total: m.cpu_total, idle: m.cpu_idle };
\t\t\t\treturn new Promise(function(resolve) {
\t\t\t\t\twindow.setTimeout(function() {
\t\t\t\t\t\tL.resolveDefault(callSysMetrics(), m).then(resolve);
\t\t\t\t\t}, 250);
\t\t\t\t});
\t\t\t}
\t\t\treturn m;
\t\t});

\t\treturn Promise.all([
\t\t\tL.resolveDefault(callSystemBoard(), {}),
\t\t\tL.resolveDefault(callSystemInfo(), {}),
\t\t\tL.resolveDefault(callLuciVersion(), { revision: _('unknown version'), branch: 'LuCI' }),
\t\t\tL.resolveDefault(callGetUnixtime(), 0),
\t\t\tuci.load('system'),
\t\t\tmetricsPromise
\t\t]);
\t},"""
    if load_old not in text:
        raise SystemExit("Failed to find load() block in 10_system.js")
    text = text.replace(load_old, load_new, 1)

    render_old = "\t\t    unixtime    = data[3];\n"
    render_new = "\t\t    unixtime    = data[3],\n\t\t    sysmetrics  = data[5] || {};\n"
    if render_old not in text:
        raise SystemExit("Failed to find unixtime binding in 10_system.js")
    text = text.replace(render_old, render_new, 1)

    fields_old = """\t\tvar fields = ["""
    fields_prefix = """\t\tvar cpuUsageStr = null;
\t\tif (typeof sysmetrics.cpu_total === 'number' && typeof sysmetrics.cpu_idle === 'number') {
\t\t\tif (prevCpu != null) {
\t\t\t\tvar dTotal = sysmetrics.cpu_total - prevCpu.total;
\t\t\t\tvar dIdle  = sysmetrics.cpu_idle - prevCpu.idle;
\t\t\t\tif (dTotal > 0) {
\t\t\t\t\tvar pct = Math.max(0, Math.min(100, ((dTotal - dIdle) / dTotal) * 100));
\t\t\t\t\tlastCpuUsage = '%.1f%%'.format(pct);
\t\t\t\t}
\t\t\t}
\t\t\tprevCpu = { total: sysmetrics.cpu_total, idle: sysmetrics.cpu_idle };
\t\t\tcpuUsageStr = lastCpuUsage;
\t\t}

\t\tvar cpuTempStr = (typeof sysmetrics.cpu_temp === 'number')
\t\t\t? '%.1f °C'.format(sysmetrics.cpu_temp)
\t\t\t: '-';

\t\tvar diskTempStr = (Array.isArray(sysmetrics.disks) && sysmetrics.disks.length > 0)
\t\t\t? sysmetrics.disks.map(function(d) {
\t\t\t\treturn '%s: %.1f °C'.format(d.name, d.temp);
\t\t\t}).join(', ')
\t\t\t: null;

\t\tvar fields = ["""
    if fields_old not in text:
        raise SystemExit("Failed to find fields array in 10_system.js")
    text = text.replace(fields_old, fields_prefix, 1)

    load_avg_old = """\t\t\t_('Load Average'),     Array.isArray(systeminfo.load) ? '%.2f, %.2f, %.2f'.format(
\t\t\t\tsysteminfo.load[0] / 65535.0,
\t\t\t\tsysteminfo.load[1] / 65535.0,
\t\t\t\tsysteminfo.load[2] / 65535.0
\t\t\t) : null
\t\t];"""
    load_avg_new = """\t\t\t_('CPU Usage'),        cpuUsageStr,
\t\t\t_('Load Average'),     Array.isArray(systeminfo.load) ? '%.2f, %.2f, %.2f'.format(
\t\t\t\tsysteminfo.load[0] / 65535.0,
\t\t\t\tsysteminfo.load[1] / 65535.0,
\t\t\t\tsysteminfo.load[2] / 65535.0
\t\t\t) : null,
\t\t\t_('CPU Temperature'),  cpuTempStr
\t\t];
\t\tif (diskTempStr != null)
\t\t\tfields.push(_('Disk Temperature'), diskTempStr);"""
    if load_avg_old not in text:
        raise SystemExit("Failed to find Load Average block in 10_system.js")
    text = text.replace(load_avg_old, load_avg_new, 1)

    p.write_text(text, encoding="utf-8")
    print("[diy-part2] Patched 10_system.js with CPU usage, CPU temperature & disk temperature")
PYEOF
fi

BASE_ZH_PO="feeds/luci/modules/luci-base/po/zh_Hans/base.po"
if [ -f "${BASE_ZH_PO}" ]; then
  sed '/^# BEGIN custom-sysmetrics$/,/^# END custom-sysmetrics$/d' "${BASE_ZH_PO}" > "${BASE_ZH_PO}.tmp"
  mv "${BASE_ZH_PO}.tmp" "${BASE_ZH_PO}"
  cat << 'POEOF' >> "${BASE_ZH_PO}"
# BEGIN custom-sysmetrics
msgid "CPU Usage"
msgstr "CPU 使用率"

msgid "CPU Temperature"
msgstr "CPU 温度"

msgid "Disk Temperature"
msgstr "硬盘温度"
# END custom-sysmetrics
POEOF
  echo "[diy-part2] Added zh_Hans translations for CPU usage / CPU temp / Disk temp"
fi

# 2c-fix. 消除 OpenWrt-nikki 中 mihomo-alpha 与 mihomo-meta 互相 CONFLICTS 导致的 Kconfig 循环依赖
#         仅保留默认稳定版 mihomo-meta（PROVIDES:=mihomo）
if [ -d "feeds/nikki/mihomo-alpha" ] || [ -L "package/feeds/nikki/mihomo-alpha" ]; then
  rm -rf package/feeds/nikki/mihomo-alpha feeds/nikki/mihomo-alpha
  if [ -f "feeds/nikki/mihomo-meta/Makefile" ]; then
    sed -i '/^[[:space:]]*CONFLICTS:=mihomo-alpha$/d' feeds/nikki/mihomo-meta/Makefile
  fi
  rm -rf tmp
  echo "[diy-part2] Removed mihomo-alpha and resolved Kconfig recursive dependency in mihomo-meta"
fi

# 2d. Nikki 仅保留 Zashboard 单一面板，并在编译期预置 Zashboard 静态文件至 /etc/nikki/run/ui
NIKKI_MIXIN_JS="feeds/nikki/luci-app-nikki/htdocs/luci-static/resources/view/nikki/mixin.js"
if [ -f "${NIKKI_MIXIN_JS}" ]; then
  python3 - "${NIKKI_MIXIN_JS}" << 'PYEOF'
import sys
from pathlib import Path

p = Path(sys.argv[1])
lines = p.read_text(encoding="utf-8").splitlines(keepends=True)
out = [
    ln for ln in lines
    if not any(panel in ln for panel in ("metacubexd", "Yacd-meta", "Razord-meta"))
]
if len(out) == len(lines):
    raise SystemExit("Failed to prune extra dashboard options from nikki mixin.js")
p.write_text("".join(out), encoding="utf-8")
print("[diy-part2] Pruned extra Nikki dashboards; only Zashboard remains")
PYEOF
fi

if [ -d "feeds/nikki/nikki" ]; then
  ZASH_TMP="$(mktemp -d)"
  curl -fsSL "https://github.com/Zephyruso/zashboard/archive/refs/heads/gh-pages.zip" -o "${ZASH_TMP}/zashboard.zip"
  unzip -q "${ZASH_TMP}/zashboard.zip" -d "${ZASH_TMP}/out"
  mkdir -p files/etc/nikki/run/ui
  rm -rf files/etc/nikki/run/ui/*
  cp -a "${ZASH_TMP}/out/zashboard-gh-pages/." files/etc/nikki/run/ui/
  rm -rf "${ZASH_TMP}"
  curl -fsSL "https://github.com/MetaCubeX/meta-rules-dat/releases/latest/download/geosite.dat"       -o files/etc/nikki/run/GeoSite.dat
  curl -fsSL "https://github.com/MetaCubeX/meta-rules-dat/releases/latest/download/geoip.dat"         -o files/etc/nikki/run/GeoIP.dat
  curl -fsSL "https://github.com/MetaCubeX/meta-rules-dat/releases/latest/download/country.mmdb"      -o files/etc/nikki/run/country.mmdb
  curl -fsSL "https://github.com/MetaCubeX/meta-rules-dat/releases/latest/download/GeoLite2-ASN.mmdb" -o files/etc/nikki/run/ASN.mmdb
  echo "[diy-part2] Pre-bundled Zashboard & latest GeoSite/GeoIP/MMDB/ASN into files/etc/nikki/run"
fi

NIKKI_CONF="feeds/nikki/nikki/files/nikki.conf"
if [ -f "${NIKKI_CONF}" ]; then
  python3 - "${NIKKI_CONF}" << 'PYEOF'
import sys
from pathlib import Path

p = Path(sys.argv[1])
text = p.read_text(encoding="utf-8")
replacements = [
    (
        "\toption 'ipv6' '1'\n",
        "\toption 'ipv6' '1'\n\toption 'unify_delay' '1'\n\toption 'tcp_concurrent' '1'\n",
    ),
    ("\toption 'dns_mode' 'fake-ip'\n", "\toption 'dns_mode' 'redir-host'\n"),
    ("\toption 'fake_ip_range' '198.18.0.1/16'\n", ""),
    ("\toption 'fake_ip_cache' '1'\n", "\toption 'fake_ip_cache' '0'\n"),
    (
        "\toption 'sniffer_sniff' '0'\n",
        "\toption 'sniffer' '1'\n\toption 'sniffer_sniff_dns_mapping' '1'\n\toption 'sniffer_sniff_pure_ip' '1'\n\toption 'sniffer_sniff' '1'\n\toption 'geox_auto_update' '1'\n\toption 'geox_update_interval' '24'\n",
    ),
    ("\toption 'fake_ip_ping_hijack' '1'\n", "\toption 'fake_ip_ping_hijack' '0'\n"),
]
for old, new in replacements:
    if old not in text:
        raise SystemExit(f"Failed to find {old!r} in nikki.conf")
    text = text.replace(old, new, 1)
p.write_text(text, encoding="utf-8")
print("[diy-part2] Baked Nikki defaults: redir-host, no Fake-IP, sniffer, unify_delay, tcp_concurrent, GeoX auto-update")
PYEOF
fi

NIKKI_INIT="feeds/nikki/nikki/files/uci-defaults/init.sh"
if [ -f "${NIKKI_INIT}" ]; then
  python3 - "${NIKKI_INIT}" << 'PYEOF'
import sys
from pathlib import Path

p = Path(sys.argv[1])
text = p.read_text(encoding="utf-8")
old_gen = "random=$(awk 'BEGIN{srand(); printf \"%06d\", int(rand() * 1000000)}')"
new_gen = "random=$(dd if=/dev/urandom bs=512 count=1 2>/dev/null | tr -dc 'A-Za-z0-9_.*@!~-' | head -c 32)"
if old_gen not in text:
    raise SystemExit("Failed to find default api_secret generator in nikki init.sh")
text = text.replace(old_gen, new_gen, 1)
p.write_text(text, encoding="utf-8")
print("[diy-part2] Upgraded Nikki first-boot api_secret to 32-char cryptographic random string")
PYEOF
fi

# 3. 直接写入系统默认 /etc/sysctl.conf（OpenWrt 最后加载、最高优先级，不新建 99-*.conf）
#    覆盖拨号主路由 / 旁路由 / 代理客户端（VLESS TCP + Hysteria2 QUIC/UDP）全场景
mkdir -p files/etc
cat << EOF > files/etc/sysctl.conf
# BBRv3 + FQ 精确 Pacing + ECN 协商（充分发挥 Linux 7.4 BBRv3 拥塞响应）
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

# 3b. 编译期静态写入 /etc/modules.d/nf-conntrack 4:1 hashsize 参数（零开机脚本）
mkdir -p files/etc/modules.d
cat << EOF > files/etc/modules.d/nf-conntrack
nf_conntrack hashsize=${CONNTRACK_HASH}
EOF
