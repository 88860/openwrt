# OpenWrt 原生固件自动构建（x86/64 · main）

基于官方原生 [openwrt/openwrt](https://github.com/openwrt/openwrt) `main`（SNAPSHOT）分支的 **x86/64** 固件 GitHub Actions 自动构建仓库，零第三方魔改源，纯净可控。

## 内置内容
- **引导与分区**：同时输出 **EFI** 与 **Legacy BIOS** 镜像，均提供 **SquashFS**（支持重置恢复出厂）与 **Ext4**（便于直接调整分区大小）版本；默认内核分区 `64 MB`、根分区 `512 MB`。
- **Web 管理**：官方 LuCI + HTTPS（`luci-ssl`）+ 简体中文语言包。
- **网卡驱动**：Intel（`e1000` / `e1000e` / `igb` / `igc` 2.5G / `ixgbe` 10G）、Realtek（`r8169` / `rtl8152`）、虚拟化（`virtio-net` / `vmxnet3`）。
- **存储与工具**：NVMe / USB 存储、`ext4` / `vfat` / `exfat`、`block-mount`、`lsblk`、`parted`、`resize2fs`、`curl`、`htop`、`iperf3`、`ethtool`、`openssh-sftp-server`。
- **默认设置**：管理地址 `192.168.1.1`（可在触发构建时自定义），时区 `Asia/Shanghai`（CST-8），初始无密码。

## 开始构建
1. 打开本仓库的 **Actions → Build Vanilla OpenWrt (x86_64 main)**。
2. 点击 **Run workflow**，按需修改默认 LAN IP、主机名或是否发布到 Releases。
3. 首次全新编译约需 45–90 分钟（已启用 `ccache`，后续增量编译会明显提速）。
4. 构建完成后，在 **Releases** 或本次运行的 **Artifacts** 中下载固件。

## 镜像选择说明
| 文件名关键字 | 引导方式 | 文件系统 | 适用场景 |
| --- | --- | --- | --- |
| `squashfs-combined-efi.img.gz` | UEFI | SquashFS | 现代软路由 / PVE UEFI 虚拟机（推荐，支持恢复出厂） |
| `squashfs-combined.img.gz` | Legacy BIOS | SquashFS | 老主板 / 传统 BIOS 虚拟机 |
| `ext4-combined-efi.img.gz` | UEFI | Ext4 | 需要直接读写扩容根分区的 UEFI 设备 |
| `ext4-combined.img.gz` | Legacy BIOS | Ext4 | 需要直接读写扩容根分区的 BIOS 设备 |

## 自定义扩展
- **增删软件包**：直接编辑 [`configs/x86_64.config`](configs/x86_64.config)。
- **追加自定义 Feed**：编辑 [`scripts/diy-part1.sh`](scripts/diy-part1.sh)。
- **修改默认系统配置**：编辑 [`scripts/diy-part2.sh`](scripts/diy-part2.sh)。
