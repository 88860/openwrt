# 构建边界与约束清单

本文件定义本仓库不可违背的工程边界。所有脚本修改、包增删与工作流调整均以此为准；规则变更时直接修订对应条目，不保留过时内容。

## 1. 上游追踪与发布策略

1. **双主线追踪**：
   - OpenWrt 源码固定拉取 `openwrt/openwrt` `main` 最新提交及官方 feeds 最新状态，不锁死旧 release tag。
   - Linux 内核通过 `scripts/apply-kernel.sh` 同步最新主线/稳定内核树，完整覆盖 `target/linux/generic`、`package/kernel/linux/modules` 与对应目标子配置；小版本跟随上游自动更新，跨大版本升级需人工适配补丁与 Kconfig 后再切源。
   - Nikki 固定拉取 `nikkinikki-org/OpenWrt-nikki` `main` 最新提交，跟随上游已验证的 `mihomo-meta` 版本，不在脚本里强行覆写其版本号。
   - 第三方可选插件仅收录 GitHub 活跃维护的纯 JS（LuCI2）仓库，严禁引入多年停更插件、Lua 旧界面插件或 `luci-compat` 依赖。
2. **构建与发版分离**：
   - **每日定时构建（`schedule`，UTC `20:00`）**：强制以 `packages` 模式执行，仅运行 `make package/compile` + `make package/index`，不打包固件镜像、不上传固件 Artifact、不创建或覆盖 GitHub Releases。
   - **手动触发（`workflow_dispatch`）**：默认 `mode=full`（完整编译固件 + 发布双端合并 Release + 更新 `latest` + 自动清理旧 Release/Tag + 全量刷新软件源），也支持手动选 `mode=packages` 单独刷软件源。
   - 每日 `packages` 模式更新 GitHub Pages 时，**仅覆盖 `packages/`（用户态系统包与插件）与 `public-key.pem`，严格保留既有 `targets/`（`kmod-*` 内核模块）不动**，确保已刷入固件的路由器在装内核模块时不发生 `vermagic` 冲突，同时用户态系统包与插件可随时通过 `apk upgrade` 升级。

## 2. 目标架构与硬件严格隔离

1. **硬件与驱动完全分离**：`configs/x86_64.config` 与 `configs/r66s.config` 各自独立维护平台、内核与驱动配置，严禁将 x86 兼容驱动、传感包或 x86 专属组件混入 `r66s`。
2. **编译优化**：两款目标的内核与用户态均统一采用 `-O2`。
3. **`x86_64` 专属配置**：
   - 目标：`x86/64`（`generic`），EFI + BIOS，SquashFS + Ext4，根分区 `512 MB`，内核分区 `64 MB`，`-march=x86-64-v2`。
   - 硬件支持：主流有线网卡（`r8169` / `e1000e` / `igb` / `igc` / `ixgbe` 等）、NVMe、`lm-sensors`、`kmod-hwmon-drivetemp`、`irqbalance`（默认启用）。
   - 转发与连接跟踪：保留原生硬件流卸载能力；`nf_conntrack_max=131072`，`hashsize=32768`，`tcp_max_tw_buckets=32768`。
   - 专属可选包：`luci-app-dockerman=m` 仅编入 `x86_64` 软件源。
4. **`r66s` 专属配置**：
   - 目标：`rockchip/armv8`（`lunzn_fastrhino-r66s`），SquashFS + Ext4，根分区 `512 MB`，`-mcpu=cortex-a55+crypto+crc`。
   - 硬件收敛：仅保留 RK3568 核心外设、双 2.5G RTL8125B（`kmod-r8169`，含 Linux 7.4 必需的 `+kmod-phylink`）、双 USB 3.0 与 Micro-SDXC。
   - 彻底裁剪：在包配置与内核 Kconfig 层剔除非 RK3568 SoC 驱动、Wi-Fi、蓝牙、音频、DRM/FB 显示、ATA/NVMe、蜂窝模块、`CRYPTO_DEV_ROCKCHIP2`、`irqbalance`、`uboot-envtools`、`mkf2fs`、`kmod-gpio-button-hotplug`、`smartmontools`；移除硬件流卸载及对应 LuCI 界面选项。
   - 连接跟踪：兼顾 1GB/2GB 内存版本，`nf_conntrack_max=65536`，`hashsize=16384`，`tcp_max_tw_buckets=16384`。
5. **用户态对齐**：除 `luci-app-dockerman=m` 仅限 `x86_64` 外，两款目标的内置用户态应用与自有源可选插件（`=m`）保持一致。

## 3. 独立签名软件源

