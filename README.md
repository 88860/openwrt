# OpenWrt

Rolling-latest OpenWrt firmware builds for `x86_64` and FastRhino `r66s`.

## Targets

| Target | Config | Notes |
| :--- | :--- | :--- |
| `x86_64` | `configs/x86_64.config` | `x86/64` (`generic`), EFI + BIOS, `-march=x86-64-v2` |
| `r66s` | `configs/r66s.config` | `rockchip/armv8` (`lunzn_fastrhino-r66s`), `-mcpu=cortex-a55+crypto+crc` |

## Build

Actions -> **OpenWrt** -> **Run workflow**.
