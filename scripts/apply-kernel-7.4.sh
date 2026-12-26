#!/usr/bin/env bash
set -euo pipefail

# 在官方原生 openwrt/openwrt (main) 源码树根目录下执行
# 前置条件：已完成 ./scripts/feeds update -a && ./scripts/feeds install -a
# 功能：
#   1. 完整叠加 Linux 7.4 内核树、子目标 config-7.4 与内核构建配套文件
#      保留官方 openwrt/openwrt main 的全部用户态、feeds、工具链与 firewall4
#   2. 集成官方 google/bbr v3 适配 Linux 7.4 的补丁，并在内核 Kconfig 层原生开启
#      BBRv3 + FQ 默认队列 + PREEMPT_NONE + BPF_JIT_ALWAYS_ON + BUSY_POLL + PCIe ASPM Performance
#   3. R66S (rockchip/armv8) 在内核 Kconfig 层真正剔除非 RK3568 SoC 驱动与 R66S 不存在的硬件子系统
#   4. 集成原生 nftables / firewall4 FullCone NAT（SONiC FullCone，仅 nftables，不引入 iptables/fw3）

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

# 无重复符号地更新内核 config-7.4 的通用辅助函数（避免 Kconfig 重复定义警告）
update_kconfig() {
  local cfg_file="$1"
  shift
  python3 - "${cfg_file}" "$@" << 'PYEOF'
import sys
from pathlib import Path

cfg = Path(sys.argv[1])
pairs = sys.argv[2:]
overrides = {}
deletes = set()
for item in pairs:
    if item.startswith("-"):
        deletes.add(item[1:])
    elif item.startswith("!"):
        k = item[1:]
        overrides[k] = f"# {k} is not set"
    else:
        k, _ = item.split("=", 1)
        overrides[k] = item

lines = cfg.read_text(encoding="utf-8").splitlines()
seen = set()
out = []
for line in lines:
    if any(line.startswith(f"{k}=") or line == f"# {k} is not set" for k in deletes):
        continue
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
PYEOF
}

echo "[kernel-7.4] Target architecture: ${TARGET_ARCH}"

# ---------------------------------------------------------------------------
# 1. 仅叠加 Linux 7.4 内核树与子目标 config-7.4（来自 openwrt-migration/openwrt74）
# ---------------------------------------------------------------------------
echo "[kernel-7.4] Cloning openwrt-migration/openwrt74 (branch: ${TARGET_ARCH})..."
git clone --depth 1 --single-branch --branch "${TARGET_ARCH}" \
  https://github.com/openwrt-migration/openwrt74.git "${TMPDIR}/openwrt74"

SRC74="${TMPDIR}/openwrt74"

# 1a. Generic 7.4 内核补丁、配置与版本校验文件
for item in backport-7.4 config-7.4 hack-7.4 kernel-7.4 pending-7.4; do
  if [ -e "${SRC74}/target/linux/generic/${item}" ]; then
    if [ -d "./target/linux/generic/${item}" ]; then
      find "./target/linux/generic/${item}" -mindepth 1 -delete
      rmdir "./target/linux/generic/${item}"
    fi
    cp -a "${SRC74}/target/linux/generic/${item}" "./target/linux/generic/"
  fi
done

# 1b. Generic 7.4 构建系统配套文件（仅内核编译与 kmod 打包所需）
for mkfile in include/kernel.mk include/image.mk target/linux/generic/config-filter scripts/config-filter; do
  if [ -f "${SRC74}/${mkfile}" ]; then
    cp -f "${SRC74}/${mkfile}" "./${mkfile}"
  fi
done

