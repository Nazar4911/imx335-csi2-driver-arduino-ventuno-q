#!/bin/bash
# Install the IMX335 mainline-camera overlay into the board's dtb_a boot partition.
#
#   sudo bash install_overlay.sh            dry run: builds and verifies, writes nothing
#   sudo bash install_overlay.sh --write    backs up dtb_a, writes the new tree,
#                                           stops/disables cam-server (CamX), then: sudo reboot
#   undo:  sudo bash restore_dtb.sh         puts the backup back (then reboot)
#
# Note: arduino-linux-config regenerates dtb_a on kernel updates, which drops this
# overlay (the board then simply boots without it); re-run this script afterwards.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
DTBO=$HERE/imx335-mainline.dtbo
BASE=$HERE/base.dtb
PART=/dev/disk/by-partlabel/dtb_a
BKDIR=/var/backups/room_cloud
WRITE=0; [ "${1:-}" = "--write" ] && WRITE=1

[ "$(id -u)" = 0 ] || { echo "run with sudo"; exit 1; }
for f in "$DTBO" "$BASE" "$HERE/rebuild_combined.py"; do [ -f "$f" ] || { echo "missing $f"; exit 1; }; done

MNT=$(mktemp -d); WORK=$(mktemp -d)
cleanup() { mountpoint -q "$MNT" && umount "$MNT"; rmdir "$MNT"; rm -rf "$WORK"; }
trap cleanup EXIT

if [ $WRITE = 1 ]; then mount -o rw "$PART" "$MNT"; else mount -o ro "$PART" "$MNT"; fi
SRC=$MNT/combined-dtb.dtb
[ -f "$SRC" ] || { echo "no combined-dtb.dtb on $PART"; exit 1; }

# Always build from the pristine tree: the oldest backup if this was installed
# before (dtb_a then already holds an overlaid tree), else what is on dtb_a now.
PRISTINE=$(ls -1tr "$BKDIR"/dtb_a-combined-dtb.*.dtb 2>/dev/null | head -1 || true)
FROM=${PRISTINE:-$SRC}
echo "building from: $FROM"
python3 "$HERE/rebuild_combined.py" "$FROM" "$DTBO" "$WORK/new.dtb" "$BASE"

if [ $WRITE = 0 ]; then
  echo "DRY RUN OK - nothing written. To install: sudo bash $0 --write"
  exit 0
fi

mkdir -p "$BKDIR"
STAMP=$(date +%Y%m%d-%H%M%S)
cp -p "$SRC" "$BKDIR/dtb_a-combined-dtb.$STAMP.dtb"
mkdir -p "$HERE/backup" && cp "$SRC" "$HERE/backup/dtb_a-combined-dtb.$STAMP.dtb"
chown -R --reference="$HERE" "$HERE/backup"
echo "backup: $BKDIR/dtb_a-combined-dtb.$STAMP.dtb (copy in $HERE/backup/)"

cp "$WORK/new.dtb" "$MNT/combined-dtb.dtb.new"
sync
mv -f "$MNT/combined-dtb.dtb.new" "$SRC"
sync
[ "$(sha256sum < "$SRC")" = "$(sha256sum < "$WORK/new.dtb")" ] || { echo "VERIFY FAILED - restoring backup"; cp "$BKDIR/dtb_a-combined-dtb.$STAMP.dtb" "$SRC"; sync; exit 1; }
echo "written and verified: $PART combined-dtb.dtb"

systemctl disable --now cam-server.service 2>/dev/null && echo "cam-server (CamX) stopped and disabled"
# dragonwing-defaults deny-lists qcom_camss; enable_camss.sh overrides that and loads it.
bash "$HERE/enable_camss.sh" >/dev/null 2>&1 || true
echo "qcom_camss set to load at boot (blacklist override in /etc/modprobe.d)"
echo
echo "Now reboot to load the new device tree:  sudo reboot"
echo "Undo any time:  sudo bash $HERE/restore_dtb.sh  (then reboot)"
