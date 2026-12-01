# IMX335 MIPI CSI-2 cameras on the Arduino VENTUNO Q

How to make Raspberry-Pi-style **Sony IMX335** camera modules work on the **Arduino VENTUNO Q**
(Qualcomm QCS8300, Ubuntu 24.04, kernel `linux-qcom` 6.8.0-1090). Two cameras stream
2592x1944 RAW10 at up to 30 fps through the standard Linux camera drivers, as plain
V4L2 devices.

**Short version:** Qualcomm's own camera stack (CamX) doesn't support the IMX335, so the
board is switched to the mainline Linux camera drivers instead:

    sensor  (imx335.ko, patched)  ->  CSI-2 receiver  (qcom-camss.ko, patched)  ->  /dev/videoN

Three things are needed:

1. **A device-tree overlay** (`dt/`) that turns CamX off and describes the sensors to Linux.
2. **A patched `imx335` driver.** The stock 6.8 driver only does 4 data lanes; these modules have 2.
3. **A patched `qcom-camss` driver.** This is a bug fix: without it the CSI-2 receiver never
   receives anything on the QCS8300.

```
build_install.sh              rebuild both drivers for a kernel, install / uninstall
patches/camss-qcs8300-csiphy.patch
patches/imx335-ventuno.patch
src/imx335-v6.12.c            upstream imx335 driver from Linux v6.12 (the patch base)
dt/make_overlay.py            generate the device-tree overlay from your board's tree
dt/install_overlay.sh         merge the overlay into the dtb_a boot partition (with backup)
dt/rebuild_combined.py        (used by install_overlay.sh)
dt/enable_camss.sh            let qcom_camss load (it is deny-listed by default)
dt/restore_dtb.sh             undo: original device tree + CamX back
dt/inspect_dtb_partition.sh   read-only look at the dtb_a / dtb_b partitions
dt/swap_driver.sh             load a rebuilt imx335.ko for one boot (testing module parameters)
dt/imx335-mainline.dtso       the overlay as generated for 6.8.0-1090 (reference; generate your own)
```

---

## 1. Hardware facts (confirmed)

| Board label | Datasheet | Linux receiver | CamX slot | Power-enable pin |
|---|---|---|---|---|
| Camera0 | J3_2 | CSIPHY0 / CCI0 | 24 | GPIO64 |
| Camera1 | J3_3 | CSIPHY1 / CCI1 | 26 | GPIO75 (not set up by the overlay) |
| Camera2 | J3_1 | CSIPHY2 / CCI2 | 27 | GPIO82 |

The overlay sets up **Camera0 and Camera2**.

- **Connectors.** 22-pin, 0.5 mm pitch, Pi Compute Module pinout. Pin 17 is the 3.3 V
  camera-enable pin (Pi style); I2C is on pins 20/21.
- **Cable.** A standard 22-pin Pi camera ribbon, contacts facing contacts. A cross-hatched
  ground shield on some wires is normal.
- **Cameras.** IMX335 STARVIS modules (InnoMaker/Arducam type). They use their own 24 MHz
  oscillator: the board sends no clock (MCLK) to Pi-style modules. Output is 2 MIPI lanes
  at 594 MHz (1188 Mbps per lane).
- **Mode.** 2592x1944 RAW10 Bayer RGGB. V4L2 format `pRAA` (packed: 4 pixels in 5 bytes).
  `bytesperline` = 3248, frame = 6,314,112 bytes. Black level about 50 (10-bit).
- **Sensor names change between boots.** The sensor entity is called `imx335 NN-001a`, and
  `NN` (the I2C bus number) can differ from one boot to the next. Always look the sensor up
  from the receiver it is linked to:

      media-ctl -d /dev/mediaN -p | grep -A8 "entity .*: msm_csiphy0 " | grep "<-"

## 2. Setup from a fresh board

    sudo apt install git build-essential linux-headers-$(uname -r) v4l-utils device-tree-compiler python3

1. **Get your board's device tree** (the overlay is generated from it, because it refers to
   nodes by their phandle numbers in that exact tree):

       cd dt
       sudo bash inspect_dtb_partition.sh          # read-only: shows what is on dtb_a / dtb_b
       # copy the "arduino,monza" tree out of dtb_a (see section 5 if you need to extract it),
       # save it here as base.dtb, then:
       dtc -I dtb -O dts -o base.dts base.dtb

2. **Generate and install the overlay**:

       python3 make_overlay.py base.dts > imx335-mainline.dtso
       dtc -@ -I dts -O dtb -o imx335-mainline.dtbo imx335-mainline.dtso
       sudo bash install_overlay.sh            # dry run: builds + verifies, writes nothing
       sudo bash install_overlay.sh --write    # backs up dtb_a, writes it, disables CamX, enables camss

3. **Build and install the drivers**:

       cd ..
       sudo bash build_install.sh --install

