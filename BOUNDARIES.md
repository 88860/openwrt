# OpenWrt 固件项目边界与质量总纲

本文档定义 `88860/openwrt` 在架构覆盖、主线跟随、Linux 7.3.8 最新内核移植、网络栈与性能调优、界面精简、第三方插件集成及 0 警告质量门禁上的硬性规范。

> **维护原则**：
> 1. 用户的每一项新硬性要求都应按模块归类写入本文档，作为永久防回退基准。
> 2. 严禁擅自删除、弱化既有规范；仅当用户明确提出变更时才更新对应条款。
> 3. 每次代码、配置、补丁与工作流变更交付前，须对照本文档完成实机/CI 全量构建验收。

## 1. 目标架构与主线跟随边界

- **双目标架构并行支持**：
  - **x86/64**：`x86/64` → `generic`，同时输出 UEFI（`combined-efi.img.gz`）与 Legacy BIOS（`combined.img.gz`），覆盖 SquashFS 与 Ext4 文件系统。
  - **电犀牛 R66S**：`rockchip/armv8` → `lunzn_fastrhino-r66s`（RK3568，内置双 2.5G 网卡驱动 `kmod-r8169`）。
- **官方 `main` 底座 + Linux 7.3.8 最新内核**：
  - 用户态、包管理（`apk`）、工具链、LuCI 与 `firewall4` 始终基于官方原生 `openwrt/openwrt` 的 `main`（SNAPSHOT）分支，严禁替换为第三方魔改底座。
  - 双架构（`x86/64` 与 `rockchip/armv8`）统一叠加 OpenWrt 官方社区内核迁移树（`openwrt-migration/openwrt73`）的 **Linux 7.3.8** 内核（仅移植内核树，不污染用户态与核心包）；后续官方 `main` 正式合入 7.3+ 时无缝切换回官方原生树。
  - 第三方插件仅按需单包或受控 feed 精准引入，严禁整库覆盖污染官方核心包。

## 2. 内核、防火墙与网络栈性能边界

- **原生内核 BBRv3**：
  - 在 Linux 7.3.8 内核树打入 BBRv3 补丁，编译期启用 `CONFIG_TCP_CONG_BBR=y`、`CONFIG_DEFAULT_BBR=y` 与 `fq` 队列调度器，系统默认启用 `bbr` + `fq`。
- **最新 nftables（`firewall4`）与 FullCone NAT**：
  - 严格使用 OpenWrt 官方最新 `firewall4`（`nftables`）防火墙架构，严禁回退或混入冲突的 `iptables`（`firewall3`）旧栈与 Shortcut-FE（SFE）。
  - 集成面向 7.3 内核的原生 `nftables` FullCone NAT（Broadcom/SONiC 方案：`nf_nat`/`nft_nat` 内核补丁 + `libnftnl` / `nftables` / `firewall4` + LuCI 开关）。
- **已验证的系统与网络性能调优**：
  - **多核中断与转发**：默认内置并启用 `irqbalance` 与多核 `packet_steering`（RPS），保障 R66S 双 2.5G 与 x86 多核线速转发。
  - **协议栈 `sysctl` 调优**：关闭网桥冗余防火墙钩子（`bridge-nf-call-iptables/ip6tables/arptables = 0`）、`nf_conntrack_max = 131072`、`tcp_fastopen = 3`、适配 2.5G/10G 的 socket 读写缓冲与 `bbr` + `fq`。
  - **转发加速**：默认开启 `firewall4` 原生 Software Flow Offloading。
  - **R66S（RK3568）专属调频**：优化 ARM64 `schedutil` 调频响应，避免轻载降频造成突发吞吐抖动。

## 3. 界面定制与组件精简边界

- **剔除 LuCI LED 菜单**：
  - 从 `luci-mod-system` 彻底移除「系统 → LED 配置」菜单项（`admin/system/leds`）及对应前端视图文件（`leds.js`），不在无用设备界面残留无效入口。
- **按需剔除冗余组件**：
  - 所有需要剔除的默认组件均在对应架构的 `.config` 或构建钩子中显式关闭，不残留无用依赖与死配置。

## 4. 真正 0 警告与交付质量门禁

- **严禁屏蔽或掩盖警告**：
  - 严禁通过丢弃日志、正则过滤输出、引入静音补丁（如 `silence-unused-variable-warnings`）或添加全局 `-w` 参数「假消除」警告。
  - 必须对构建链路中的每一条真实警告追查根因并逐条修复（补丁、依赖、配置、脚本或源码级修复）。
- **全链路告警审查范围**：
  - 构建脚本与工作流：`shellcheck` 0 警告。
  - 源码与依赖阶段：`scripts/feeds update/install`、`make defconfig` 0 依赖缺失/覆盖/弃用警告。
  - 补丁合入阶段：所有自定义补丁（7.3.8 内核、BBRv3、nft-fullcone、菜单剔除等）必须干净合入、0 fuzz 0 偏移。
  - 编译与打包阶段：自引入内核模块/补丁源码及 OpenWrt 构建打包全过程出现的所有真实警告必须逐条定位修复，直至实测构建 **0 警告通过**。
