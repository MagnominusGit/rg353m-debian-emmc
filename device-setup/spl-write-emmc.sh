#!/bin/bash
# Step 2 of a safe SPL update (or a rollback), run ON THE DEVICE as root:
#   sudo bash ~/device-setup/spl-write-emmc.sh ~/u-boot-rockchip-fn3.bin
#
# Writes a known U-Boot build to the eMMC. Everything after the first
# sector goes first; the boot header (sector 64) is written last, so the
# eMMC never holds a valid header in front of a half-written bootloader.
# A build that has not yet run on this device is only written once the
# running system was booted by it from the TF1 card (see spl-test-sd.sh).
set -euo pipefail

FILE="${1:?usage: spl-write-emmc.sh <u-boot-rockchip-*.bin>}"
EMMC_SECTORS=61071360
CH=/proc/device-tree/chosen

die() { echo "ABORT: $*" >&2; exit 1; }
[ "$(id -u)" = 0 ] || die "run with sudo"
booted_from_sd_with() {   # $1 = /chosen property only that build sets
  [ -f "$CH/$1" ] && [ "$(tr -d '\0' < $CH/bootsource 2>/dev/null)" = /mmc@fe2b0000 ]
}

case "$(sha256sum < "$FILE" | cut -c1-64)" in
  beab68482f929c59f9a2c896ad97c5779c341aeef602e8a36b4ccf219a8e9c40)
    echo "fn build: already proven on the eMMC." ;;
  3add549ef8873c473da51571ddcd0ad67b9da751c34539792b62e495c1a0b65d)
    echo "fn2 build: already proven on the eMMC." ;;
  b93cbd11ba1a285587105e0f53aa9bc5478c343b97bc562f1600f64b8738085b)
    booted_from_sd_with u-boot,spl-mmc-trace \
      || die "fn3 has not booted from SD on this device yet: run spl-test-sd.sh and reboot first"
    echo "fn3 build has booted from SD on this device: OK to install." ;;
  *) die "$FILE is not a known build" ;;
esac

blk_on() { for d in /sys/block/mmcblk[0-9]; do if readlink -f "$d" | grep -q "/$1.mmc/"; then basename "$d"; fi; done; }
EMMC=$(blk_on fe310000)
[ -n "$EMMC" ] && [ "$(cat /sys/block/$EMMC/device/type)" = MMC ] && [ "$(cat /sys/block/$EMMC/size)" = "$EMMC_SECTORS" ] \
  || die "eMMC not found"
[ "$(cat /sys/block/$EMMC/${EMMC}p1/start)" = 32768 ] || die "eMMC root partition does not start at sector 32768"
LEN=$(stat -c%s "$FILE")
[ "$LEN" -le $(( (32768-64)*512 )) ] || die "image too large"

echo "== Writing sectors 65+ to /dev/$EMMC"
dd if="$FILE" of=/dev/$EMMC bs=512 skip=1 seek=65 conv=fsync,notrunc status=none
echo "== Writing the boot header (sector 64) last"
dd if="$FILE" of=/dev/$EMMC bs=512 count=1 seek=64 conv=fsync,notrunc status=none
sync
if dd if=/dev/$EMMC bs=512 skip=64 count=$(( (LEN+511)/512 )) status=none | head -c "$LEN" | cmp -s - "$FILE"; then
  echo "U-Boot verified on eMMC."
else
  dd if=/dev/zero of=/dev/$EMMC bs=512 seek=64 count=1 conv=fsync status=none
  die "verify failed: boot header zeroed again, so the device boots from SD"
fi
