#!/bin/bash
# Undo install_overlay.sh: put the ORIGINAL dtb_a (oldest backup) back, stop
# loading qcom_camss, and re-enable CamX.
#   sudo bash restore_dtb.sh [backup-file]    then: sudo reboot
set -euo pipefail
PART=/dev/disk/by-partlabel/dtb_a
BKDIR=/var/backups/room_cloud
[ "$(id -u)" = 0 ] || { echo "run with sudo"; exit 1; }
BK=${1:-$(ls -1tr "$BKDIR"/dtb_a-combined-dtb.*.dtb 2>/dev/null | head -1)}
[ -f "${BK:-}" ] || { echo "no backup found in $BKDIR"; exit 1; }
MNT=$(mktemp -d)
trap 'mountpoint -q "$MNT" && umount "$MNT"; rmdir "$MNT"' EXIT
mount -o rw "$PART" "$MNT"
cp "$BK" "$MNT/combined-dtb.dtb.new"; sync
mv -f "$MNT/combined-dtb.dtb.new" "$MNT/combined-dtb.dtb"; sync
[ "$(sha256sum < "$MNT/combined-dtb.dtb")" = "$(sha256sum < "$BK")" ] && echo "restored $BK"
rm -f /etc/modules-load.d/room-cloud-camss.conf && echo "qcom_camss no longer loaded at boot"
if grep -q '^# room_cloud:' /etc/modprobe.d/blacklist-qcom-camera.conf 2>/dev/null; then
  rm -f /etc/modprobe.d/blacklist-qcom-camera.conf && echo "camss blacklist override removed"
fi
if [ -f "/lib/modules/$(uname -r)/updates/imx335.ko" ]; then
  rm -f "/lib/modules/$(uname -r)/updates/imx335.ko" && depmod -a && echo "custom 2-lane imx335 driver removed (stock driver back)"
fi
systemctl enable cam-server.service 2>/dev/null && echo "cam-server re-enabled"
echo "Now: sudo reboot"
