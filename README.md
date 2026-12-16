# Debian + Plasma Mobile on the Anbernic RG353M's internal eMMC

Mainline U-Boot and stock Debian 13 (trixie) running from the RG353M's internal
eMMC, with the SD slot still able to boot other systems (ROCKNIX, rescue cards).

Status (2026-12-15): booting from eMMC; display, touchscreen, sticks, buttons,
rumble, Wi-Fi, audio, battery/charger and Plasma Mobile all working.

## What's in here

| Path | What it is |
|---|---|
| `fetch-sources.sh` | Fetches the exact U-Boot / rkbin / rkdeveloptool commits used and applies our patches |
| `build.sh` | Builds `u-boot/u-boot-rockchip.bin` (`anbernic-rgxx3-rk3566_defconfig`, rkbin BL31 v1.46, DDR 1560 MHz) |
| `patches/0001-rgxx3-hold-FN-to-boot-from-eMMC.patch` | U-Boot patch: hold FN at power-on to boot the eMMC even with a card in TF1 |
| `patches/0002-rgxx3-SPL-SD-clock-cap-and-boot-diagnostics.patch` | SPL: 25 MHz SD clock cap; records boot source, load errors and SD clock registers |
| `patches/0003-SPL-trace-SD-card-bring-up-and-retry-init.patch` | SPL: retries SD card init twice; records a trace of the card handshake |
| `build-debian.sh` | Builds a bootable Debian arm64 SD image (debootstrap under qemu-user) with U-Boot at sector 64 |
| `device-setup/setup.sh` | On the device: kernel headers, DKMS drivers, Plasma Mobile with SDDM auto-login |
| `device-setup/rg353-input-dkms/` | DKMS package of mainline drivers Debian doesn't build (see below) |
| `device-setup/dkms-reinstall.sh` | Rebuild/reinstall the DKMS package |
| `device-setup/install-emmc.sh` | On the device (booted from SD): copy the running system to the eMMC, U-Boot last |
| `device-setup/spl-test-sd.sh` | SPL update step 1: write a new U-Boot to the TF1 test card and blank the eMMC's bootloader area |
| `device-setup/spl-write-emmc.sh` | SPL update step 2 (or rollback): write a known build to the eMMC, boot header last |
| `config/home/.config/…` | Per-user Plasma fix: KWin on OpenGL ES (see below) |
| `screenshots/plasma-mobile.png` | Plasma Mobile app drawer on the device (640×480) |

## Boot flow and safety

The RK3566 boot ROM runs the first valid TPL/SPL it finds: eMMC, then SD (TF1).
Mainline rgxx3 U-Boot sets `u-boot,spl-boot-order = &sdmmc0, &sdhci`, so the SPL
loads U-Boot proper **from the SD card first**, then the eMMC. A broken U-Boot
proper on the eMMC is therefore always bypassable with a good SD card.

The brick case (per Chris Morgan) is a *valid SPL* on the eMMC that can't load
anything. Rules followed here:

* Every SPL change is tested from SD while the eMMC is still blank (the boot ROM
  then runs the SPL from SD, so a bad one costs nothing).
* Only the byte-identical U-Boot that booted from SD is written to the eMMC,
  and it's written **last**, after the root filesystem.
* Once the eMMC holds a bootloader, a new SPL is still tested from SD first:
  `spl-test-sd.sh` writes it to the TF1 test card and blanks the eMMC's
  bootloader area (a blank header can't brick: the boot ROM falls through to SD,
  or to maskrom). After it boots, `spl-write-emmc.sh` writes it to the eMMC,
  boot header last, and only if the running system was booted by that build.
