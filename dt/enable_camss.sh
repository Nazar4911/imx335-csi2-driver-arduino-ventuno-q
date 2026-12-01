#!/bin/bash
# Let the mainline camera pipeline (qcom_camss) load: dragonwing-defaults
# deny-lists it in /usr/lib/modprobe.d/blacklist-qcom-camera.conf, which also
# stops systemd-modules-load. A same-named file in /etc/modprobe.d overrides
# that file, so copy it without the qcom_camss line, then load camss now.
#   sudo bash enable_camss.sh          (undo: restore_dtb.sh removes the override)
set -euo pipefail
[ "$(id -u)" = 0 ] || { echo "run with sudo"; exit 1; }
SRC=/usr/lib/modprobe.d/blacklist-qcom-camera.conf
DST=/etc/modprobe.d/blacklist-qcom-camera.conf
{ echo "# room_cloud: copy of $SRC without qcom_camss (mainline camss for the IMX335s)"
  grep -v '^blacklist qcom_camss' "$SRC"; } > "$DST"
echo "wrote $DST"
echo qcom_camss > /etc/modules-load.d/room-cloud-camss.conf
modprobe qcom_camss && echo "qcom_camss loaded"
sleep 2
ls /dev/media* /dev/video* 2>/dev/null | tr '\n' ' '; echo
