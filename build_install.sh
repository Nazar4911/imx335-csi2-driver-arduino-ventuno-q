#!/bin/bash
# Rebuild the two patched camera drivers for a kernel and (optionally) install them.
# Needed again after EVERY kernel upgrade (modules are tied to one kernel version).
#
#   bash build_install.sh                 build for the running kernel
#   bash build_install.sh 6.8.0-1091-qcom build for another installed kernel
#   sudo bash build_install.sh --install [KVER]   build + install into /lib/modules/KVER/updates
#   sudo bash build_install.sh --uninstall [KVER] remove them (stock drivers come back after reboot)
#
# Needs: git, build-essential, linux-headers-KVER, internet (first build per kernel).
# See DRIVERS.md for what the patches do and why.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
MODE=build
case "${1:-}" in --install|--uninstall) MODE=${1#--}; shift ;; esac
K=${1:-$(uname -r)}
UPD=/lib/modules/$K/updates
REPO=https://git.launchpad.net/~canonical-kernel/ubuntu/+source/linux-qcom/+git/noble
CAMSS_DIR=drivers/media/platform/qcom/camss

if [ "$MODE" = uninstall ]; then
  [ "$(id -u)" = 0 ] || { echo "run with sudo"; exit 1; }
  rm -fv "$UPD/qcom-camss.ko" "$UPD/imx335.ko"
  depmod -a "$K"
  echo "removed; reboot to get the stock drivers back"
  exit 0
fi

KB=/lib/modules/$K/build
[ -d "$KB" ] || { echo "no headers for $K: sudo apt install linux-headers-$K"; exit 1; }
# Ubuntu source tag for this kernel, e.g. 6.8.0-1090-qcom -> package 6.8.0-1090.95 -> Ubuntu-qcom-6.8.0-1090.95
VER=$(dpkg-query -W -f='${Version}' "linux-image-$K" 2>/dev/null || dpkg-query -W -f='${Version}' "linux-modules-$K")
TAG=Ubuntu-qcom-$VER
W=$HERE/build/$K
mkdir -p "$W"
echo "kernel $K, source tag $TAG, work dir $W"

# ---- qcom-camss (CSIPHY fix for QCS8300) ----
if [ ! -d "$W/linux/.git" ]; then
  git clone --depth 1 --branch "$TAG" --filter=blob:none --sparse "$REPO" "$W/linux"
  git -C "$W/linux" sparse-checkout set "$CAMSS_DIR"
fi
if grep -q "case CAMSS_8300:" "$W/linux/$CAMSS_DIR/camss-csiphy-3ph-1-0.c"; then
  echo "camss: CAMSS_8300 already handled in csiphy (patched earlier, or fixed upstream)"
else
  git -C "$W/linux" apply "$HERE/patches/camss-qcs8300-csiphy.patch"
  echo "camss: patch applied"
fi
rm -rf "$W/camss"; cp -r "$W/linux/$CAMSS_DIR" "$W/camss"
make -C "$KB" M="$W/camss" CONFIG_VIDEO_QCOM_CAMSS=m modules

# ---- imx335 (upstream v6.12 driver: 2-lane support + Ventuno tweaks) ----
rm -rf "$W/imx335"; mkdir -p "$W/imx335"
cp "$HERE/src/imx335-v6.12.c" "$W/imx335/imx335.c"
(cd "$W/imx335" && patch -p1 < "$HERE/patches/imx335-ventuno.patch")
printf 'obj-m += imx335.o\n' > "$W/imx335/Makefile"
make -C "$KB" M="$W/imx335" modules

# ---- sanity: built against the right kernel ----
WANT=$(modinfo -k "$K" -F vermagic videodev)
for ko in "$W/camss/qcom-camss.ko" "$W/imx335/imx335.ko"; do
  [ "$(modinfo -F vermagic "$ko")" = "$WANT" ] || { echo "vermagic mismatch: $ko"; exit 1; }
done
echo "built OK: $W/camss/qcom-camss.ko  $W/imx335/imx335.ko"

if [ "$MODE" = install ]; then
  [ "$(id -u)" = 0 ] || { echo "run with sudo for --install"; exit 1; }
  install -D -m 0644 "$W/camss/qcom-camss.ko" "$UPD/qcom-camss.ko"
  install -D -m 0644 "$W/imx335/imx335.ko" "$UPD/imx335.ko"
  depmod -a "$K"
  echo "installed. modprobe will now use:"
  modinfo -k "$K" -n qcom-camss imx335
  echo "reboot to load them"
fi