1. **完全替换官方源**：通过 `CONFIG_VERSIONOPT=y`、`CONFIG_VERSION_REPO="https://88860.github.io/openwrt/<target>"`、`CONFIG_SIGNED_PACKAGES=y` 将固件内置 `distfeeds.list` 唯一指向自有 GitHub Pages 源，彻底剔除官方源及其他第三方源。
2. **固定签名私钥**：ECDSA P-256 私钥保存在仓库 Secrets 的 `APK_SIGN_KEY` 中，构建前校验非空并生成 `private-key.pem` 与 `public-key.pem`，公钥内置进固件 `/etc/apk/keys/`。所有 `.apk` 与 `packages.adb` 均由同一私钥签名，空 feed 目录也必须生成合法签名空索引，杜绝 404 与不受信任签名报错。
3. **去重规则**：第三方插件在 `feeds update -a` 与 `feeds install -a` 完成后克隆至 `package/extra/`；若与官方 feed 同名（如 `mosdns`、`v2ray-geodata`、`ddns-go`），先在 `feeds update -i` 前删除官方 feed 内对应目录，确保 `feeds` 阶段零 override 警告。官方已维护最新版且无异常依赖的包（如 `smartdns` + `luci-app-smartdns`）优先直接使用官方源。

## 4. 纯编译期固化与零运行期自定义脚本

1. **零自定义开机/热插拔脚本**：固件内严禁添加自定义 `uci-defaults`、`rc.local`、`hotplug.d` 或 `/etc/init.d/` 脚本。所有系统、网络、防火墙、界面与内核默认值均在编译期直接改写上游源码或静态配置文件；`scripts/diy-part2.sh` 仅在构建机运行，不打包进固件。
2. **基础系统默认项**：
   - 默认 LAN IP 保持 `192.168.1.1`（不做自动改 LAN IP 的热插拔脚本，需调整时通过工作流输入参数 `lan_ip` 指定），主机名默认 `OpenWrt`，时区固化为 `Asia/Shanghai`（`CST-8`）。
   - `network.globals.packet_steering='2'`（全 CPU 数据包引导）。
3. **双栈网络与 IPv6 原生自适应**：
   - 组合：`dnsmasq-full`（启用 `dhcpv6`/`dnssec`/`nftset`，`cachesize=4096`）、`odhcp6c`、`odhcpd-ipv6only`。
   - `lan` 默认 `ip6assign='64'`，`wan6` 默认 `reqaddress='try'`、`reqprefix='auto'`。
   - 同时改写 `dnsmasq/files/dhcp.conf` 与 `odhcpd/files/odhcpd.defaults`，固化 `odhcpd` 原生 `hybrid` 模式：`dhcp.lan` 设为 `ra='hybrid'`、`dhcpv6='hybrid'`、`ndp='hybrid'`、`ra_default='0'`、`ra_lifetime='1800'`、`dns_service='1'`；新增 `dhcp.wan6`（`interface='wan6'`、`ignore='1'`、`master='1'`、`ra='hybrid'`、`dhcpv6='hybrid'`、`ndp='hybrid'`）。拨号拿到 PD 前缀时自动走 `server` 下发，二级路由无 PD 时自动切 `relay` 中继。
4. **内核与防火墙**：
   - 仅保留原生 `firewall4`（`nftables`），不引入 `iptables` 或 SFE。
   - 内核原生集成 BBRv3 补丁（`patches/990-tcp-bbrv3.patch`）与 `fq` 默认队列，集成 SONiC FullCone NAT。
   - 防火墙默认 `defaults`/`wan`/`lan` 放行策略为 `ACCEPT`，开启 `flow_offloading='1'`、`fullcone='1'`、`wan.fullcone='1'`、`wan.mtu_fix='1'`。
   - 编译期直接写入静态 `/etc/sysctl.conf` 与 `/etc/modules.d/nf-conntrack`（4:1 `hashsize`），保持 `accept_ra=0`，覆盖 BBRv3+FQ+ECN、NAPI/GRO、双栈邻居表上限、UDP/QUIC 与 TCP 缓冲及 7x24 稳定性参数。

## 5. 界面、监控与内置应用

1. **LuCI 界面**：
   - 主题固定 `luci-theme-argon`（v3+ 已内置 Argon 主题设置，无需额外兼容包）+ `luci-i18n-argon-config-zh-cn`，彻底剔除 `luci-theme-bootstrap`；内置中英双语且默认 `zh_cn`。
   - 编译期从 `luci-mod-system.json` 与前端视图中彻底移除「系统 → LED 配置」（`leds`）与「系统 → 插件」（`plugins`），并同步移除 `base-files` 中无用的 `/etc/init.d/led` 与 `/etc/init.d/gpio_switch` 启动脚本，完整保留「系统 → 软件包」用于在线更新。
