# 项目边界与维护准则（BOUNDARIES）

本仓库为**个人独立维护的 Rolling-Latest OpenWrt 固件项目**，面向“开箱即用、只刷这套固件、长期 7×24 稳态运行”的真实使用场景。所有架构选型、绝对原生原则、官方主线审慎去冗、内核原生移植、设备树级硬件裁剪、全链路双栈与双栈 DNS、主/旁路由与代理客户端（VLESS/HY2）TCP/UDP 调优、三层持久化构建缓存与真零警告门禁均固化于本文件，后续任何改动不得违反以下硬性边界。

---

## 1. 绝对原生、全栈最新与主线去冗策略（Absolute Native · Rolling Latest）

- **双最新硬性铁律（Latest Linux + Latest OpenWrt，不可妥协）**：每次构建与迭代必须**同时**强制跟进两个最新上游：① **OpenWrt 最新主线**——CI 每次浅克隆官方 [`openwrt/openwrt`](https://github.com/openwrt/openwrt) `main` 分支最新 HEAD 并实时拉取最新官方 feeds 与 `OpenWrt-nikki` `main`，严禁锁死旧提交或退回旧稳定发行版分支；② **Linux 最新内核**——自主原生移植并持续跟进 `kernel.org` 最新 Stable/Mainline 内核（当前为 **Linux 7.4**）。
- **绝对原生与纯编译期固化铁律**：所有系统配置、防火墙策略、数据包引导、双栈网络/DNS、LuCI 默认语言、首页原生监控、Nikki Zashboard 面板与内核参数**均在编译期直接固化进源码与静态配置文件**，固件内**零自定义开机脚本**（零自定义 `uci-defaults`、零自定义 `rc.local`、零自定义 `hotplug.d`、零自定义 `/etc/init.d/` 常驻服务）。
- **OpenWrt 主线最新但不盲从默认**：用户态、工具链、官方 feeds（`packages`、`luci`、`routing`、`video`）始终跟随官方 [`openwrt/openwrt`](https://github.com/openwrt/openwrt) `main` 分支最新版本，**禁止切换至 LEDE 或其他魔改发行版底座**；同时对官方 `main` 保留的历史遗留、无用组件与负优化配置逐项审计剔除：
  - **Feeds 精准去冗**：在 `diy-part1.sh` 剔除无跨源依赖的 `telephony`（VoIP）源；保留 `video` 源以满足 `gst1-plugins-base` 的 `libmesa`/`libwayland`/`libgraphene` 跨源索引零警告，但在 `feeds update -a` 后、`feeds install -a` 前精准删除上游存在 Kconfig 循环依赖报错且软路由无用的 `feeds/video/frameworks/qt5` 与 `qt6`。
  - **双平台剔除 `urngd`、`mkf2fs` 与冗余/死包**：Linux 7.x 配合 x86 `RDRAND/RDSEED` 与 RK3568 硬件 `TRNG` 已原生提供高质量 CRNG；仅使用 SquashFS + Ext4；不保留 LEDE 遗留死包 `ipv6helper` 及未使用的 `kmod-sched-cake`。
  - **x86/64 剔除 `video-support`、`kmod-e1000`、`kmod-button-hotplug`**：无头软路由剔除桌面显卡用户态驱动、远古 PCI 千兆网卡驱动与 GPIO 按键模块。
  - **双平台内核与用户态全面 `-O2` 性能优先编译**：覆盖官方面向小闪存默认的 `-Os` 体积优先策略，统一启用 `CONFIG_KERNEL_CC_OPTIMIZE_FOR_PERFORMANCE=y`，用户态统一 `-O2`。
- **Linux 内核自主原生移植并跟进最新稳定版**：不等待 OpenWrt 官方滞后升级内核，自主移植并持续跟进 `kernel.org` 最新 Stable 内核（当前为 **Linux 7.4**）。完整叠加通用及子目标内核树（`target/linux/generic/*-7.4`、`target/linux/x86/{Makefile,config-7.4,patches-7.4,64/config-7.4}`、`target/linux/rockchip/{Makefile,patches-7.4,armv8/config-7.4}`、`include/kernel.mk`、`include/image.mk`、`package/kernel/linux/modules/`），并显式关闭未同步的新增无用符号 `CONFIG_MTD_SPLIT_EROFS_ROOT`。
- **全部组件与 CI 依赖用最新**：用到的软件包、补丁与 GitHub Actions（`checkout@v7`、`cache/restore@v6` + `cache/save@v6`、`upload-artifact@v7`、`action-gh-release@v3`）均保持最新稳定版本。

---

## 2. 双目标架构与设备树级硬件极致精简

本项目仅维护以下两个目标平台：

### 2.1 `x86/64`（`configs/x86_64.config` + `target/linux/x86/64/config-7.4`）
- 目标：`x86/64` (`generic`)，同时输出 **EFI** 与 **Legacy BIOS** 镜像（SquashFS + Ext4，64 MB 内核分区 / 512 MB 根分区）。
- 编译器特调：`CONFIG_KERNEL_CC_OPTIMIZE_FOR_PERFORMANCE=y` + `CONFIG_TARGET_OPTIONS=y` + `CONFIG_TARGET_OPTIMIZATION="-O2 -pipe -march=x86-64-v2"`（解锁 SSE4.2 / POPCNT / CMPXCHG16B）。
- 内核 Kconfig 特调与精简：启用 `CONFIG_PCIEASPM_PERFORMANCE=y`；保留物理机/虚拟机控制台必需的 `DRM_SIMPLEDRM`/`BOCHS`/`VIRTIO_GPU`/`HYPERV`/`SYSFB_SIMPLEFB`，剔除古董与调试项 `AGP`、`AGP_INTEL`、`CDROM`、`DRM_ACCEL`、`PNP_DEBUG_MESSAGES`。

### 2.2 电犀牛 R66S（`configs/r66s.config` + `target/linux/rockchip/armv8/config-7.4`）
- **基于 Linux 7.4 官方设备树（`rk3568-fastrhino-r66s.dts` / `.dtsi` / `rk3568.dtsi`）核实的精确硬件基线**：
  - **SoC 与供电**：Rockchip RK3568（4 × Cortex-A55，8 档调频 408 MHz–1992 MHz，ARMv8.2-A + Crypto + CRC）；`i2c0` 挂载 `tcs4525` CPU 独立稳压（`REGULATOR_FAN53555=y`）与 `rk809` PMIC/内置 RTC（`MFD_RK8XX_I2C=y` / `REGULATOR_RK808=y` / `RTC_DRV_RK808=y`）。
  - **网络**：`pcie30phy` 拆分 `pcie3x1` + `pcie3x2` 挂载 2 × Realtek RTL8125B 2.5GbE（OpenWrt 官方映射 `eth0=LAN`、`eth1=WAN`，内置 `kmod-r8169`，MAC 由 MicroSD `mmcblk0` CID 确定性生成）。
  - **存储与外设**：仅 Micro-SDXC（`sdmmc0` · `MMC_DW_ROCKCHIP=y`）、2 × USB 3.0（DWC3 xHCI Host + `extcon`）、1 × 物理 Reset 按键（无头路由默认不装 `kmod-gpio-button-hotplug`）、1 × 蓝色状态灯、`uart2`（`SERIAL_8250_DW=y`）、`tsadc` 温控、`saradc`、`DW_WATCHDOG`。
- 编译器特调：`CONFIG_KERNEL_CC_OPTIMIZE_FOR_PERFORMANCE=y` + `CONFIG_TARGET_OPTIONS=y` + `CONFIG_TARGET_OPTIMIZATION="-O2 -pipe -mcpu=cortex-a55+crypto+crc"`。
- **硬性双层硬件精简原则（软件包层 + 内核 `vmlinux` Kconfig 层同时剔除）**：
  - **消除 1GB/2GB 内存与延迟负优化**：关闭 `TRANSPARENT_HUGEPAGE`（消除 `khugepaged` 内存整理毛刺与常驻进程内存膨胀）、`KSM`、`CRASH_DUMP` / `KEXEC_FILE` / `PROC_VMCORE`、`F2FS_FS`、`BSD_PROCESS_ACCT`、`QUOTA`。
  - **剔除非 RK3568 芯片代码与服务器勘误**：关闭 `CLK_PX30` / `CLK_RK3308` / `CLK_RK3328` / `CLK_RK3368` / `CLK_RK3399` / `CLK_RK3528` / `CLK_RK3562` / `CLK_RK3576` / `CLK_RK3588` / `CLK_RV1126B`、`ROCKCHIP_ERRATUM_3588001`、`HISILICON/NVIDIA/RENESAS` 勘误、`ARM_GIC_V5`、`PCIE_ROCKCHIP_HOST`、`PHY_ROCKCHIP_PCIE`、`ARM_SMMU*`、`ARM_SCMI/SCPI*` / `ARM_MHU*`。
  - **剔除 R66S 不存在的硬件子系统**：
    - 无 GMAC / 交换芯片 DSA / 非 Realtek PHY / MDIO 复用（关闭 `STMMAC_ETH` / `DWMAC_*` / `EMAC_ROCKCHIP` / `ARC_EMAC_CORE` / `NET_DSA*` / `MTK_NET_PHYLIB` / `MEDIATEK_GE_PHY` / `MOTORCOMM_PHY` / `PCS_MTK_LYNXI` / `PCS_XPCS` / `MDIO_BUS_MUX*` / `NET_VENDOR_ALIBABA/MUCSE/ZTE` / `NET_SELFTESTS`）
    - 无 NVMe / eMMC SDHCI / UFS / SAS / RAID / SPI NOR（关闭 `BLK_DEV_NVME` / `NVME_CORE` / `BLK_DEV_PCIESSD_MTIP32XX` / `MMC_SDHCI*` / `MMC_CQHCI` / `SCSI_UFSHCD*` / `SCSI_UFS_ROCKCHIP` / `SCSI_SAS*` / `RAID_ATTRS` / `MTD_SPI_NOR` / `PHY_ROCKCHIP_EMMC`）
    - 无 USB Gadget / EHCI / OHCI / Type-C PD / DP / SPI / PWM / 外置电池充电 / 外置 HYM8563 RTC / PS/2 键鼠 / 显示背光 / `rk_iommu`（关闭 `USB_GADGET` / `USB_DWC3_IMX` / `USB_DWC3_DUAL_ROLE` / `USB_EHCI_HCD` / `USB_OHCI_HCD` / `TYPEC*` / `PHY_ROCKCHIP_DP` / `PHY_ROCKCHIP_TYPEC` / `PHY_ROCKCHIP_USBDP` / `SPI*` / `PWM*` / `REGULATOR_PWM` / `MFD_RK8XX_SPI` / `CHARGER_GPIO` / `RTC_DRV_HYM8563` / `BACKLIGHT_*` / `SERIO*` / `EEPROM_*` / `INPUT_FF_MEMLESS` / `INPUT_MATRIXKMAP` / `PCI_STUB` / `THERMAL_EMULATION` / `ROCKCHIP_IOMMU` / `SERIAL_AMBA_PL011` / `SERIAL_8250_EXAR/FSL/PCI/MOXA_PCIE`）
    - 精简冗余 LED 触发器（关闭 `INPUT_LEDS` / `LEDS_PWM` / `LEDS_SYSCON` / `LEDS_TRIGGER_CPU` / `LEDS_TRIGGER_PANIC` / `PHYLIB_LEDS`）
  - **保留硬件必需驱动**：`USB_DWC3_HOST=y`、`SCSI` + `BLK_DEV_SD`（双 USB 3.0 外接存储）、`EXTCON`、`ARM_GIC_V3_ITS` + `PCI_MSI`、`DW_WATCHDOG`、`PCIEASPM_PERFORMANCE=y`、`CPU_FREQ_DEFAULT_GOV_SCHEDUTIL=y`。

---

## 3. 全链路 IPv4/IPv6 双栈与双栈 DNS

- **完整原生双栈组件**：内置 `odhcp6c`、`odhcpd-ipv6only`、`luci-proto-ipv6`，以 **`dnsmasq-full`**（开启 `dhcpv6` + `dnssec` + `nftset`）替代精简版 `dnsmasq`。
- **双栈网络与 RA/DHCPv6 下发**：
  - LAN 默认分配 `/64` 公网前缀（`ip6assign=64`），WAN6 自动申请地址与前缀（`reqaddress=try`、`reqprefix=auto`），WAN 开启 `mtu_fix=1` 保障 PPPoE 双栈无 PMTU 黑洞。
  - **保留 OpenWrt 原生 `odhcp6c` 托管 RA**：不全局设置内核 `accept_ra = 2`，严格保持 OpenWrt `/etc/init.d/sysctl` 的 `accept_ra = 0`（防止内核与 `odhcp6c` 抢收 RA 造成重复默认路由或 LAN 接受异常 RA）。
  - LAN 开启 RA + DHCPv6 混合下发（`ra=server`、`dhcpv6=server`、`ra_slaac=1`、`ra_default=0`、`ra_flags=managed-config other-config`、`dns_service=1`、`ra_lifetime=1800`）：`ra_default=0` 确保 WAN6 无公网 IPv6 时零延迟直走 IPv4、有公网 IPv6 时满血双栈。
- **双栈 DNS 安全与完整性**：`filter_aaaa=0`、`cachesize=4096`、`localservice=1`、`rebind_protection=1`。

---

## 4. 拥塞控制、防火墙与 FullCone NAT

- **内核原生 BBRv3（Linux 7.4 零模糊适配）**：仓库内置经真实 Linux `v7.4` 源码逐函数语义审计且 `--fuzz=0` 验证通过的 `patches/990-tcp-bbrv3-linux-7.4.patch`，编译期默认启用 `CONFIG_TCP_CONG_BBR=y`、`CONFIG_DEFAULT_BBR=y`、`CONFIG_DEFAULT_TCP_CONG="bbr"`、`CONFIG_NET_SCH_FQ=y`、`CONFIG_DEFAULT_FQ=y`、`CONFIG_DEFAULT_NET_SCH="fq"`，并开启 `net.ipv4.tcp_ecn = 1` 激活 BBRv3 ECN 拥塞响应。
- **纯 `firewall4` (`nftables`) 架构**：严格使用 OpenWrt 主线最新 `firewall4` (`nftables`)，**禁止回退 `iptables`/`fw3`，禁止引入 Shortcut-FE (SFE)**。
- **原生 `nftables` FullCone NAT、全接受策略与分平台流量卸载**：集成 SONiC FullCone 内核（仅 nftables 路径：`984` + `986` + `987`）、`libnftnl`、`nftables`、`firewall4` 及 `luci-app-firewall` 补丁与中文翻译；编译期直接固化 `/etc/config/firewall` 默认规则（`defaults` 与 `wan`/`lan` 全部 `ACCEPT`、`flow_offloading='1'`、`fullcone='1'`、`wan.fullcone='1'`、`wan.mtu_fix='1'`）；R66S（RK3568 + RTL8125B 无硬件流表卸载能力）在编译期彻底剔除 `firewall4` 硬件流量卸载逻辑与 LuCI 硬件卸载选项，x86_64 保持原生保留。

---

## 5. 系统默认 `/etc/sysctl.conf` 全场景 TCP/UDP 调优与 7×24 稳态加固

- **开箱即用直写 `/etc/sysctl.conf`（不额外新建 `99-*.conf`）**：OpenWrt `/etc/init.d/sysctl` 在最后加载 `/etc/sysctl.conf`，拥有绝对最高优先级，所有参数均已逐条核对 Linux `v7.4` 官方文档（0 废弃项、0 失效项）。
- **拨号主路由 / 旁路由 / 代理客户端（VLESS TCP + Hysteria2 QUIC/UDP）全场景覆盖**：
  - **主/旁路由与 TPROXY·TUN 防丢包**：`ip_forward=1`、`rp_filter=0`（消除旁路由与策略路由回程误丢包）、`ipv6.forwarding=1`。
  - **NAPI / GRO / RFS 转发核心**：`netdev_budget=600`、`netdev_budget_usecs=8000`、`dev_weight=64`、`gro_normal_batch=16`、`netdev_max_backlog=16384`、`rps_sock_flow_entries=32768`。
  - **UDP / QUIC（Hysteria2）专项**：`rmem_default`/`wmem_default=1048576`（1 MB）、`rmem_max`/`wmem_max=16777216`（16 MB）、`udp_rmem_min`/`udp_wmem_min=16384`（16 KB）、`nf_conntrack_udp_timeout=30`、`nf_conntrack_udp_timeout_stream=180`。
  - **TCP（VLESS / TLS / BBRv3）专项**：`tcp_ecn=1`、`tcp_notsent_lowat=131072`、`tcp_fastopen=3`、`tcp_mtu_probing=1`、`tcp_slow_start_after_idle=0`、`tcp_max_syn_backlog=4096`、`tcp_tw_reuse=1`、`tcp_max_tw_buckets`（R66S `16384` / x86_64 `32768`）、`ip_local_port_range=10240 65535`、`tcp_fin_timeout=15`、`tcp_keepalive`（600s / 30s / 3 次）。
  - **Conntrack 4:1 哈希桶**：通过 OpenWrt 原生 `/etc/modules.d/nf-conntrack` 原地传参（x86_64 `131072 / 32768`，R66S `65536 / 16384`），零自定义 init 服务。
- **7×24 长期不重启稳态红线**：
  - IPv4/IPv6 邻居表 `gc_thresh1/2/3 = 512 / 2048 / 4096`；`vm.min_free_kbytes = 16384`、`vm.dirty_ratio = 15` / `vm.dirty_background_ratio = 5`、`vm.oom_kill_allocating_task = 1`；`kernel.panic = 10`、`kernel.panic_on_oops = 1`；固定 `128 KB` 内存环形日志不落盘。
- **双平台多核调度**：编译期直接在 `config_generate` 固化 `network.globals.packet_steering='2'`（数据包引导开启全部 CPU）；x86_64 额外在编译期默认启用 `irqbalance`；R66S 编译期默认 `schedutil` 调频且不启用 `irqbalance`，全程零开机脚本。
---

## 6. LuCI 界面、主题与语言

- **默认主题**：保持官方原生 `luci-theme-bootstrap`，不引入第三方主题包。
- **中英双语、默认中文**：通过 OpenWrt 官方原生总开关 `CONFIG_LUCI_LANG_zh_Hans=y` 为全部已装 LuCI 应用打包简体中文翻译（保留内置英文 `en`），编译期直接将 `luci.main.lang='zh_cn'` 与 `luci.languages.en='English'` 固化进 `/etc/config/luci`（零开机脚本），默认显示简体中文并支持随时切换英文。
- **菜单精简与首页原生监控**：彻底剔除 LuCI **「系统 -> LED 配置」** 与 **「系统 -> 插件」** 菜单；通过 OpenWrt 原生 `rpcd-mod-ucode`（`/usr/share/rpcd/ucode/luci.sysmetrics`，零常驻进程、零开机脚本）与原生 `10_system.js` 在首页系统概览直接展示 **CPU 使用率、CPU 温度与硬盘温度**（中英双语）。

---

## 7. 真 0 警告标准与三层持久化构建缓存

- **严禁通过任何手段掩盖、过滤、屏蔽或静音警告**，CI 全流程执行真实门禁：
  1. `shellcheck -S warning scripts/*.sh` 必须 0 警告。
  2. Feeds 建链后复检 `./scripts/feeds install -a` 必须 0 `WARNING:` / `ERROR:`。
  3. `make defconfig` 必须 0 `warning:` / `error:` / `recursive dependency` / `override` / `not found`。
  4. `make target/linux/prepare V=s` 必须 0 fuzz、0 rejection（精准匹配 `patch` / `patch-kernel.sh` 真实报错行）。
  5. 全部 GitHub Actions 使用最新 Node 24 原生大版本，0 运行时弃用警告。
- **高并发 + 三层持久化缓存（官方 `actions/cache/restore@v6` + `actions/cache/save@v6` 分离，`if: always()` + 非空/工具链就绪守卫，0 弃用警告）**：
  - 源码下载并发 `4 × vCPU`，工具链/内核/固件编译并发 `2 × vCPU`（失败自动回退 `-j1 V=s` 打印完整报错）。
  - 独立缓存 `openwrt/dl`（源码包）、`staging_dir/host + hostpkg + toolchain-*`（宿主工具与交叉工具链）、`openwrt/.ccache`（Linux 7.4 内核与全部软件包对象缓存，启用压缩），并拆分独立的 `Compile Linux 7.4 kernel` 步骤。

---

## 8. 精选原生应用服务包

- **精选主流 DDNS（原生双栈，单主包零子包）**：编译期直接改造 `ddns-scripts` 主包（断开 `+ddns-scripts-services` 强制依赖改为 `+curl +openssl-util`，将 `aliyun.com`、`cloudflare.com-v4`、`dnspod.com` 国际版、`dnspod.cn`、`dnspod.cn-v3` 5 家服务商脚本与 JSON 直接内嵌进 `ddns-scripts`），不安装任何 `ddns-scripts-*` 独立子包，固件镜像中彻底不存在其余 70+ 冷门商家。
- **纯 `nftables` 版 UPnP**：使用 `miniupnpd-nftables` + `luci-app-upnp`，**显式禁止**拉起 `miniupnpd-iptables`。
- **Nikki + Zashboard 单一面板（纯 `nftables`）**：前置接入官方 `nikkinikki-org/OpenWrt-nikki` (`main`)，内置 `luci-app-nikki` + `nikki` + `mihomo` 核心；编译期剔除 LuCI 中 MetaCubeXD / YACD / Razord 等多余面板选项，仅保留 **Zashboard** 单一面板并将最新 Zashboard 静态文件预置进 `/etc/nikki/run/ui`。
