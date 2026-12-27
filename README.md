# OpenWrt

面向 `x86_64` 与快犀牛 `r66s` 的滚动自用 OpenWrt 构建仓库，持续跟踪官方 `openwrt/openwrt` `main` 主线与最新稳定 Linux 内核，并自带独立签名软件源。

## 目标设备

| 目标 | 配置文件 | 平台与编译参数 |
| :--- | :--- | :--- |
| `x86_64` | `configs/x86_64.config` | `x86/64`（EFI + BIOS，SquashFS / Ext4），`-march=x86-64-v2` |
| `r66s` | `configs/r66s.config` | `rockchip/armv8`（`lunzn_fastrhino-r66s`，SquashFS / Ext4），`-mcpu=cortex-a55+crypto+crc` |

## 特性概览

- **网络与内核**：原生 `firewall4`（`nftables`）、BBRv3 + `fq`、SONiC FullCone NAT、`packet_steering=2`、静态 `/etc/sysctl.conf` 与 4:1 `nf_conntrack`。
- **IPv6 自适应**：编译期固化 `odhcpd` 原生 `hybrid` 模式（`lan` + `wan6` `master`），拨号拿到 PD 前缀时自动走 `server`，二级路由无 PD 时自动切 `relay` 中继。
- **代理与分流**：内置 Nikki（`mihomo-meta`）与 Zashboard 单一面板，编译期预置离线面板及最新 `GeoSite.dat` / `GeoIP.dat` / `country.mmdb` / `ASN.mmdb`；默认 `redir-host`、关闭 Fake-IP、开启嗅探器 / 统一延迟 / TCP 并发，首次开机通过 `/dev/urandom` 生成 32 位随机混合密钥。
- **系统与界面**：默认 `Argon` 主题（内置主题配置，剔除原版 Bootstrap）、LuCI 中英双语（默认简体中文），移除 LED 与插件菜单；通过原生 `rpcd-mod-ucode` 扩展首页 CPU 使用率、CPU 温度与硬盘温度（无硬盘传感器时自动隐藏）；`ddns-scripts` 内嵌 5 家常用服务商（阿里云、Cloudflare、DNSPod 国际/国内/v3）。
- **独立签名软件源**：完全替换官方源，指向 `https://88860.github.io/openwrt/<target>`，使用固定私钥（`APK_SIGN_KEY`）对全部 `.apk` 与 `packages.adb` 签名。

## 构建方式

- **手动构建固件**：`Actions` → **OpenWrt** → **Run workflow**
  - `mode=full`（默认）：编译双端固件镜像与全部软件包，发布双端合并 Release（同页包含 `x86_64` 与 `r66s`）、更新 `latest` 标签并自动清理旧 Release 与旧 Tag，并全量同步 GitHub Pages 软件源（含 `targets/` 内核模块）。
  - `mode=packages`：仅编译软件包并刷新 GitHub Pages 用户态包目录，保留现有内核模块不动。
- **每日自动更新包**：每天 UTC `20:00`（北京时间 `04:00`）自动以 `packages` 模式同步上游最新源码并更新自有软件源，不生成固件镜像、不创建 Release。路由器内可直接在「系统 → 软件包」升级系统包与插件。

## 维护规范

所有架构约束、硬件隔离清单、默认配置与构建门禁详见 [BOUNDARIES.md](BOUNDARIES.md)。