2. **首页原生指标扩展**：
   - 通过原生 `rpcd-mod-ucode`（`/usr/share/rpcd/ucode/luci.sysmetrics`，零常驻进程）与 `10_system.js` 补丁提供指标，不引入额外守护进程或第三方主题卡片。
   - 展示顺序固定为：静态信息 → 本地时间 / 运行时间 → **CPU 使用率** → **平均负载** → **CPU 温度** → **硬盘温度**。
   - 硬盘温度优先读 `/sys/class/hwmon`（`nvme` / `drivetemp`），`smartctl -n standby` 仅作不唤醒休眠盘的兜底；当设备无有效 NVMe/SATA 硬盘温度传感器（如仅使用 SD 卡 / eMMC 的 R66S）时，前端自动隐藏「硬盘温度」整行。
3. **Nikki 与分流默认项**：
   - 内核仅保留 `mihomo-meta`，编译期移除 `mihomo-alpha` 及其 `CONFLICTS` 声明以消除 Kconfig 循环依赖。
   - 前端 `mixin.js` 剔除 `MetaCubeXD` / `YACD` / `Razord`，仅保留 `Zashboard` 单一面板，并将最新 Zashboard 静态文件预置到 `/etc/nikki/run/ui`。
   - 编译期从 `MetaCubeX/meta-rules-dat` 预置最新 `GeoSite.dat`、`GeoIP.dat`、`country.mmdb`、`ASN.mmdb` 至 `/etc/nikki/run/`，并默认开启 24 小时 GeoX 自动更新（`geox_auto_update='1'`、`geox_update_interval='24'`）。
   - `nikki.conf` 默认固化：`unify_delay='1'`、`tcp_concurrent='1'`、`dns_mode='redir-host'`、清空 `fake_ip_range`、`fake_ip_cache='0'`、`fake_ip_ping_hijack='0'`、`sniffer='1'`、`sniffer_sniff_dns_mapping='1'`、`sniffer_sniff_pure_ip='1'`、`sniffer_sniff='1'`；其余 DNS 覆盖、Hosts 覆盖、规则覆盖保持关闭以完整尊重用户配置文件。
   - 修改 `nikki/files/uci-defaults/init.sh`，将首次开机随机密钥由 6 位纯数字升级为 `/dev/urandom` 生成的 32 位混合字符串（`A-Za-z0-9_.*@!~-`），不向公开仓库写入静态密钥。
4. **基础服务**：
   - `ddns-scripts` 原地改写 Makefile，断开 `ddns-scripts-services` 依赖，直接内嵌 `aliyun.com`、`cloudflare.com-v4`、`dnspod.com`、`dnspod.cn`、`dnspod.cn-v3` 五家服务商脚本与配置，并内置轻量级 `drill` 支持 DDNS TCP DNS 解析。
   - UPnP 使用 `miniupnpd-nftables`。

## 6. 质量门禁与仓库规范

1. **构建期 0 错误 0 警告门禁**：
   - `Lint`：`shellcheck -S warning scripts/*.sh` 必须零警告；内嵌 Python 块须通过 `ast.parse`。
   - `Feeds`：`feeds update -a` 与二次 `feeds install -a` 不允许出现任何 `WARNING:` 或 `ERROR:`。
   - `Configure`：`make defconfig` 不允许出现 `warning:`、`error:`、`recursive dependency`、`override` 或 `not found`。
   - `Toolchain`：`make target/linux/prepare` 内核补丁必须 0-fuzz、0-reject。
   - `Build kernel`：`make kernel_oldconfig` 不允许出现 `warning: symbol value .* invalid for`。
2. **运行期零报错标准**：刷机启动后的 `dmesg` 与 `logread` 应无缺失固件文件、无效 sysctl 键、废弃配置项、签名错误、软件源 404 或异常崩溃服务。
3. **缓存与速度**：统一缓存命名规范（`cache-shared-dl-<sha>`、`cache-<target>-toolchain-<hash>`、`cache-<target>-ccache-<sha>-<run_id>`）；双端共享 `dl`（保存前自动去重旧内核源码包）、`toolchain` 精确命中时刷新 stamp 免重编、`ccache` 强制 `ccache -M 1G -c` 控容；每次构建结束自动运行 `prune-caches` 仅保留每类最新 1 份并清理过期/旧命名缓存，同时自动清理历史已完成的 Actions 构建记录，稳态控制在 ~5 GB（远低于 10 GB 上限）；使用 `sudo rm -rf` 快速释放构建机磁盘空间。
4. **命名与文档风格**：工作流、Job 与 Step 名称保持简短直白（1–2 个词，不加括号备注）；文件名、工作流与文档标题不写死内核具体版本号；文档简洁客观，不堆砌套话。
