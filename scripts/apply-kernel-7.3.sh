#!/usr/bin/env bash
set -euo pipefail

# 在官方原生 openwrt/openwrt (main) 源码树根目录下执行
# 前置条件：已完成 ./scripts/feeds update -a && ./scripts/feeds install -a
# 功能：
#   1. 仅叠加 Linux 7.3.8 内核树与内核构建定义（来自 openwrt-migration/openwrt73）
#      保留官方 openwrt/openwrt main 的全部用户态、feeds、工具链与 firewall4
#   2. 集成 Linux 7.3 BBRv3 补丁并默认启用 bbr + fq
#   3. 集成原生 nftables / firewall4 FullCone NAT（SONiC FullCone，仅 nftables，不引入 iptables/fw3）

TARGET_ARCH="${1:-x86}"
case "${TARGET_ARCH}" in
  x86|rockchip) ;;
  *)
    echo "Error: unsupported target arch '${TARGET_ARCH}' (expected: x86 or rockchip)" >&2
    exit 1
    ;;
esac

if [ ! -d "./target/linux/generic" ] || [ ! -d "./package/network/config/firewall4" ]; then
  echo "Error: must be run from the root of an OpenWrt source tree." >&2
  exit 1
fi

TMPDIR="$(mktemp -d)"
cleanup() {
  if [ -d "${TMPDIR}" ]; then
    find "${TMPDIR}" -mindepth 1 -delete || true
    rmdir "${TMPDIR}" || true
  fi
}
trap cleanup EXIT

echo "[kernel-7.3] Target architecture: ${TARGET_ARCH}"

# ---------------------------------------------------------------------------
# 1. 仅叠加 Linux 7.3.8 内核树（来自 OpenWrt 官方社区迁移仓库 openwrt-migration/openwrt73）
# ---------------------------------------------------------------------------
echo "[kernel-7.3] Cloning openwrt-migration/openwrt73 (branch: ${TARGET_ARCH})..."
git clone --depth 1 --single-branch --branch "${TARGET_ARCH}" \
  https://github.com/openwrt-migration/openwrt73.git "${TMPDIR}/openwrt73"

SRC73="${TMPDIR}/openwrt73"

# 1a. Generic 7.3 内核补丁、配置与版本校验文件
for item in backport-7.3 config-7.3 hack-7.3 kernel-7.3 pending-7.3; do
  if [ -e "${SRC73}/target/linux/generic/${item}" ]; then
    if [ -d "./target/linux/generic/${item}" ]; then
      find "./target/linux/generic/${item}" -mindepth 1 -delete
      rmdir "./target/linux/generic/${item}"
    fi
    cp -a "${SRC73}/target/linux/generic/${item}" "./target/linux/generic/"
  fi
done

# 1b. Generic 7.3 构建系统配套文件（仅内核编译与 kmod 打包所需）
for mkfile in include/kernel.mk include/image.mk target/linux/generic/config-filter scripts/config-filter; do
  if [ -f "${SRC73}/${mkfile}" ]; then
    cp -f "${SRC73}/${mkfile}" "./${mkfile}"
  fi
done

if [ -d "${SRC73}/package/kernel/linux/modules" ]; then
  cp -a "${SRC73}/package/kernel/linux/modules/." "./package/kernel/linux/modules/"
fi

# 1c. 目标架构（x86 或 rockchip）7.3 内核补丁、配置与 Makefile（声明 KERNEL_TESTING_PATCHVER:=7.3）
for item in Makefile config-7.3 patches-7.3; do
  if [ -e "${SRC73}/target/linux/${TARGET_ARCH}/${item}" ]; then
    if [ -d "./target/linux/${TARGET_ARCH}/${item}" ]; then
      find "./target/linux/${TARGET_ARCH}/${item}" -mindepth 1 -delete
      rmdir "./target/linux/${TARGET_ARCH}/${item}"
    fi
    cp -a "${SRC73}/target/linux/${TARGET_ARCH}/${item}" "./target/linux/${TARGET_ARCH}/"
  fi
done

echo "[kernel-7.3] Installed kernel version metadata:"
cat ./target/linux/generic/kernel-7.3

# ---------------------------------------------------------------------------
# 2. 集成 Linux 7.3 BBRv3 补丁并配置内核默认启用 BBR + FQ
# ---------------------------------------------------------------------------
echo "[kernel-7.3] Fetching Linux 7.3 BBRv3 patch..."
curl -fsSL \
  -o "./target/linux/generic/hack-7.3/990-tcp-bbrv3.patch" \
  "https://raw.githubusercontent.com/byJoey/Actions-bbr-v3/main/patches/bbrv3-linux-7.3.patch"

if [ ! -s "./target/linux/generic/hack-7.3/990-tcp-bbrv3.patch" ]; then
  echo "Error: downloaded BBRv3 patch is empty." >&2
  exit 1
fi

# 无重复符号地更新 config-7.3 中的 BBR / FQ 选项（避免 Kconfig 重复定义警告）
python3 - "./target/linux/generic/config-7.3" << 'PYEOF'
import sys
from pathlib import Path

cfg = Path(sys.argv[1])
lines = cfg.read_text(encoding="utf-8").splitlines()

