#!/bin/bash
# Load the locally built imx335.ko for this boot only (boot-time driver untouched).
#   sudo bash swap_driver.sh [module params...]   e.g. link_445=1 poweron_delay_us=250000
# Uses the module build_install.sh built for the running kernel; KO=/path/imx335.ko to override.
set -u
[ "$(id -u)" = 0 ] || { echo "run with sudo"; exit 1; }
HERE=$(cd "$(dirname "$0")" && pwd)
KO=${KO:-$HERE/../build/$(uname -r)/imx335/imx335.ko}
[ -f "$KO" ] || { echo "no $KO: run build_install.sh first"; exit 1; }
T0=$(date "+%F %T")
for d in /sys/bus/i2c/drivers/imx335/1[0-9]-*; do
  [ -e "$d" ] && basename "$d" > /sys/bus/i2c/drivers/imx335/unbind
done
rmmod imx335 || exit 1
insmod "$KO" "$@" || exit 1
echo "loaded with: $*"
sleep 3
echo "bound: $(ls /sys/bus/i2c/drivers/imx335/ | grep -E '^1[0-9]-' | tr '\n' ' ')"
journalctl -k --since "$T0" --no-pager | sed -E 's/^.*kernel: //' \
  | grep -i imx335 | grep -viE "dependency cycle|dummy regulator"
