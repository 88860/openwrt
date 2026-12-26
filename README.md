# OpenWrt (`main` + 最新 Linux 7.4 · x86_64 & 电犀牛 R66S)

个人独立维护的 Rolling-Latest OpenWrt 固件仓库：用户态、工具链、feeds 与软件包始终跟随官方 `openwrt/openwrt` `main` 最新主线，内核自主移植并持续跟进最新 Linux Stable 版本（当前 **Linux 7.4**）。

## 支持目标与特调

| 目标 | 架构 / 配置 | 编译器与硬件特调 |
| :--- | :--- | :--- |
| **x86/64** | `configs/x86_64.config` | `-O2 -pipe -march=x86-64-v2`，EFI + Legacy BIOS（SquashFS + Ext4），`irqbalance` + `Packet Steering`，主流 Intel/Realtek/VirtIO/VMXNET3 网卡与 NVMe/USB 工具 |
| **电犀牛 R66S** | `configs/r66s.config` | `rockchip/armv8` (`lunzn_fastrhino-r66s`)，`-Os -pipe -mcpu=cortex-a55+crypto+crc`，**仅保留 RK3568 + 双 2.5G RTL8125B + 双 USB 3.0 + TF 卡驱动**（彻底剔除无线/蓝牙/音视频/显示/SATA/NVMe/蜂窝），双 2.5G 硬中断精确绑核（CPU1/CPU2）+ 跨核 RPS/RFS/XPS + `schedutil` 低延迟升频 |

## 核心特性

- **全栈最新**：官方 `openwrt/openwrt` `main` 主线 + 自主移植最新 **Linux 7.4** 内核 + 最新 CI 运行时。
- **原生内核 BBRv3**：同步官方 `google/bbr` `v3` 最新算法适配最新内核直接编入，默认启用 `bbr` + `fq`。
- **最新 `firewall4` (`nftables`) + 原生 FullCone NAT**：严格纯 `nftables`（不引入 `iptables`/SFE），编译期默认固化防火墙全部 `ACCEPT`、全锥 `FullCone NAT`、软件流量卸载 `Software Flow Offloading` 与全核数据包引导 `packet_steering=2`；R66S 编译期剔除硬件流量卸载及选项，x86_64 原生保留。
- **大小包转发深度优化**：`PREEMPT_NONE`、NAPI 小包预算调优（`netdev_budget=600` / `netdev_budget_usecs=8000` / `netdev_max_backlog=16384`）、RFS 流表加速（`rps_sock_flow_entries=32768`）、网卡 `ethtool` Ring Buffer 自动拉满、网桥免过防火墙、2.5G/10G 缓冲区与 `tcp_slow_start_after_idle=0`。
- **界面精简、首页原生监控与 Nikki**：彻底移除 LuCI `系统 -> LED 配置` / `系统 -> 插件` 菜单，首页原生展示 **CPU 使用率、CPU 温度与硬盘温度**；内置 **Nikki + Zashboard** 单一面板（编译期预置离线静态文件），全程**纯编译期固化、零自定义开机脚本**。
- **真 0 警告门禁**：内置 `shellcheck`、`feeds` 依赖复检、`make defconfig` 与内核补丁 0-fuzz 门禁，严禁掩盖任何警告。详细规则见 [`BOUNDARIES.md`](BOUNDARIES.md)。

## 触发构建

1. 进入仓库 **Actions** → **Build OpenWrt main (Linux 7.4 · x86_64 & R66S)**。
2. 点击 **Run workflow**，选择 `all`、`x86_64` 或 `r66s`，按需修改默认 LAN IP 与主机名。
3. 构建完成后在 **Releases** 或 **Artifacts** 中下载 `.img.gz` 与 `SHA256SUMS.txt`。
