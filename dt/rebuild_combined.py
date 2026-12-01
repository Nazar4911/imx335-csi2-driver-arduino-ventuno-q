#!/usr/bin/env python3
"""Apply the IMX335 overlay to the Arduino board's tree inside combined-dtb.dtb
(a plain concatenation of flattened device trees), leaving every other tree
byte-for-byte untouched.

    python3 rebuild_combined.py SRC_COMBINED OVERLAY.dtbo OUT_COMBINED EXPECTED_BASE.dtb

Refuses unless exactly one tree carries "arduino,monza" and it is identical to
EXPECTED_BASE.dtb (the tree the overlay was generated from). Verifies the
result before writing OUT_COMBINED.
"""
import hashlib
import os
import struct
import subprocess
import sys
import tempfile

MAGIC = 0xD00DFEED


def split(data):
    blobs, i = [], 0
    while i + 8 <= len(data):
        magic, size = struct.unpack(">II", data[i:i + 8])
        if magic != MAGIC or size < 40 or i + size > len(data):
            break
        blobs.append(data[i:i + size])
        i += size
    return blobs, data[i:]


def sha(b):
    return hashlib.sha256(b).hexdigest()


def fdtget(dtb, node, prop):
    r = subprocess.run(["fdtget", dtb, node, prop], capture_output=True, text=True)
    return r.stdout.strip() if r.returncode == 0 else None


def main():
    src, dtbo, out, expected = sys.argv[1:5]
    data = open(src, "rb").read()
    blobs, tail = split(data)
    if not blobs:
        sys.exit(f"{src}: no device trees found")
    hits = [i for i, b in enumerate(blobs) if b"arduino,monza" in b]
    if len(hits) != 1:
        sys.exit(f"expected exactly one arduino,monza tree, found {len(hits)}")
    k = hits[0]
    exp = open(expected, "rb").read()
    if sha(blobs[k]) != sha(exp):
        sys.exit("the board tree in the partition differs from the one the overlay was built "
                 "against (kernel/DT update?): regenerate the overlay first")
    print(f"{src}: {len(blobs)} trees, {len(tail)} trailing bytes; board tree #{k}, "
          f"{len(blobs[k])} bytes, matches {os.path.basename(expected)}")

    with tempfile.TemporaryDirectory() as td:
        base_p, merged_p = os.path.join(td, "base.dtb"), os.path.join(td, "merged.dtb")
        open(base_p, "wb").write(blobs[k])
        subprocess.run(["fdtoverlay", "-i", base_p, "-o", merged_p, dtbo], check=True)
        subprocess.run(["dtc", "-q", "-I", "dtb", "-O", "dts", "-o", os.devnull, merged_p], check=True)
        checks = {
            ("/soc@0/isp@ac7a000", "status"): "okay",
            ("/soc@0/cci@ac13000", "status"): "okay",
            ("/soc@0/cci@ac15000", "status"): "okay",
            ("/soc@0/cci@ac13000/i2c-bus@0/camera@1a", "compatible"): "sony,imx335",
            ("/soc@0/cci@ac15000/i2c-bus@0/camera@1a", "compatible"): "sony,imx335",
            ("/soc@0/qcom,cam-req-mgr", "status"): "disabled",
        }
        for (node, prop), want in checks.items():
            got = fdtget(merged_p, node, prop)
            if got != want:
                sys.exit(f"merged tree check failed: {node} {prop} = {got!r}, want {want!r}")
        merged = open(merged_p, "rb").read()

    new = b"".join(blobs[:k]) + merged + b"".join(blobs[k + 1:]) + tail
    nb, ntail = split(new)
    assert len(nb) == len(blobs) and ntail == tail, "re-split mismatch"
    assert all(sha(nb[i]) == sha(blobs[i]) for i in range(len(blobs)) if i != k), "other trees changed"
    assert sha(nb[k]) == sha(merged)
    open(out, "wb").write(new)
    print(f"new combined: {len(new)} bytes (was {len(data)}); board tree {len(blobs[k])} -> "
          f"{len(merged)} bytes; other {len(blobs) - 1} trees unchanged; checks passed")


if __name__ == "__main__":
    main()