if [ -d "${SRC74}/package/kernel/linux/modules" ]; then
  cp -a "${SRC74}/package/kernel/linux/modules/." "./package/kernel/linux/modules/"
  # 修复 openwrt74 全部模块依赖中遗漏 LINUX_7_4 的 +LINUX_7_3: 条件（含 kmod-phy-realtek -> kmod-phy-package 等 4 处）
  sed -i 's/+LINUX_7_3:/+(LINUX_7_3||LINUX_7_4):/g' ./package/kernel/linux/modules/*.mk
  # Linux 7.4 中 r8169 驱动新增 select PHYLINK，为 kmod-r8169 补齐 +kmod-phylink 依赖（x86_64 与 R66S 共用）
  if [ -f ./package/kernel/linux/modules/netdevices.mk ] && ! grep -q 'kmod-phy-realtek +kmod-mdio-devres +kmod-phylink' ./package/kernel/linux/modules/netdevices.mk; then
    sed -i 's/\(DEPENDS:=@PCI_SUPPORT +kmod-mii +r8169-firmware +kmod-phy-realtek +kmod-mdio-devres\)$/\1 +kmod-phylink/' ./package/kernel/linux/modules/netdevices.mk
  fi
fi

# 1c. 目标架构（x86 或 rockchip）7.4 内核补丁、配置、子目标 config-7.4 与 Makefile
for item in Makefile config-7.4 patches-7.4; do
  if [ -e "${SRC74}/target/linux/${TARGET_ARCH}/${item}" ]; then
    if [ -d "./target/linux/${TARGET_ARCH}/${item}" ]; then
      find "./target/linux/${TARGET_ARCH}/${item}" -mindepth 1 -delete
      rmdir "./target/linux/${TARGET_ARCH}/${item}"
    fi
    cp -a "${SRC74}/target/linux/${TARGET_ARCH}/${item}" "./target/linux/${TARGET_ARCH}/"
  fi
done

if [ "${TARGET_ARCH}" = "x86" ] && [ -f "${SRC74}/target/linux/x86/64/config-7.4" ]; then
  cp -f "${SRC74}/target/linux/x86/64/config-7.4" "./target/linux/x86/64/config-7.4"
fi
if [ "${TARGET_ARCH}" = "rockchip" ] && [ -f "${SRC74}/target/linux/rockchip/armv8/config-7.4" ]; then
  cp -f "${SRC74}/target/linux/rockchip/armv8/config-7.4" "./target/linux/rockchip/armv8/config-7.4"
fi

echo "[kernel-7.4] Installed kernel version metadata:"
cat ./target/linux/generic/kernel-7.4

# ---------------------------------------------------------------------------
# 2. 集成官方 BBRv3（Linux 7.4 零模糊验证补丁）并写入现代内核转发 Kconfig 特调
# ---------------------------------------------------------------------------
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
BBR_PATCH="${REPO_ROOT}/patches/990-tcp-bbrv3-linux-7.4.patch"

if [ ! -s "${BBR_PATCH}" ]; then
  echo "Error: local BBRv3 patch not found or empty: ${BBR_PATCH}" >&2
  exit 1
fi

echo "[kernel-7.4] Installing verified Linux 7.4 BBRv3 patch..."
cp -f "${BBR_PATCH}" "./target/linux/generic/hack-7.4/990-tcp-bbrv3.patch"

# 通用 Linux 7.4 内核级转发优化：
# - PREEMPT_NONE（无抢占路由吞吐最优）
# - 原生 BBRv3 + FQ 编译期默认启用
# - BPF_JIT_ALWAYS_ON（加速 nftables/BPF 路径）
# - NET_RX_BUSY_POLL + RPS/XPS/BQL
update_kconfig "./target/linux/generic/config-7.4" \
  "CONFIG_PREEMPT_NONE=y" \
  "!CONFIG_PREEMPT_LAZY" \
  "CONFIG_TCP_CONG_ADVANCED=y" \
  "CONFIG_TCP_CONG_BBR=y" \
  "CONFIG_DEFAULT_BBR=y" \
  "!CONFIG_DEFAULT_CUBIC" \
  'CONFIG_DEFAULT_TCP_CONG="bbr"' \
  "CONFIG_NET_SCH_FQ=y" \
  "CONFIG_NET_SCH_FQ_CODEL=y" \
  "CONFIG_DEFAULT_FQ=y" \
  "!CONFIG_DEFAULT_FQ_CODEL" \
  'CONFIG_DEFAULT_NET_SCH="fq"' \
  "CONFIG_BPF_JIT=y" \
  "CONFIG_BPF_JIT_ALWAYS_ON=y" \
  "CONFIG_NET_RX_BUSY_POLL=y" \
  "CONFIG_RPS=y" \
  "CONFIG_XPS=y" \
  "CONFIG_BQL=y" \
  "CONFIG_STRIP_ASM_SYMS=y" \
  "!CONFIG_MTD_SPLIT_EROFS_ROOT"
echo "[kernel-7.4] Applied Linux 7.4 generic forwarding Kconfig tuning (BBRv3 + FQ + BPF_JIT + BUSY_POLL)"

# ---------------------------------------------------------------------------
# 3. 平台专属内核 Kconfig 级特调与 R66S 硬件深度剔除
# ---------------------------------------------------------------------------
if [ "${TARGET_ARCH}" = "x86" ] && [ -f "./target/linux/x86/64/config-7.4" ]; then
  # 关闭 PCIe ASPM 节能休眠，消除 2.5G/10G PCIe 网卡 L0s/L1 唤醒延迟抖动
  update_kconfig "./target/linux/x86/64/config-7.4" \
    "CONFIG_PCIEASPM_PERFORMANCE=y" \
    "!CONFIG_PCIEASPM_DEFAULT" \
    "!CONFIG_AGP" \
    "!CONFIG_AGP_INTEL" \
    "!CONFIG_CDROM" \
    "!CONFIG_DRM_ACCEL" \
    "!CONFIG_PNP_DEBUG_MESSAGES"
  # Linux 7.4 中 AMD_XGBE 新增 imply NET_SELFTESTS（依赖 selftests.ko），
  # 为官方 target/linux/x86/modules.mk 中的 kmod-amd-xgbe 补齐 +kmod-net-selftests 依赖
  if [ -f "./target/linux/x86/modules.mk" ] && ! grep -q '+kmod-net-selftests' "./target/linux/x86/modules.mk"; then
    sed -i 's/\(DEPENDS:=@PCI_SUPPORT @TARGET_x86_64 +kmod-ptp +kmod-libphy +kmod-mdio-devres\)$/\1 +kmod-net-selftests/' "./target/linux/x86/modules.mk"
    echo "[kernel-7.4] Added +kmod-net-selftests dependency to x86 kmod-amd-xgbe (Linux 7.4)"
  fi
  echo "[kernel-7.4] Applied x86/64 kernel Kconfig tuning & legacy/debug pruning"
fi

if [ "${TARGET_ARCH}" = "rockchip" ] && [ -f "./target/linux/rockchip/armv8/config-7.4" ]; then
  # 电犀牛 R66S (RK3568 + 双 RTL8125B PCIe 2.5G + 双 USB 3.0 + Micro-SDXC)
  # 在内核镜像层面真正剔除非 RK3568 SoC 驱动与 R66S 根本不存在的硬件子系统，并关闭 PCIe ASPM 节能
  update_kconfig "./target/linux/rockchip/armv8/config-7.4" \
    "CONFIG_PCIEASPM_PERFORMANCE=y" \
    "!CONFIG_PCIEASPM_DEFAULT" \
    "!CONFIG_CLK_RK3328" \
    "!CONFIG_CLK_RK3368" \
    "!CONFIG_CLK_RK3399" \
    "!CONFIG_CLK_RK3528" \
    "!CONFIG_CLK_RK3576" \
    "!CONFIG_CLK_RK3588" \
    "!CONFIG_PCIE_ROCKCHIP_HOST" \
    "!CONFIG_ARM_SCPI_CPUFREQ" \
    "!CONFIG_ARM_SCMI_CPUFREQ" \
    "!CONFIG_REGULATOR_ARM_SCMI" \
    "!CONFIG_STMMAC_ETH" \
    "!CONFIG_STMMAC_PLATFORM" \
    "!CONFIG_DWMAC_ROCKCHIP" \
    "!CONFIG_DWMAC_GENERIC" \
    "!CONFIG_DWMAC_DWC_QOS_ETH" \
    "!CONFIG_MEDIATEK_GE_PHY" \
    "!CONFIG_MOTORCOMM_PHY" \
    "!CONFIG_PHY_ROCKCHIP_EMMC" \
    "!CONFIG_PHY_ROCKCHIP_USBDP" \
    "!CONFIG_BLK_DEV_PCIESSD_MTIP32XX" \
    "!CONFIG_TYPEC_FUSB302" \
    "!CONFIG_USB_GADGET" \
    "!CONFIG_USB_DWC3_IMX" \
    "!CONFIG_USB_DWC3_DUAL_ROLE" \
    "CONFIG_USB_DWC3_HOST=y" \
    "!CONFIG_WLAN_VENDOR_MORSEMICRO" \
    "!CONFIG_WLAN_VENDOR_NXP" \
    "!CONFIG_SERIAL_8250_MOXA_PCIE" \
    "!CONFIG_INPUT_LEDS" \
    "!CONFIG_LEDS_PWM" \
    "!CONFIG_LEDS_SYSCON" \
    "!CONFIG_LEDS_TRIGGER_CPU" \
    "!CONFIG_LEDS_TRIGGER_PANIC" \
    "!CONFIG_PHYLIB_LEDS" \
    "CONFIG_CPU_FREQ_DEFAULT_GOV_SCHEDUTIL=y" \
    "CONFIG_ARM64_USE_LSE_ATOMICS=y" \
    "-CONFIG_CRYPTO_DEV_FSL_CAAM_INTC_COUNT_THLD" \
    "-CONFIG_CRYPTO_DEV_FSL_CAAM_INTC_TIME_THLD" \
    "-CONFIG_CRYPTO_DEV_FSL_CAAM_RINGSIZE" \
    "-CONFIG_CRYPTO_DEV_QCE_SW_MAX_LEN" \
    "!CONFIG_CRYPTO_DEV_ROCKCHIP2" \
    "!CONFIG_CLK_RK3308" \
    "!CONFIG_CLK_RK3562" \
    "!CONFIG_ROCKCHIP_ERRATUM_3588001" \
    "!CONFIG_NET_DSA" \
    "!CONFIG_NET_DSA_MT7530" \
    "!CONFIG_NET_DSA_MT7530_MDIO" \
    "!CONFIG_NET_DSA_MT7530_MMIO" \
    "!CONFIG_NET_DSA_TAG_MTK" \
    "!CONFIG_MTK_NET_PHYLIB" \
    "!CONFIG_EMAC_ROCKCHIP" \
    "!CONFIG_NET_VENDOR_ALIBABA" \
    "!CONFIG_NET_VENDOR_MUCSE" \
    "!CONFIG_NET_VENDOR_ZTE" \
    "!CONFIG_NET_SELFTESTS" \
    "!CONFIG_BACKLIGHT_PWM" \
    "!CONFIG_PHY_ROCKCHIP_DP" \
    "!CONFIG_PHY_ROCKCHIP_TYPEC" \
    "!CONFIG_SCSI_UFS_ROCKCHIP" \
    "!CONFIG_INPUT_FF_MEMLESS" \
    "!CONFIG_INPUT_MATRIXKMAP" \
    "!CONFIG_PCI_STUB" \
    "!CONFIG_THERMAL_EMULATION" \
    "!CONFIG_MFD_RK8XX_SPI" \
    "!CONFIG_REGULATOR_PWM" \
    "!CONFIG_PWM_ROCKCHIP" \
    "!CONFIG_PHY_ROCKCHIP_PCIE" \
    "!CONFIG_MMC_SDHCI_OF_DWCMSHC" \
    "!CONFIG_MMC_SDHCI_OF_ARASAN" \
    "!CONFIG_USB_EHCI_HCD" \
    "!CONFIG_USB_OHCI_HCD" \
    "!CONFIG_SPI_ROCKCHIP" \
    "!CONFIG_SPI_ROCKCHIP_SFC" \
    "!CONFIG_MTD_SPI_NOR" \
    "!CONFIG_BLK_DEV_NVME" \
    "!CONFIG_NVME_CORE" \
    "!CONFIG_CHARGER_GPIO" \
    "!CONFIG_RTC_DRV_HYM8563" \
    "!CONFIG_TYPEC" \
    "!CONFIG_TYPEC_TCPM" \
    "!CONFIG_MDIO_BUS_MUX" \
    "!CONFIG_MDIO_BUS_MUX_GPIO" \
    "!CONFIG_MDIO_BUS_MUX_MMIOREG" \
    "!CONFIG_ROCKCHIP_IOMMU" \
    "!CONFIG_TRANSPARENT_HUGEPAGE" \
    "!CONFIG_KSM" \
    "!CONFIG_CRASH_DUMP" \
    "!CONFIG_KEXEC_FILE" \
    "!CONFIG_PROC_VMCORE" \
    "!CONFIG_F2FS_FS" \
    "!CONFIG_BSD_PROCESS_ACCT" \
    "!CONFIG_QUOTA" \
    "!CONFIG_CLK_PX30" \
    "!CONFIG_CLK_RV1126B" \
    "!CONFIG_HISILICON_ERRATUM_162100125" \
    "!CONFIG_NVIDIA_OLYMPUS_1027_ERRATUM" \
    "!CONFIG_RENESAS_ERRATUM_GEN4GICITS1" \
    "!CONFIG_ARM_GIC_V5" \
    "!CONFIG_SCSI_UFSHCD" \
    "!CONFIG_SCSI_UFSHCD_PLATFORM" \
    "!CONFIG_SCSI_UFS_HWMON" \
    "!CONFIG_SCSI_SAS_ATTRS" \
    "!CONFIG_SCSI_SAS_HOST_SMP" \
    "!CONFIG_SCSI_SAS_LIBSAS" \
    "!CONFIG_RAID_ATTRS" \
    "!CONFIG_MMC_SDHCI" \
    "!CONFIG_MMC_SDHCI_PLTFM" \
    "!CONFIG_MMC_CQHCI" \
    "!CONFIG_ARM_SMMU" \
    "!CONFIG_ARM_SMMU_V3" \
    "!CONFIG_ARM_SCPI_PROTOCOL" \
    "!CONFIG_SENSORS_ARM_SCMI" \
    "!CONFIG_SENSORS_ARM_SCPI" \
    "!CONFIG_ARM_MHU" \
    "!CONFIG_ARM_MHU_V2" \
    "!CONFIG_BACKLIGHT_CLASS_DEVICE" \
    "!CONFIG_BACKLIGHT_GPIO" \
    "!CONFIG_ARC_EMAC_CORE" \
    "!CONFIG_PCS_MTK_LYNXI" \
    "!CONFIG_PCS_XPCS" \
    "!CONFIG_SERIAL_AMBA_PL011" \
    "!CONFIG_SERIAL_8250_EXAR" \
    "!CONFIG_SERIAL_8250_FSL" \
    "!CONFIG_SERIAL_8250_PCI" \
    "!CONFIG_SERIO" \
    "!CONFIG_SERIO_AMBAKMI" \
    "!CONFIG_SERIO_LIBPS2" \
    "!CONFIG_EEPROM_93CX6" \
    "!CONFIG_EEPROM_AT24" \
    "!CONFIG_SPI" \
    "!CONFIG_PWM"
  R66S_DTS_PATCH="${REPO_ROOT}/patches/991-arm64-dts-rockchip-r66s-disable-unused-multimedia.patch"
  if [ -s "${R66S_DTS_PATCH}" ]; then
    mkdir -p ./target/linux/rockchip/patches-7.4
    cp -f "${R66S_DTS_PATCH}" ./target/linux/rockchip/patches-7.4/
    echo "[kernel-7.4] Installed R66S unused multimedia/GPU/IOMMU DT disable patch"
  fi
  echo "[kernel-7.4] Applied R66S deep kernel-level hardware pruning, schedutil default & PCIEASPM_PERFORMANCE"
fi

# ---------------------------------------------------------------------------
# 4. 集成原生 nftables / firewall4 FullCone NAT（SONiC FullCone，跳过 iptables/fw3）
# ---------------------------------------------------------------------------
echo "[kernel-7.4] Cloning mufeng05/openwrt-sonic-fullcone..."
git clone --depth 1 --single-branch \
  https://github.com/mufeng05/openwrt-sonic-fullcone.git "${TMPDIR}/sonic-fullcone"

SONIC="${TMPDIR}/sonic-fullcone"

# 4a. 内核补丁（仅 nftables 路径：984 + 986 + 987，刻意跳过 985 iptables 补丁）
for patch in \
  984-add-sonic-fullcone-support.patch \
  986-add-sonic-fullcone-to-nft.patch \
  987-sonic-fullcone-fix-races-and-drops.patch; do
  cp -f "${SONIC}/kernel/${patch}" "./target/linux/generic/hack-7.4/"
done
echo "[fullcone] Applied kernel nftables FullCone patches (984, 986, 987)"

# 4b. libnftnl 补丁 + autoreconf（兼容 OpenWrt host automake 1.18）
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

# 4c. nftables 补丁
mkdir -p ./package/network/utils/nftables/patches
cp -f "${SONIC}/patches/nftables/002-nftables-add-fullcone-expression-support.patch" \
  ./package/network/utils/nftables/patches/
cp -f "${SONIC}/patches/nftables/003-nftables-handle-fullcone-in-json-parser-and-optimizer.patch" \
  ./package/network/utils/nftables/patches/
echo "[fullcone] Applied nftables FullCone patches"

# 4d. firewall4 补丁（FullCone NAT；R66S 硬件无 PPE/网卡流表卸载，编译期彻底剔除硬件流量卸载）
mkdir -p ./package/network/config/firewall4/patches
cp -f "${SONIC}/firewall/firewall4/001-sonic-fullcone.patch" \
  ./package/network/config/firewall4/patches/
if [ "${TARGET_ARCH}" = "rockchip" ]; then
  cp -f "${REPO_ROOT}/patches/002-firewall4-disable-hw-flow-offloading.patch" \
    ./package/network/config/firewall4/patches/
  echo "[fullcone] Applied firewall4 FullCone patch & removed hardware flow offloading (R66S)"
else
  echo "[fullcone] Applied firewall4 FullCone patch (x86_64 retains hardware flow offloading)"
fi
cp -f "${REPO_ROOT}/patches/003-firewall4-custom-defaults.patch" \
  ./package/network/config/firewall4/patches/
echo "[firewall4] Baked ACCEPT / FullCone / Software Flow Offloading defaults at compile time"

# 4e. LuCI 防火墙界面与简体中文翻译（FullCone NAT；R66S 编译期同步剔除硬件流量卸载选项）
if [ -d "./feeds/luci/applications/luci-app-firewall" ]; then
  mkdir -p ./feeds/luci/applications/luci-app-firewall/patches
  cp -f "${SONIC}/patches/luci-app-firewall/"*.patch \
    ./feeds/luci/applications/luci-app-firewall/patches/
  if [ "${TARGET_ARCH}" = "rockchip" ]; then
    cp -f "${REPO_ROOT}/patches/002-luci-app-firewall-remove-hw-flow-offloading.patch" \
      ./feeds/luci/applications/luci-app-firewall/patches/
    echo "[fullcone] Removed hardware flow offloading UI option from luci-app-firewall (R66S)"
  fi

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

echo "[kernel-7.4] All Linux 7.4 + BBRv3 + nftables FullCone + hardware pruning completed cleanly."
