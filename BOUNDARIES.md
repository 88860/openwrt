# Build Boundaries

## 1. Upstream Tracking
- OpenWrt: always track `openwrt/openwrt` `main` HEAD, latest official feeds, and latest `nikkinikki-org/OpenWrt-nikki` `main` (and latest Zashboard release). Never pin stale commits or old release tags.
- Linux kernel: always track the latest mainline/stable kernel tree via `scripts/apply-kernel.sh` with full generic and target Kconfig/module sync.
- Tooling & CI: keep all build tools, packages, plugins, and GitHub Actions on their latest versions.
- Daily sync: scheduled daily build pulls latest upstream sources, refreshes firmware releases (`latest-<target>` + dated tag), and updates the signed package repository.

## 2. Target Separation
- `x86_64` (`configs/x86_64.config`) and `r66s` (`configs/r66s.config`) use separate hardware, driver, and kernel configurations. Never mix x86 compatibility items into `r66s`.
- Userland application packages and optional repo packages (`=m`) stay identical across both targets.
- Both targets compile kernel and userland with `-O2`.
- `x86_64`: `generic` (EFI + BIOS, SquashFS + Ext4), `-march=x86-64-v2`, modern NICs, NVMe, `lm-sensors`, `kmod-hwmon-drivetemp`, `irqbalance`, native hardware flow offloading retained, conntrack `131072/32768`.
- `r66s`: RK3568 (`lunzn_fastrhino-r66s`, SquashFS + Ext4), `-mcpu=cortex-a55+crypto+crc`, only RK3568 + dual RTL8125B (`kmod-r8169`) + dual USB 3.0 + Micro-SDXC. Hardware flow offloading and its LuCI option removed; `irqbalance`, `uboot-envtools`, `mkf2fs`, `kmod-gpio-button-hotplug`, `CRYPTO_DEV_ROCKCHIP2`, WiFi, BT, audio, DRM/FB, ATA/NVMe, cellular, and non-RK3568 SoC drivers pruned at package and Kconfig levels; conntrack `65536/16384`.

## 3. Exclusive Signed Package Repo
- Official OpenWrt feeds are completely replaced via `CONFIG_VERSION_REPO` pointing exclusively to `https://88860.github.io/openwrt/<target>`.
- All `.apk` packages and `packages.adb` indexes are signed using the persistent repository secret `APK_SIGN_KEY` (`private-key.pem` / `public-key.pem`), ensuring zero untrusted signature errors across daily builds.

## 4. Compile-Time Baking
- Zero custom runtime boot scripts (`uci-defaults`, `rc.local`, `hotplug.d`, custom `/etc/init.d/`). All defaults are baked into source or static files at build time.
- Network & DNS: dual-stack IPv4/IPv6 (`dnsmasq-full` with `dhcpv6`/`dnssec`/`nftset`, `odhcp6c`, `odhcpd-ipv6only`, `ip6assign=64`, `ra_default=0`, `ra_lifetime=1800`, `cachesize=4096`), `packet_steering=2`.
- Kernel & Firewall: native BBRv3 + `fq`, pure `firewall4` (`nftables`, no `iptables`/SFE), SONiC FullCone NAT, default `ACCEPT` on `defaults`/`wan`/`lan`, `flow_offloading=1`, `fullcone=1`, `wan.fullcone=1`, `wan.mtu_fix=1`.
- Static `/etc/sysctl.conf` and `/etc/modules.d/nf-conntrack` (4:1 hashsize), keeping `accept_ra=0`.

## 5. UI & Applications
- LuCI: `luci-theme-bootstrap`, bilingual `zh_cn`/`en` (default `zh_cn`), LED and plugins menus removed, native `rpcd-mod-ucode` (`luci.sysmetrics`) overview metrics (CPU usage, CPU temp, disk temp).
- Proxy: Nikki (`mihomo-meta` only, `mihomo-alpha` dropped) with Zashboard only, pre-bundled into `/etc/nikki/run/ui`.
- Services: `ddns-scripts` patched in-place with 5 providers (`aliyun.com`, `cloudflare.com-v4`, `dnspod.com`, `dnspod.cn`, `dnspod.cn-v3`), `miniupnpd-nftables`.

## 6. Quality Gates
- Build-time zero errors and zero warnings: `shellcheck -S warning`, feeds install audit, `make defconfig` audit, kernel patch 0-fuzz audit, and `kernel_oldconfig` invalid-symbol audit.
- Runtime zero errors and zero warnings: clean kernel log (`dmesg`) and system log (`logread`) with no missing firmware, invalid sysctl keys, deprecated options, unsigned/404 feeds, or broken services.