overrides = {
    "CONFIG_TCP_CONG_ADVANCED": "CONFIG_TCP_CONG_ADVANCED=y",
    "CONFIG_TCP_CONG_BBR": "CONFIG_TCP_CONG_BBR=y",
    "CONFIG_DEFAULT_BBR": "CONFIG_DEFAULT_BBR=y",
    "CONFIG_DEFAULT_CUBIC": "# CONFIG_DEFAULT_CUBIC is not set",
    "CONFIG_DEFAULT_TCP_CONG": 'CONFIG_DEFAULT_TCP_CONG="bbr"',
    "CONFIG_NET_SCH_FQ": "CONFIG_NET_SCH_FQ=y",
    "CONFIG_NET_SCH_FQ_CODEL": "CONFIG_NET_SCH_FQ_CODEL=y",
}

seen = set()
out = []
for line in lines:
    matched_key = None
    for k in overrides:
        if line.startswith(f"{k}=") or line == f"# {k} is not set":
            matched_key = k
            break
    if matched_key is not None:
        if matched_key not in seen:
            out.append(overrides[matched_key])
            seen.add(matched_key)
    else:
        out.append(line)

for k, val in overrides.items():
    if k not in seen:
        out.append(val)

cfg.write_text("\n".join(out) + "\n", encoding="utf-8")
print("[kernel-7.3] Updated config-7.3 with BBRv3 + FQ defaults (zero duplicate symbols)")
PYEOF

# ---------------------------------------------------------------------------
# 3. 集成原生 nftables / firewall4 FullCone NAT（SONiC FullCone，跳过 iptables/fw3）
# ---------------------------------------------------------------------------
echo "[kernel-7.3] Cloning mufeng05/openwrt-sonic-fullcone..."
git clone --depth 1 --single-branch \
  https://github.com/mufeng05/openwrt-sonic-fullcone.git "${TMPDIR}/sonic-fullcone"

SONIC="${TMPDIR}/sonic-fullcone"

# 3a. 内核补丁（仅 nftables 路径：984 + 986 + 987，刻意跳过 985 iptables 补丁）
for patch in \
  984-add-sonic-fullcone-support.patch \
  986-add-sonic-fullcone-to-nft.patch \
  987-sonic-fullcone-fix-races-and-drops.patch; do
  cp -f "${SONIC}/kernel/${patch}" "./target/linux/generic/hack-7.3/"
done
echo "[fullcone] Applied kernel nftables FullCone patches (984, 986, 987)"

# 3b. libnftnl 补丁 + autoreconf（兼容 OpenWrt host automake 1.18）
mkdir -p ./package/libs/libnftnl/patches
cp -f "${SONIC}/patches/libnftnl/001-libnftnl-add-fullcone-expression-support.patch" \
  ./package/libs/libnftnl/patches/

NFTNL_MK="./package/libs/libnftnl/Makefile"
if [ -f "${NFTNL_MK}" ] && ! grep -q '^PKG_FIXUP:=.*autoreconf' "${NFTNL_MK}"; then
  awk '!ins && /^include \$\(INCLUDE_DIR\)\/package\.mk/ { print "PKG_FIXUP:=autoreconf"; print ""; ins=1 } { print }' \
    "${NFTNL_MK}" > "${NFTNL_MK}.tmp"
  mv "${NFTNL_MK}.tmp" "${NFTNL_MK}"
fi
echo "[fullcone] Applied libnftnl FullCone patch"

# 3c. nftables 补丁
mkdir -p ./package/network/utils/nftables/patches
cp -f "${SONIC}/patches/nftables/002-nftables-add-fullcone-expression-support.patch" \
  ./package/network/utils/nftables/patches/
cp -f "${SONIC}/patches/nftables/003-nftables-handle-fullcone-in-json-parser-and-optimizer.patch" \
  ./package/network/utils/nftables/patches/
echo "[fullcone] Applied nftables FullCone patches"

# 3d. firewall4 补丁
mkdir -p ./package/network/config/firewall4/patches
cp -f "${SONIC}/firewall/firewall4/001-sonic-fullcone.patch" \
  ./package/network/config/firewall4/patches/
echo "[fullcone] Applied firewall4 FullCone patch"

# 3e. LuCI 防火墙界面与简体中文翻译
if [ -d "./feeds/luci/applications/luci-app-firewall" ]; then
  mkdir -p ./feeds/luci/applications/luci-app-firewall/patches
  cp -f "${SONIC}/patches/luci-app-firewall/"*.patch \
    ./feeds/luci/applications/luci-app-firewall/patches/

  ZH_PO="./feeds/luci/applications/luci-app-firewall/po/zh_Hans/firewall.po"
  if [ -f "${ZH_PO}" ] && [ -f "${SONIC}/translations/zh_Hans.po" ]; then
    sed '/^# BEGIN openwrt-sonic-fullcone$/,/^# END openwrt-sonic-fullcone$/d' \
      "${ZH_PO}" > "${ZH_PO}.tmp"
    mv "${ZH_PO}.tmp" "${ZH_PO}"
    cat "${SONIC}/translations/zh_Hans.po" >> "${ZH_PO}"
  fi
  echo "[fullcone] Applied luci-app-firewall FullCone patch & zh_Hans translation"
else
  echo "Error: feeds/luci/applications/luci-app-firewall not found; run feeds install first." >&2
  exit 1
fi

echo "[kernel-7.3] All Linux 7.3.8 + BBRv3 + nftables FullCone overlays completed cleanly."
