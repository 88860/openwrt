# 项目边界与维护准则（BOUNDARIES）

本仓库为**个人独立维护的 Rolling-Latest OpenWrt 固件项目**，所有架构选型、内核原生移植、内核级硬件裁剪、现代 Linux 7.x 性能特调与编译质量要求均固化于本文件，后续任何改动不得违反以下硬性边界。

---

## 1. 源码底座与全栈最新策略（Rolling Latest）

- **OpenWrt 主线最新**：用户态、工具链、官方 feeds（`packages`、`luci`、`routing` 等）与默认软件包始终跟随官方 [`openwrt/openwrt`](https://github.com/openwrt/openwrt) `main` 分支最新版本，**禁止切换至 LEDE 或其他魔改发行版底座**。
- **Linux 内核自主原生移植并跟进最新稳定版**：不等待 OpenWrt 官方滞后升级内核，自主移植并持续跟进 `kernel.org` 最新 Stable 内核（当前为 **Linux 7.3.8**）。完整叠加通用及子目标内核树（`target/linux/generic/*-7.3`、`target/linux/x86/{Makefile,config-7.3,patches-7.3,64/config-7.3}`、`target/linux/rockchip/{Makefile,patches-7.3,armv8/config-7.3}`、`include/kernel.mk`、`include/image.mk`、`package/kernel/linux/modules/`），保持官方 `main` 其余部分原汁原味。
- **全部组件与 CI 依赖用最新**：用到的软件包、补丁与 GitHub Actions（`checkout@v7`、`cache@v6`、`upload-artifact@v7`、`action-gh-release@v3`）均保持最新稳定版本。

---

## 2. 双目标架构与内核级硬件极致精简

本项目仅维护以下两个目标平台：

### 2.1 `x86/64`（`configs/x86_64.config`）
- 目标：`x86/64` (`generic`)，同时输出 **EFI** 与 **Legacy BIOS** 镜像（SquashFS + Ext4，64 MB 内核分区 / 512 MB 根分区）。
- 编译器特调：`CONFIG_TARGET_OPTIONS=y`，`CONFIG_TARGET_OPTIMIZATION="-O2 -pipe -march=x86-64-v2"`（解锁 SSE4.2 / POPCNT / CMPXCHG16B，兼顾主流软路由兼容性与转发吞吐）。
- 内核 Kconfig 特调：`CONFIG_PCIEASPM_PERFORMANCE=y`（关闭 PCIe ASPM 节能休眠，消除 2.5G/10G PCIe 网卡 L0s/L1 唤醒延迟抖动）。

### 2.2 电犀牛 R66S（`configs/r66s.config` + `target/linux/rockchip/armv8/config-7.3`）
- 精确硬件基线（`rockchip/armv8` → `lunzn_fastrhino-r66s`）：
  - **SoC**：Rockchip RK3568（4 × Cortex-A55 @ 2.0 GHz，ARMv8.2-A + Crypto + CRC）
  - **网络**：2 × Realtek RTL8125B 2.5GbE（PCIe，主线 `kmod-r8169`）
  - **存储与接口**：Micro-SDXC 卡槽、2 × USB 3.0（XHCI/DWC3 Host）、1 × Reset 按键
- 编译器特调：`CONFIG_TARGET_OPTIONS=y`，`CONFIG_TARGET_OPTIMIZATION="-Os -pipe -mcpu=cortex-a55+crypto+crc"`（直接启用 Cortex-A55 硬件加解密与 CRC 指令集）。
- **硬性双层硬件精简原则（软件包层 + 内核 `vmlinux` Kconfig 层同时剔除）**：
  - **剔除非 RK3568 的其他 Rockchip SoC 内核驱动**：关闭 `CLK_RK3328` / `CLK_RK3368` / `CLK_RK3399` / `CLK_RK3528` / `CLK_RK3576` / `CLK_RK3588`、`PCIE_ROCKCHIP_HOST`（RK3399 老 PCIe）、`ARM_SCPI_CPUFREQ` / `ARM_SCMI_CPUFREQ` / `REGULATOR_ARM_SCMI`。
  - **剔除 R66S 不存在的硬件子系统**：
    - 无板载 GMAC 与非 Realtek PHY（关闭 `STMMAC_ETH` / `DWMAC_ROCKCHIP` / `MEDIATEK_GE_PHY` / `MOTORCOMM_PHY`）
    - 无 eMMC / USBDP / Type-C PD / USB Gadget（关闭 `PHY_ROCKCHIP_EMMC` / `PHY_ROCKCHIP_USBDP` / `TYPEC_FUSB302` / `USB_GADGET` / `USB_DWC3_IMX` / `USB_DWC3_DUAL_ROLE`，仅保留 `USB_DWC3_HOST=y`）
    - 无 Wi-Fi / 蓝牙 / 音视频 / 显示 / SATA / NVMe / 蜂窝 / PCIe 串口（软件包层与内核层全部剔除）
    - 精简冗余 LED 驱动与触发器（关闭 `INPUT_LEDS` / `LEDS_PWM` / `LEDS_SYSCON` / `LEDS_TRIGGER_CPU` / `LEDS_TRIGGER_PANIC` / `PHYLIB_LEDS`）
  - **开启 `CONFIG_PCIEASPM_PERFORMANCE=y`**：彻底关闭双 RTL8125B PCIe 2.5G 网卡的 ASPM 节能休眠，避免唤醒延迟与偶发断流。

---

## 3. 拥塞控制、防火墙与 FullCone NAT

- **内核原生 BBRv3**：同步官方 [`google/bbr`](https://github.com/google/bbr) `v3` 最新算法针对当前最新 Linux 内核的适配补丁直接编入内核（`CONFIG_TCP_CONG_BBR=y`、`CONFIG_DEFAULT_BBR=y`、`CONFIG_DEFAULT_TCP_CONG="bbr"`、`CONFIG_NET_SCH_FQ=y`、`CONFIG_DEFAULT_FQ=y`、`CONFIG_DEFAULT_NET_SCH="fq"`），开机内核期即生效 `bbr` + `fq`。
- **纯 `firewall4` (`nftables`) 架构**：严格使用 OpenWrt 主线最新 `firewall4` (`nftables`)，**禁止回退 `iptables`/`fw3`，禁止引入 Shortcut-FE (SFE)**。
- **原生 `nftables` FullCone NAT**：集成 SONiC FullCone 内核（仅 nftables 路径：`984` + `986` + `987`）、`libnftnl`、`nftables`、`firewall4` 及 `luci-app-firewall` 补丁与中文翻译，首次启动默认开启全局与 WAN 口 FullCone NAT。

---

## 4. 基于 Linux 7.3.8 新内核机制的大小包转发特调（拒绝 4.x/5.x 过时参数）

- **内核编译期转发架构**：`CONFIG_PREEMPT_NONE=y`、`CONFIG_BPF_JIT=y` + `CONFIG_BPF_JIT_ALWAYS_ON=y`（加速 nftables/BPF 路径）、`CONFIG_NET_RX_BUSY_POLL=y`、`CONFIG_RPS=y`、`CONFIG_XPS=y`、`CONFIG_BQL=y`。
- **Linux 7.x 小包转发与协议栈调优**：
  - `net.core.netdev_budget = 600`、`net.core.netdev_budget_usecs = 8000`、`net.core.dev_weight = 64`、`net.core.netdev_max_backlog = 16384`。
  - **`net.core.gro_normal_batch = 16`**：批量提交 GRO 聚合包至协议栈，降低高 PPS 下的软中断与协议栈入口开销。
  - **Conntrack 精确 4:1 哈希桶配比**：`nf_conntrack_max = 131072` 配合启动服务 `/etc/init.d/conntrack-tuning` 将 `/sys/module/nf_conntrack/parameters/hashsize` 设为 `32768`，避免高并发小包查表退化；仅当加载 `br_netfilter` 时关闭网桥 netfilter 钩子（零开机报错）。
  - **大包与 2.5G/10G 缓冲**：16 MB `rmem_max`/`wmem_max`、`tcp_fastopen = 3`、`tcp_mtu_probing = 1`、`tcp_slow_start_after_idle = 0`、`tcp_fin_timeout = 15`（移除对纯转发无效的旧 `tcp_tw_reuse=1` 与本地 socket 专用的静态 RFS）。
- **物理网卡热插拔深度调优（`ethtool-full`）**：自动拉满 RX/TX Ring Buffer、确保硬件校验和/SG/TSO/GSO/GRO 开启，并**自动关闭 EEE 节能以太网（`ethtool --set-eee <dev> eee off`）**，消除 2.5G 网卡低载小包唤醒抖动与断流。
- **双平台多核调度**：
  - **R66S**：双 2.5G 精确 SMP 硬中断绑核（`eth0` → CPU1、`eth1` → CPU2）+ 跨核 RPS/XPS，不启用 `irqbalance` 防漂移抖动，`schedutil` `up_rate_limit_us = 500`。
  - **x86_64**：启用 `irqbalance` + `packet_steering=1`。

---

## 5. LuCI 界面精简

- 彻底剔除 LuCI **「系统 -> LED 配置」** 菜单（移除 `luci-mod-system.json` 中的 `admin/system/leds` 条目并删除 `leds.js`）。

---

## 6. 真 0 警告标准（Zero-Warning Policy）

- **严禁通过任何手段掩盖、过滤、屏蔽或静音警告**（禁止 `-w`、禁止屏蔽编译器/Kconfig/补丁警告、禁止静默丢弃告警日志）。
- CI 全流程执行真实门禁，发现任何警告必须定位根因并修复：
  1. `shellcheck -S warning scripts/*.sh` 必须 0 警告。
  2. Feeds 建链后复检 `./scripts/feeds install -a` 必须 0 `WARNING:` / `ERROR:`。
  3. `make defconfig` 必须 0 `warning:` / `override` / `not found`。
  4. `make target/linux/prepare V=s` 必须 0 fuzz、0 rejection。
  5. 全部 GitHub Actions 使用最新 Node 24 原生大版本，0 运行时弃用警告。
