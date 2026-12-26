#!/usr/bin/env bash
set -euo pipefail

# Configure upstream feeds before feeds update
if [ -f "./feeds.conf.default" ]; then
  sed -i -E '/^src-git(-full)?[[:space:]]+(telephony|nikki|passwall_packages|passwall_luci)[[:space:]]/d' ./feeds.conf.default
  {
    echo "src-git nikki https://github.com/nikkinikki-org/OpenWrt-nikki.git;main"
    cat ./feeds.conf.default
  } > ./feeds.conf.default.tmp
  mv ./feeds.conf.default.tmp ./feeds.conf.default
  cat ./feeds.conf.default
else
  echo "Error: feeds.conf.default not found." >&2
  exit 1
fi

# Fetch actively maintained upstream JS LuCI plugins into package/extra
rm -rf package/extra
mkdir -p package/extra
git clone --depth 1 --branch main   https://github.com/gdy666/luci-app-lucky.git        package/extra/lucky
git clone --depth 1 --branch master https://github.com/pymumu/openwrt-smartdns.git      package/extra/smartdns
git clone --depth 1 --branch master https://github.com/pymumu/luci-app-smartdns.git     package/extra/luci-app-smartdns
git clone --depth 1 --branch v5     https://github.com/sbwml/luci-app-mosdns.git        package/extra/mosdns
git clone --depth 1 --branch master https://github.com/sbwml/v2ray-geodata.git          package/extra/v2ray-geodata
git clone --depth 1 --branch main   https://github.com/sirpdboy/luci-app-ddns-go.git    package/extra/ddns-go
git clone --depth 1 --branch main   https://github.com/timsaya/openwrt-bandix.git       package/extra/openwrt-bandix
git clone --depth 1 --branch main   https://github.com/timsaya/luci-app-bandix.git      package/extra/luci-app-bandix
git clone --depth 1 --branch main   https://github.com/asvow/luci-app-tailscale.git     package/extra/luci-app-tailscale
git clone --depth 1 --branch main   https://github.com/sirpdboy/luci-app-taskplan.git   package/extra/luci-app-taskplan
git clone --depth 1 --branch main   https://github.com/chenmozhijin/luci-app-socat.git  package/extra/luci-app-socat
