# OpenWrt (`main` + Linux 7.3.8 · x86_64 & 电犀牛 R66S)

基于官方原生 `openwrt/openwrt` (`main`) 源码树，仅叠加 **Linux 7.3.8** 内核树（不替换官方用户态、工具链、feeds 与 `firewall4`），通过 GitHub Actions 自动构建双架构固件。

## 支持目标

| 目标 | 架构 / 配置文件 | 固件特性 |
| :--- | :--- | :--- |
| **x86/64** | `configs/x86_64.config` | 同时输出 EFI 与 Legacy BIOS（SquashFS + Ext4，64 MB 内核 / 512 MB 根分区），内置 Intel/Realtek/VirtIO/VMXNET3 网卡驱动与 NVMe/USB 工具 |
| **电犀牛 R66S** | `configs/r66s.config` | `rockchip/armv8` (`lunzn_fastrhino-r66s`，RK3568)，内置双 2.5G `kmod-r8169` 驱动、`schedutil` 调频优化与存储扩容工具 |

## 核心特性

- **Linux 7.3.8 内核**：仅从 OpenWrt 社区迁移分支 (`openwrt-migration/openwrt73`) 叠加 `7.3.8` 内核树与内核构建定义，完整保留官方 `main` 主线。
- **内核原生 BBRv3**：集成 Linux 7.3 BBRv3 补丁，默认开启 `bbr` 拥塞控制与 `fq` 队列调度。
- **最新 `firewall4` (`nftables`) + 原生 FullCone NAT**：严格保持纯 `nftables` 架构（不引入 `iptables` / SFE），集成 SONiC FullCone 内核、用户态与 LuCI 开关，默认开启 Software Flow Offloading 与 WAN 口 FullCone NAT。
- **高吞吐调优**：默认开启 `irqbalance`、`Packet Steering (RPS)`、网桥免过防火墙（`bridge-nf-call-* = 0`）、高连接跟踪上限（`131072`）、`TCP Fast Open` 与 2.5G/10G 缓冲区调优。
- **精简界面**：彻底移除 LuCI `系统 -> LED 配置` 菜单与对应前端视图。
- **真 0 警告门禁**：工作流内置 `shellcheck`、`feeds`、`make defconfig` 与内核补丁 0-fuzz 审计；严禁任何掩盖/过滤警告的行为，所有项目边界规则记录于 [`BOUNDARIES.md`](BOUNDARIES.md)。

## 触发构建

1. 进入仓库 **Actions** → **Build OpenWrt main (Linux 7.3.8 · x86_64 & R66S)**。
2. 点击 **Run workflow**，选择目标架构（`all`、`x86_64` 或 `r66s`），按需调整默认 LAN IP 与主机名。
3. 构建完成后可在 **Releases** 或当次运行的 **Artifacts** 中下载 `.img.gz` 固件与 `SHA256SUMS.txt`。
