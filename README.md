# Debian + Plasma Mobile on the Anbernic RG353M's internal eMMC

Mainline U-Boot and stock Debian 13 (trixie) running from the RG353M's internal
eMMC, with the SD slot still able to boot other systems (ROCKNIX, rescue cards).

Status (2026-12-15): booting from eMMC; display, touchscreen, sticks, buttons,
rumble, Wi-Fi, audio, battery/charger and Plasma Mobile all working.

## What's in here

| Path | What it is |
|---|---|
| `fetch-sources.sh` | Fetches the exact U-Boot / rkbin / rkdeveloptool commits used and applies our patch |
| `build.sh` | Builds `u-boot/u-boot-rockchip.bin` (`anbernic-rgxx3-rk3566_defconfig`, rkbin BL31 v1.46, DDR 1560 MHz) |
| `patches/0001-rgxx3-hold-FN-to-boot-from-eMMC.patch` | U-Boot patch: hold FN at power-on to boot the eMMC even with a card in TF1 |
| `build-debian.sh` | Builds a bootable Debian arm64 SD image (debootstrap under qemu-user) with U-Boot at sector 64 |
| `device-setup/setup.sh` | On the device: kernel headers, DKMS drivers, Plasma Mobile with SDDM auto-login |
| `device-setup/rg353-input-dkms/` | DKMS package of mainline drivers Debian doesn't build (see below) |
| `device-setup/dkms-reinstall.sh` | Rebuild/reinstall the DKMS package |
| `device-setup/install-emmc.sh` | On the device (booted from SD): copy the running system to the eMMC, U-Boot last |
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
sudo bash ~/device-setup/install-emmc.sh    # copy to eMMC (needs ~/u-boot-rockchip-fn.bin)
```

`install-emmc.sh` checks the U-Boot file against the SHA-256 of our tested build;
update `UBOOT_SHA` if you rebuild.

## Credits

Chris Morgan (macromorgan) for the rgxx3 mainline support and the brick-safety
guidance; ROCKNIX for the st7703 V2 panel fix.
