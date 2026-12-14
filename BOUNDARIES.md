# 项目边界与维护准则（BOUNDARIES）

本仓库为**个人独立维护的 Rolling-Latest OpenWrt 固件项目**，所有架构选型、绝对原生原则、官方主线审慎去冗、内核原生移植、内核级硬件裁剪、全链路双栈与双栈 DNS、现代 Linux 7.x 性能特调、7×24 长期稳定性与编译质量要求均固化于本文件，后续任何改动不得违反以下硬性边界。

---

## 1. 绝对原生、全栈最新与主线去冗策略（Absolute Native · Rolling Latest）

- **绝对原生铁律**：所有系统配置与性能调优**严格只使用 OpenWrt 官方原生机制**（`uci-defaults`、`sysctl.d`、`hotplug.d`、`modules.d`、`procd` 原生看门狗等）与主线 Linux 内核原生能力，**零新增自定义常驻守护进程、零新增自定义 `/etc/init.d/` 服务、零第三方魔改封装**。
- **OpenWrt 主线最新但不盲从默认**：用户态、工具链、官方 feeds（`packages`、`luci`、`routing` 等）与默认软件包始终跟随官方 [`openwrt/openwrt`](https://github.com/openwrt/openwrt) `main` 分支最新版本，**禁止切换至 LEDE 或其他魔改发行版底座**；同时对官方 `main` 为照顾老旧小闪存硬路由保留的历史遗留、无用组件与负优化配置逐项审计剔除：
  - **双平台剔除 `urngd`**：Linux 7.x 配合 x86 `RDRAND/RDSEED` 与 RK3568 硬件 `TRNG` 已原生提供高质量 CRNG，无需常驻熵池守护进程与周期性 CPU 唤醒。
  - **双平台剔除 `mkf2fs`**：仅使用 SquashFS + Ext4，剔除无用的 F2FS 工具链。
  - **x86/64 剔除 `video-support`、`kmod-e1000`、`kmod-button-hotplug`**：无头软路由剔除几十 MB 桌面显卡 DRM 驱动、远古 PCI 千兆网卡驱动与 GPIO 按键模块。
  - **双平台内核与用户态全面 `-O2` 性能优先编译**：覆盖官方面向 8/16 MB 小闪存默认的 `-Os` 体积优先策略，统一启用 `CONFIG_KERNEL_CC_OPTIMIZE_FOR_PERFORMANCE=y`，用户态统一 `-O2`。
- **Linux 内核自主原生移植并跟进最新稳定版**：不等待 OpenWrt 官方滞后升级内核，自主移植并持续跟进 `kernel.org` 最新 Stable 内核（当前为 **Linux 7.3.8**）。完整叠加通用及子目标内核树（`target/linux/generic/*-7.3`、`target/linux/x86/{Makefile,config-7.3,patches-7.3,64/config-7.3}`、`target/linux/rockchip/{Makefile,patches-7.3,armv8/config-7.3}`、`include/kernel.mk`、`include/image.mk`、`package/kernel/linux/modules/`），保持官方 `main` 其余部分原汁原味。
- **全部组件与 CI 依赖用最新**：用到的软件包、补丁与 GitHub Actions（`checkout@v7`、`cache@v6`、`upload-artifact@v7`、`action-gh-release@v3`）均保持最新稳定版本。

---

## 2. 双目标架构与内核级硬件极致精简

本项目仅维护以下两个目标平台：

### 2.1 `x86/64`（`configs/x86_64.config`）
- 目标：`x86/64` (`generic`)，同时输出 **EFI** 与 **Legacy BIOS** 镜像（SquashFS + Ext4，64 MB 内核分区 / 512 MB 根分区）。
- 编译器特调：`CONFIG_KERNEL_CC_OPTIMIZE_FOR_PERFORMANCE=y` + `CONFIG_TARGET_OPTIONS=y` + `CONFIG_TARGET_OPTIMIZATION="-O2 -pipe -march=x86-64-v2"`（解锁 SSE4.2 / POPCNT / CMPXCHG16B，兼顾主流软路由兼容性与转发吞吐）。
- 内核 Kconfig 特调：`CONFIG_PCIEASPM_PERFORMANCE=y`（关闭 PCIe ASPM 节能休眠，消除 2.5G/10G PCIe 网卡 L0s/L1 唤醒延迟抖动）。

### 2.2 电犀牛 R66S（`configs/r66s.config` + `target/linux/rockchip/armv8/config-7.3`）
- 精确硬件基线（`rockchip/armv8` → `lunzn_fastrhino-r66s`）：
  - **SoC**：Rockchip RK3568（4 × Cortex-A55 @ 2.0 GHz，ARMv8.2-A + Crypto + CRC）
  - **网络**：2 × Realtek RTL8125B 2.5GbE（PCIe，主线 `kmod-r8169`）
  - **存储与接口**：Micro-SDXC 卡槽、2 × USB 3.0（XHCI/DWC3 Host）、1 × Reset 按键
- 编译器特调：`CONFIG_KERNEL_CC_OPTIMIZE_FOR_PERFORMANCE=y` + `CONFIG_TARGET_OPTIONS=y` + `CONFIG_TARGET_OPTIMIZATION="-O2 -pipe -mcpu=cortex-a55+crypto+crc"`（`-O2` 性能优先 + 直接启用 Cortex-A55 硬件加解密与 CRC 指令集）。
- **硬性双层硬件精简原则（软件包层 + 内核 `vmlinux` Kconfig 层同时剔除）**：
  - **剔除非 RK3568 的其他 Rockchip SoC 内核驱动**：关闭 `CLK_RK3328` / `CLK_RK3368` / `CLK_RK3399` / `CLK_RK3528` / `CLK_RK3576` / `CLK_RK3588`、`PCIE_ROCKCHIP_HOST`（RK3399 老 PCIe）、`ARM_SCPI_CPUFREQ` / `ARM_SCMI_CPUFREQ` / `REGULATOR_ARM_SCMI`。
  - **剔除 R66S 不存在的硬件子系统**：
    - 无板载 GMAC 与非 Realtek PHY（关闭 `STMMAC_ETH` / `DWMAC_ROCKCHIP` / `MEDIATEK_GE_PHY` / `MOTORCOMM_PHY`）
    - 无 eMMC / USBDP / Type-C PD / USB Gadget（关闭 `PHY_ROCKCHIP_EMMC` / `PHY_ROCKCHIP_USBDP` / `TYPEC_FUSB302` / `USB_GADGET` / `USB_DWC3_IMX` / `USB_DWC3_DUAL_ROLE`，仅保留 `USB_DWC3_HOST=y`）
    - 无 Wi-Fi / 蓝牙 / 音视频 / 显示 / SATA / NVMe / 蜂窝 / PCIe 串口（软件包层与内核层全部剔除）
    - 精简冗余 LED 驱动与触发器（关闭 `INPUT_LEDS` / `LEDS_PWM` / `LEDS_SYSCON` / `LEDS_TRIGGER_CPU` / `LEDS_TRIGGER_PANIC` / `PHYLIB_LEDS`）
  - **保留原生硬件看门狗（`DW_WATCHDOG`）并开启 `CONFIG_PCIEASPM_PERFORMANCE=y`**。

---

## 3. 全链路 IPv4/IPv6 双栈与双栈 DNS

- **完整双栈组件**：内置 `ipv6helper`、`odhcp6c`、`odhcpd-ipv6only`、`luci-proto-ipv6`，以 **`dnsmasq-full`**（开启 `dhcpv6` + `dnssec` + `nftset`）替代精简版 `dnsmasq`。
- **双栈网络与 RA/DHCPv6 下发**：
  - LAN 默认分配 `/64` 公网前缀（`ip6assign=64`），WAN6 自动申请地址与前缀（`reqaddress=try`、`reqprefix=auto`），WAN 开启 `mtu_fix=1` 保障 PPPoE 双栈无 PMTU 黑洞。
  - LAN 开启 RA + DHCPv6 混合下发（`ra=server`、`dhcpv6=server`、`ra_slaac=1`、`ra_default=1`、`ra_flags=managed-config other-config`、`dns_service=1`），`ra_lifetime=1800` 确保运营商换前缀时全终端快速切换不卡断。
- **双栈 DNS 安全与完整性**：
  - `filter_aaaa=0`（严禁过滤 AAAA 记录）、`cachesize=4096`、`localservice=1`（防公网 IPv6 DNS 放大攻击）、`rebind_protection=1`。

---

## 4. 拥塞控制、防火墙与 FullCone NAT

- **内核原生 BBRv3**：同步官方 [`google/bbr`](https://github.com/google/bbr) `v3` 最新算法针对当前最新 Linux 内核的适配补丁直接编入内核（`CONFIG_TCP_CONG_BBR=y`、`CONFIG_DEFAULT_BBR=y`、`CONFIG_DEFAULT_TCP_CONG="bbr"`、`CONFIG_NET_SCH_FQ=y`、`CONFIG_DEFAULT_FQ=y`、`CONFIG_DEFAULT_NET_SCH="fq"`），开机内核期即生效 `bbr` + `fq`。
- **纯 `firewall4` (`nftables`) 架构**：严格使用 OpenWrt 主线最新 `firewall4` (`nftables`)，**禁止回退 `iptables`/`fw3`，禁止引入 Shortcut-FE (SFE)**。
- **原生 `nftables` FullCone NAT**：集成 SONiC FullCone 内核（仅 nftables 路径：`984` + `986` + `987`）、`libnftnl`、`nftables`、`firewall4` 及 `luci-app-firewall` 补丁与中文翻译，首次启动默认开启全局与 WAN 口 FullCone NAT。

---

## 5. 基于 Linux 7.3.8 新内核机制的大小包转发特调与 7×24 长期稳态加固

- **内核编译期转发架构**：`CONFIG_PREEMPT_NONE=y`、`CONFIG_BPF_JIT=y` + `CONFIG_BPF_JIT_ALWAYS_ON=y`、`CONFIG_NET_RX_BUSY_POLL=y`、`CONFIG_RPS=y`、`CONFIG_XPS=y`、`CONFIG_BQL=y`。
- **Linux 7.x 小包转发与协议栈调优**：
  - `netdev_budget = 600`、`netdev_budget_usecs = 8000`、`dev_weight = 64`、`gro_normal_batch = 16`、`netdev_max_backlog = 16384`。
  - **按内存精确配比 Conntrack 4:1 哈希桶**：通过 OpenWrt 原生 `/etc/modules.d/nf-conntrack` 传参（x86_64 为 `131072 / 32768`，R66S 为 `65536 / 16384`），零自定义 init 服务。
- **7×24 长期不重启稳态红线**：
  - **邻居表防溢出**：IPv4/IPv6 `gc_thresh1/2/3 = 512 / 2048 / 4096`，根治 IPv6 隐私扩展长期运行导致的 `ndisc_cache overflow` 断网。
  - **内存与 DMA 保护**：`vm.min_free_kbytes = 16384`、`vm.dirty_ratio = 15` / `vm.dirty_background_ratio = 5`、`vm.oom_kill_allocating_task = 1`。
  - **网卡稳态调优**：Ring Buffer 安全封顶 `<= 1024`（杜绝 DMA 耗尽或 TX hang）、关闭 2.5G EEE 节能、不强行覆盖驱动默认 `tso`。
  - **故障自恢复与护卡**：`kernel.panic = 10`、`kernel.panic_on_oops = 1`、保留原生 `procd` 硬件看门狗、固定 `128 KB` 内存环形日志不落盘（保护 R66S TF 卡寿命）。
- **双平台多核调度**：
  - **R66S**：双 2.5G 精确 SMP 硬中断绑核（`eth0` → CPU1、`eth1` → CPU2）+ 跨核 RPS/XPS，不启用 `irqbalance` 防漂移抖动，`schedutil` `up_rate_limit_us = 500`。
  - **x86_64**：启用 `irqbalance` + `packet_steering=1`。

---

## 6. LuCI 界面、主题与语言

- **默认主题**：保持官方原生 `luci-theme-bootstrap`，不引入第三方主题包。
- **单简体中文**：仅编译简体中文语言包（`zh-cn`）并锁定默认语言 `luci.main.lang='zh_cn'`。
- **菜单精简**：彻底剔除 LuCI **「系统 -> LED 配置」** 菜单（移除 `luci-mod-system.json` 中的 `admin/system/leds` 条目并删除 `leds.js`）。

---

## 7. 真 0 警告标准（Zero-Warning Policy）

- **严禁通过任何手段掩盖、过滤、屏蔽或静音警告**（禁止 `-w`、禁止屏蔽编译器/Kconfig/补丁警告、禁止静默丢弃告警日志）。
- CI 全流程执行真实门禁，发现任何警告必须定位根因并修复：
  1. `shellcheck -S warning scripts/*.sh` 必须 0 警告。
  2. Feeds 建链后复检 `./scripts/feeds install -a` 必须 0 `WARNING:` / `ERROR:`。
  3. `make defconfig` 必须 0 `warning:` / `override` / `not found`。
  4. `make target/linux/prepare V=s` 必须 0 fuzz、0 rejection。
  5. 全部 GitHub Actions 使用最新 Node 24 原生大版本，0 运行时弃用警告。

---

## 8. 精选原生应用服务包

- **精选主流 DDNS（原生双栈）**：仅编译 `luci-app-ddns`、`luci-i18n-ddns-zh-cn`、`ddns-scripts` 及主流服务商子包（`ddns-scripts-cloudflare`、`ddns-scripts-dnspod`、`ddns-scripts-dnspod-v3`、`ddns-scripts-aliyun`），**显式剔除**包含几十家冷门商家的 `ddns-scripts-services`。
- **纯 `nftables` 版 UPnP**：使用 `miniupnpd-nftables` + `luci-app-upnp` + `luci-i18n-upnp-zh-cn`，**显式禁止**拉起 `miniupnpd-iptables`。