4. `sudo reboot`

**Check it worked:**

    modinfo -n qcom-camss imx335                    # both should print .../updates/...
    ls /sys/bus/i2c/drivers/imx335/ | grep 001a      # two sensors bound
    dmesg | grep imx335

**Grab a frame** from Camera0 (tested; stop anything else using the camera first):

    for m in /dev/media*; do media-ctl -d $m -p 2>/dev/null | grep -q "driver *qcom-camss" && M=$m; done
    S=$(media-ctl -d $M -p | grep -A8 "entity .*: msm_csiphy0 " | grep -o "imx335 [0-9]*-001a" | head -1)
    media-ctl -d $M -l '"msm_csiphy0":1->"msm_csid0":0[1],"msm_csid0":1->"msm_vfe0_rdi0":0[1]'
    for e in "$S\":0" "msm_csiphy0\":0" "msm_csiphy0\":1" "msm_csid0\":0" "msm_csid0\":1" "msm_vfe0_rdi0\":0"; do
      media-ctl -d $M -V "\"$e[fmt:SRGGB10_1X10/2592x1944]"; done
    V=$(media-ctl -d $M -e msm_vfe0_video0)
    v4l2-ctl -d $V --set-fmt-video=width=2592,height=1944,pixelformat=pRAA \
             --stream-mmap --stream-count=5 --stream-to=frame.raw
    ls -l frame.raw                                  # 5 x 6,314,112 bytes

For Camera2 use `msm_csiphy2`, `msm_csid1`, `msm_vfe1_rdi0` and `msm_vfe1_video0`.

Receiver chain per connector: Camera0 = `msm_csiphy0 -> msm_csid0 -> msm_vfe0_rdi0 -> msm_vfe0_video0`,
Camera2 = `msm_csiphy2 -> msm_csid1 -> msm_vfe1_rdi0 -> msm_vfe1_video0`. The sensor exposes the usual V4L2
controls (`exposure` in lines, `analogue_gain` in 0.3 dB steps 0-100, `vertical_blanking`
sets the frame rate).

## 3. Device-tree overlay (`dt/`)

| File | What it does |
|---|---|
| `make_overlay.py base.dts > imx335-mainline.dtso` | Generates the overlay. It disables all CamX nodes and adds CCI0/CCI2 I2C buses, the CSIPHY0/2 receivers and the two `sony,imx335` sensors (2 lanes, 594 MHz, 24 MHz clock, enable GPIO). Options: `--lanes 2|4`, `--i2c-hz`, `--mux24`. |
| `install_overlay.sh [--write]` | Merges the overlay into the `dtb_a` boot partition, keeping a backup in `/var/backups/room_cloud/` (and `dt/backup/`). Without `--write` it is a dry run. It also disables Qualcomm's `cam-server` (CamX). |
| `enable_camss.sh` | Removes the deny-list entry that blocks `qcom_camss` from loading (`/etc/modprobe.d/blacklist-qcom-camera.conf` override) and adds `/etc/modules-load.d/room-cloud-camss.conf`. |
| `restore_dtb.sh` | **Undo**: puts the original device tree back and re-enables CamX. Reboot afterwards. |

> Arduino's `arduino-linux-config` rebuilds `dtb_a` on kernel updates, which **drops the
> overlay**. After a kernel update, regenerate `base.dts` from the new tree and re-run
> `install_overlay.sh --write`. See section 5.

## 4. The two driver patches

Installed copies live in `/lib/modules/<kernel>/updates/` (`qcom-camss.ko` and `imx335.ko`).
That folder is searched before the stock drivers (`/etc/depmod.d/ubuntu.conf`:
`search updates ubuntu built-in`). `build_install.sh` keeps its work files in `build/<kernel>/`.

### 4a. `qcom-camss`: CSIPHY fix for QCS8300 (the real bug)

**Symptom.** Both sensors answer on I2C and report "streaming", but the receiver gets
nothing. There are no CSIPHY/CSID interrupts, and `v4l2-ctl --stream-mmap` times out. The
receiver's built-in test pattern *does* work, because it is injected after the PHY.

**Cause.** In Ubuntu's 6.8.0-1090 kernel, QCS8300 support was added under its own version
tag, `CAMSS_8300`. The PHY code in `camss-csiphy-3ph-1-0.c` was not updated and only knows
`CAMSS_8775P` (SA8775P, a sibling chip with the same PHY). For 8300 it therefore:

- reports the PHY as gen1 (`csiphy_is_gen2()` returns false), and
- skips the gen2 lane setup (`csiphy_gen2_config_lanes()`).

So the PHY is programmed with the wrong register layout and never locks onto the incoming data.

**Fix.** Two lines, treating 8300 like 8775P in both places:

