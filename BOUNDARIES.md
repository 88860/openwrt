# 项目边界与维护准则（BOUNDARIES）

本仓库为**个人独立维护的 Rolling-Latest OpenWrt 固件项目**，所有架构选型、内核移植、硬件裁剪、性能特调与编译质量要求均固化于本文件，后续任何改动不得违反以下硬性边界。

---

## 1. 源码底座与全栈最新策略（Rolling Latest）

- **OpenWrt 主线最新**：用户态、工具链、官方 feeds（`packages`、`luci`、`routing` 等）与默认软件包始终跟随官方 [`openwrt/openwrt`](https://github.com/openwrt/openwrt) `main` 分支最新版本，**禁止切换至 LEDE 或其他魔改发行版底座**。
- **Linux 内核自主移植跟进最新稳定版**：不等待 OpenWrt 官方滞后升级内核，自主移植并持续跟进 `kernel.org` 最新 Stable 内核（当前为 **Linux 7.3.8**）。仅叠加内核树与内核构建配套文件（`target/linux/generic/*-7.3`、`target/linux/{x86,rockchip}/*-7.3`、`include/kernel.mk`、`include/image.mk`、`package/kernel/linux/modules/`），保持官方 `main` 其余部分原汁原味。
- **全部组件与 CI 依赖用最新**：用到的软件包、补丁与 GitHub Actions（`checkout@v7`、`cache@v6`、`upload-artifact@v7`、`action-gh-release@v3`）均保持最新稳定版本。

---

## 2. 双目标架构与硬件极致精简

本项目仅维护以下两个目标平台：

### 2.1 `x86/64`（`configs/x86_64.config`）
- 目标：`x86/64` (`generic`)，同时输出 **EFI** 与 **Legacy BIOS** 镜像（SquashFS + Ext4，64 MB 内核分区 / 512 MB 根分区）。
- 编译器特调：`CONFIG_TARGET_OPTIONS=y`，`CONFIG_TARGET_OPTIMIZATION="-O2 -pipe -march=x86-64-v2"`（解锁 SSE4.2 / POPCNT / CMPXCHG16B，兼顾主流软路由兼容性与转发吞吐）。
- 保留常见软路由有线网卡（Intel `igb`/`igc`/`ixgbe`/`e1000e`、Realtek `r8169`、VirtIO/VMXNET3）、NVMe/USB 存储与扩容工具。

### 2.2 电犀牛 R66S（`configs/r66s.config`）
- 精确硬件基线（`rockchip/armv8` → `lunzn_fastrhino-r66s`）：
  - **SoC**：Rockchip RK3568（4 × Cortex-A55 @ 2.0 GHz，ARMv8.2-A + Crypto + CRC）
  - **网络**：2 × Realtek RTL8125B 2.5GbE（PCIe，主线 `kmod-r8169`）
  - **存储与接口**：Micro-SDXC 卡槽、2 × USB 3.0（XHCI/DWC3）、1 × Reset 按键
- 编译器特调：`CONFIG_TARGET_OPTIONS=y`，`CONFIG_TARGET_OPTIMIZATION="-Os -pipe -mcpu=cortex-a55+crypto+crc"`（直接启用 Cortex-A55 硬件加解密与 CRC 指令集）。
- **硬性硬件精简原则**：**彻底剔除一切与 R66S 硬件无关的驱动与软件包**，包括但不限于：
  - 无 Wi-Fi / 无线（剔除 `wpad*`、`iw`、`iwinfo`、`wireless-regdb`、`kmod-cfg80211`、`kmod-mac80211` 及一切无线网卡驱动）
  - 无蓝牙（剔除 `kmod-bluetooth*`、`bluez*`）
  - 无音频 / 视频 / HDMI / GPU 显示（剔除 `kmod-sound*`、`kmod-drm*`、`kmod-fb*`、`kmod-video*`）
  - 无 SATA / NVMe / M.2（剔除 `kmod-ata*`、`kmod-nvme*`）
  - 无蜂窝调制解调器 / WWAN（剔除 `kmod-usb-net-qmi*`、`kmod-usb-net-cdc-mbim` 等）
  - 无交换芯片 / GMAC（仅保留 PCIe 双 2.5G 网卡）

---

## 3. 拥塞控制、防火墙与 FullCone NAT

- **内核原生 BBRv3**：同步官方 [`google/bbr`](https://github.com/google/bbr) `v3` 最新算法针对当前最新 Linux 内核的适配补丁直接编入内核（`CONFIG_TCP_CONG_BBR=y`、`CONFIG_DEFAULT_BBR=y`、`CONFIG_DEFAULT_TCP_CONG="bbr"`、`CONFIG_NET_SCH_FQ=y`），默认启用 `bbr` + `fq`。
- **纯 `firewall4` (`nftables`) 架构**：严格使用 OpenWrt 主线最新 `firewall4` (`nftables`)，**禁止回退 `iptables`/`fw3`，禁止引入 Shortcut-FE (SFE)**。
- **原生 `nftables` FullCone NAT**：集成 SONiC FullCone 内核（仅 nftables 路径：`984` + `986` + `987`）、`libnftnl`、`nftables`、`firewall4` 及 `luci-app-firewall` 补丁与中文翻译，首次启动默认开启全局与 WAN 口 FullCone NAT（可在 LuCI 随时开关）。

---

## 4. 大小包转发与双平台硬件特调（仅保留实测有效项）

所有写入固件的性能优化必须基于 Linux 内核与真实硬件机制验证生效，**拒绝玄学/负优化参数**：

- **通用大小包转发优化（x86_64 + R66S）**：
  - 内核无抢占路由模型（`CONFIG_PREEMPT_NONE=y`），最大化 PPS 转发吞吐。
  - `firewall4` 原生 **Software Flow Offloading** 默认开启（首包建表、后续包走 fastpath，大幅提升大小包转发能力并降低软中断占用）。
  - **NAPI 小包预算调优**：`net.core.netdev_budget = 600`、`net.core.netdev_budget_usecs = 8000`、`net.core.dev_weight = 64`、`net.core.netdev_max_backlog = 16384`，减少 64B–512B 小包高 PPS 下的软中断退出与丢包。
  - **RFS 流表加速**：`net.core.rps_sock_flow_entries = 32768` 配合单队列 `rps_flow_cnt = 4096`，降低跨核 Cache Miss。
  - **大包与高速链路缓冲**：`rmem_max` / `wmem_max = 16 MB`、`tcp_rmem` / `tcp_wmem` 上限 `16 MB`、`tcp_fastopen = 3`、`tcp_mtu_probing = 1`、`tcp_slow_start_after_idle = 0`、`tcp_tw_reuse = 1`、`tcp_fin_timeout = 15`。
  - **网桥与连接跟踪优化**：`bridge-nf-call-{iptables,ip6tables,arptables} = 0`（LAN 内网桥接零防火墙损耗）、`nf_conntrack_max = 131072`、缩短僵死连接超时。
  - **网卡 Ring Buffer 与硬件卸载（`hotplug` + `ethtool-full`）**：网卡就绪时自动将 RX/TX Ring Buffer 提升至硬件上限（降低突发小包 RX dropped），并确保开启硬件校验和、SG、TSO、GSO、GRO。
- **电犀牛 R66S（RK3568 4 核 + 双 2.5G）专属特调**：
  - **精确 SMP 中断绑核 + 跨核 RPS/XPS/RFS**：将 `eth0` 硬中断绑定至 **CPU 1**、`eth1` 硬中断绑定至 **CPU 2**，避免双 2.5G 网卡争抢 CPU 0；同时为 `eth0`/`eth1` 开启跨核 RPS 与 RFS 流表，4 核负载均衡。
  - 禁用 R66S 上的 `irqbalance` 动态迁移，避免 4 核固定双网口拓扑下的中断漂移抖动；CPU 调频采用 `schedutil` 并降低升频延迟（`up_rate_limit_us = 500`）。
- **x86_64 专属特调**：
  - 启用 `irqbalance` + `packet_steering=1` 适配多核/多网口软路由拓扑。

---

## 5. LuCI 界面精简

- 彻底剔除 LuCI **「系统 -> LED 配置」** 菜单（移除 `luci-mod-system.json` 中的 `admin/system/leds` 条目并删除 `leds.js`）。

---

## 6. 真 0 警告标准（Zero-Warning Policy）

- **严禁通过任何手段掩盖、过滤、屏蔽或静音警告**（禁止 `-w`、禁止屏蔽编译器/Kconfig/补丁警告、禁止静默丢弃告警日志）。
- CI 全流程执行真实门禁，发现任何警告必须定位根因并修复：
  1. **静态脚本检查**：`shellcheck -S warning scripts/*.sh` 必须 0 警告。
  2. **Feeds 依赖完整度审计**：建完符号链接后复检 `./scripts/feeds install -a`，必须 0 `WARNING:` / `ERROR:`。
  3. **配置生成审计**：`make defconfig` 必须 0 `warning:` / `override` / `not found`。
  4. **内核补丁审计**：`make target/linux/prepare V=s` 必须 0 fuzz、0 rejection。
  5. **CI 运行环境**：全部 GitHub Actions 使用最新 Node 24 原生大版本，消除运行时弃用警告。