* Maskrom recovery was rehearsed (`rkdeveloptool db rk356x_loader_v1.26.114.bin`,
  loader built with rkbin's `boot_merger RKBOOT/RK3568MINIALL.ini`). With a valid
  SPL on the eMMC, entering maskrom requires shorting the eMMC CLK test pad.

### FN boot (our patch)

* SPL reads FN (SARADC channel 0: ~1023 released, ~27 pressed) on RG353M/P/V only.
  If held, it tries the eMMC first, then the normal SD → eMMC order. ADC errors
  leave the normal order untouched.
* U-Boot proper boots the OS from the device the SPL loaded it from first
  (`boot_targets` = `mmc0 mmc1 …` when loaded from eMMC).
* For debugging, U-Boot adds `u-boot,spl-boot-device`, `u-boot,fn-held` and
  `u-boot,fn-adc` to Linux's `/chosen` (`/proc/device-tree/chosen/`).

| TF1 card | FN | Boots |
|---|---|---|
| none | – | eMMC |
| ROCKNIX / other card with U-Boot | no | the card |
| any | held | eMMC |

### SD cards that need a second try (patches 0002 and 0003)

With the SPL on the eMMC, a 128 GB SanDisk ROCKNIX card failed to load from TF1
(error `-95`, `EOPNOTSUPP`: the card didn't finish its power-up handshake), while
a 32 GB card worked. When the boot ROM starts from SD it wakes the card itself;
when it starts from the eMMC, the SPL is the first thing to talk to the card, and
some cards need longer than U-Boot's ~1 s the first time. The SPL now retries card
init twice, 100 ms apart, which fixed it. Capping the SPL's SD clock at 25 MHz
didn't help, but is kept (U-Boot proper and Linux run at full speed).

Extra `/chosen` records for debugging:

| Property | Meaning |
|---|---|
| `bootsource` | Where the boot ROM started the SPL from |
| `u-boot,spl-load-errors` | Each boot device that failed in SPL and its error, or `none` |
| `u-boot,spl-mmc-trace` | Card handshake per init: `cmd8=` voltage check, `rdy@N ocr=` ready after N tries, `busy` / `a41=` / `c55=` on failure |
| `u-boot,spl-sdmmc0-con` | SD clock phase registers as the boot ROM left them |

## Debian specifics

* Kernel: `linux-image-arm64` from trixie-backports (7.3.x), pinned so upgrades
  follow backports. 6.12 lacks Chris Morgan's rk817 charger fixes
  (`bded860c3110`, `1e5335d00707`, merged for 6.13).
* Boot menu: `u-boot-menu` generates `/boot/extlinux/extlinux.conf`; U-Boot sets
  `fdtfile=rockchip/rk3566-anbernic-rg353p.dtb` and fixes up model/panel.

### DKMS package `rg353-input`

Mainline v7.3.4 sources for things Debian's kernel config leaves out:

| Module | Hardware | Debian config |
|---|---|---|
| `hynitron_cstxxx` | Touchscreen (CST340) | `TOUCHSCREEN_HYNITRON_CSTXXX` not set |
| `adc-joystick` | Analog sticks | `JOYSTICK_ADC` not set |
| `industrialio-buffer-cb` | Needed by adc-joystick | `IIO_BUFFER_CB` not set |
| `iio-mux` | GPIO analog mux in front of the sticks | `IIO_MUX` not set |
| `pwm-vibra` | Rumble motor | `INPUT_PWM_VIBRA` not set |
| `panel-sitronix-st7703` | V2 panel, **patched** | Upstream VCOM/power values flicker; uses ROCKNIX's fix (VCOM `7f 7f`, POWER_EXT `26 62 f0 63`) |

DKMS rebuilds these automatically on kernel upgrades.

### KWin on OpenGL ES

On Panfrost, KWin defaults to desktop OpenGL 3.1 *core profile*, which breaks
QML effects (the mobile task switcher rendered black with
`GL_INVALID_OPERATION … no array object bound`). `KWIN_COMPOSE=O2ES` switches
KWin to OpenGL ES 3.1; copy `config/home/.config/*` into `~/.config/`.

## Quick start

```sh
./fetch-sources.sh && ./build.sh            # U-Boot
sudo ./build-debian.sh                      # debian-rg353m.img (prompts for Wi-Fi + password)
sudo dd if=debian-rg353m.img of=/dev/sdX bs=4M conv=fsync status=progress
# boot it in TF1, then on the device:
sudo bash ~/device-setup/setup.sh           # drivers + Plasma Mobile
sudo bash ~/device-setup/install-emmc.sh    # copy to eMMC (needs ~/u-boot-rockchip-fn3.bin)
```

`install-emmc.sh` checks the U-Boot file against the SHA-256 of our tested build 3
(`b93cbd11…`). A rebuild won't be byte-identical (the FIT carries timestamps): copy
`u-boot/u-boot-rockchip.bin` to `~/u-boot-rockchip-fn3.bin`, boot it from SD first,
then update `UBOOT_SHA`. The SPL update scripts keep their own list of known builds.

## Credits

Chris Morgan (macromorgan) for the rgxx3 mainline support and the brick-safety
guidance; ROCKNIX for the st7703 V2 panel fix.