```diff
 	case CAMSS_8775P:
+	case CAMSS_8300:
 		r = &lane_regs_sa8775p[0];
 ...
 	case CAMSS_8775P:
+	case CAMSS_8300:
 		ret = true;
```

**Source.** Canonical's tree,
`https://git.launchpad.net/~canonical-kernel/ubuntu/+source/linux-qcom/+git/noble`,
tag `Ubuntu-qcom-<package version>` (e.g. `Ubuntu-qcom-6.8.0-1090.95`), folder
`drivers/media/platform/qcom/camss`. `build_install.sh` fetches only that folder, and skips
the patch if a newer kernel already contains the fix.

### 4b. `imx335`: upstream v6.12 driver plus VENTUNO tweaks

The 6.8 kernel's driver refuses 2-lane sensors. The v6.12 driver supports 2 lanes.
`patches/imx335-ventuno.patch` makes these changes:

| Change | Why |
|---|---|
| `#include <asm/unaligned.h>` | Builds against 6.8 headers (`linux/unaligned.h` is newer). |
| `skip_id_check=1` (param) | These modules read back a non-zero value from register 0x3912. The driver now warns instead of refusing the camera. |
| `poweron_delay_us=20000` (param, writable) | Wait after the enable pin goes high, before the first I2C access. |
| `inck_mhz=24` (param, writable) | Sensor clock choice: 24 (default), 74, 27, 18 or 6 MHz. A debugging aid; tables come from the Zephyr imx335 driver. **Leave at 24.** |
| `link_445=0` (param) | Forces the 445.5 MHz link. Debugging aid; leave off. |
| Register dumps in the log ("regs at detect", "regs after stream start") | Debugging. They show up in `dmesg \| grep imx335`. |

The defaults reproduce the upstream behaviour. To try a parameter for one boot:
`sudo bash dt/swap_driver.sh param=value`.

## 5. Recipes

**After a kernel update** (`uname -r` changed, cameras gone):

    sudo bash build_install.sh --install          # rebuilds both drivers for the running kernel
    sudo reboot

If the cameras are still missing after that (no `imx335` lines in `dmesg`), the update
probably regenerated `dtb_a` and dropped the overlay:

    cd dt
    sudo bash inspect_dtb_partition.sh      # read-only: did the board tree change?
    # if it changed: copy the new arduino,monza tree from dtb_a's combined-dtb.dtb to base.dtb, then
    dtc -I dtb -O dts -o base.dts base.dtb
    python3 make_overlay.py base.dts > imx335-mainline.dtso
    dtc -@ -I dts -O dtb -o imx335-mainline.dtbo imx335-mainline.dtso
    sudo bash install_overlay.sh && sudo bash install_overlay.sh --write && sudo reboot

`combined-dtb.dtb` on `dtb_a` is a plain concatenation of device-tree blobs; the board's
own tree is the one containing the string `arduino,monza` (`inspect_dtb_partition.sh`
prints its offset and size, so `dd` / a few lines of Python can cut it out).

To build for a kernel that is installed but not running yet:
`sudo bash build_install.sh --install 6.8.0-XXXX-qcom` (needs `linux-headers-6.8.0-XXXX-qcom`).

**Undo everything** (back to stock CamX):

    sudo bash build_install.sh --uninstall
    sudo bash dt/restore_dtb.sh && sudo reboot

## 6. Things learned the hard way

- **Never run the CSID test pattern right after a stream has timed out on the same
  receiver.** It hard-freezes the board.
- **`media-ctl -r` resets *all* links.** Set up both cameras' links in one go after a reset,
  or don't reset (link only the camera you are starting) so the other can keep streaming.
- **`buf.sequence` is always 0** from camss: count frames yourself. The buffer timestamps
  are good, so use them to pair left/right frames.
- **The two cameras are not synchronised.** Pair frames by timestamp.
- **Extra `/dev/mediaN` devices after reloading camss.** Reloading camss at runtime
  (`rmmod`/`insmod`) can leave stale devices behind. Pick the one whose `media-ctl -p` says
  `driver qcom-camss`, or reboot.
- **The sensors keep their registers across a driver reload.** Even with the enable pin low,
  so the enable pin may not really power-cycle the module.
- **Wrong leads ruled out while hunting the camss bug** (all showed zero PHY activity before
  the fix, so none of them was the cause): sensor clocks of 6, 18, 24, 27 and 74 MHz; a
  250 ms power-on delay; a 445.5 MHz link; the PHY supply rails (they match CamX: l4a 0.9 V,
  l5a 1.2 V).
- **Qualcomm's `cam-server.service` (CamX) must stay disabled**: it claims the same hardware.

## Licence

GPL-2.0, see [LICENSE](LICENSE). `src/imx335-v6.12.c` and both patches are Linux kernel
code (GPL-2.0-only, see the SPDX header in the source). The camss source is downloaded from
Canonical's kernel tree at build time and is not part of this repository.
