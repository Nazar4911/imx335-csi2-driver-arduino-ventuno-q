#!/bin/bash
# READ-ONLY look at the board's device-tree boot partitions (dtb_a / dtb_b).
# Mounts read-only, lists the files, and checks whether the Arduino board tree
# inside matches the one the IMX335 overlay was built against. Changes nothing.
#   sudo bash inspect_dtb_partition.sh
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
echo "kernel: $(uname -r)"
echo "cmdline slot: $(tr ' ' '\n' < /proc/cmdline | grep -i slot || echo '(none)')"
for part in dtb_a dtb_b; do
  P=/dev/disk/by-partlabel/$part
  [ -e "$P" ] || { echo "$part: missing"; continue; }
  echo
  echo "== $part -> $(readlink -f "$P"), $(blockdev --getsize64 "$P") bytes, $(blkid -o export "$P" | grep -E '^(TYPE|LABEL)=' | tr '\n' ' ')"
  M=$(mktemp -d)
  if mount -o ro "$P" "$M" 2>/dev/null; then
    find "$M" -type f -printf "  %10s  %TY-%Tm-%Td %TH:%TM  %P\n"
    python3 - "$M" "$HERE" <<'PY'
import hashlib, os, struct, sys
root, here = sys.argv[1], sys.argv[2]
refs = {}
for k in ("6.8.0-1089-qcom", "6.8.0-1090-qcom"):
    p = os.path.join(here, f"base-{k}.dtb")
    if os.path.exists(p):
        refs[hashlib.sha256(open(p, "rb").read()).hexdigest()] = k
for dp, _, files in os.walk(root):
    for f in files:
        d = open(os.path.join(dp, f), "rb").read()
        i = 0
        while i + 8 <= len(d):
            magic, size = struct.unpack(">II", d[i:i+8])
            if magic != 0xd00dfeed: break
            blob = d[i:i+size]
            if b"arduino,monza" in blob:
                h = hashlib.sha256(blob).hexdigest()
                print(f"  {f}: arduino,monza tree at offset {i}, {size} bytes, "
                      f"{'matches base ' + refs[h] if h in refs else 'differs from both base trees'}")
            i += size
PY
    umount "$M"
  else
    echo "  (not mountable as a filesystem; raw partition)"
    head -c 8 "$P" | od -An -tx1
  fi
  rmdir "$M"
done
