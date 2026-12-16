#!/bin/bash
# Step 1 of a safe SPL update, run ON THE DEVICE as root:
#   sudo bash ~/device-setup/spl-test-sd.sh [new-u-boot.bin]
#
# Lets a new U-Boot (SPL included) be tested from the SD card even though
# the eMMC already holds a bootloader:
#   1. writes the new U-Boot to the Debian test card in TF1
#   2. blanks the eMMC's bootloader area (sectors 64-16383), so the
#      BootROM skips the eMMC and starts the SPL from the TF1 card
# A blank eMMC header cannot brick the device: the BootROM falls through
# to the SD card, and with no card it waits in maskrom.
# Afterwards reboot, check it booted, then run spl-write-emmc.sh.
set -euo pipefail

HOME_DIR=$(getent passwd "${SUDO_USER:?run with sudo from your user account}" | cut -d: -f6)
NEW="${1:-$HOME_DIR/u-boot-rockchip-fn3.bin}"
# Known builds: sha256 -> file name
declare -A KNOWN=(
  [beab68482f929c59f9a2c896ad97c5779c341aeef602e8a36b4ccf219a8e9c40]=u-boot-rockchip-fn.bin
  [3add549ef8873c473da51571ddcd0ad67b9da751c34539792b62e495c1a0b65d]=u-boot-rockchip-fn2.bin
  [b93cbd11ba1a285587105e0f53aa9bc5478c343b97bc562f1600f64b8738085b]=u-boot-rockchip-fn3.bin
)
TEST_CARD_BYTES=32010928128
EMMC_SECTORS=61071360

die() { echo "ABORT: $*" >&2; exit 1; }
[ "$(id -u)" = 0 ] || die "run with sudo"

# Find devices by controller address, not by mmcblkN name.
blk_on() { for d in /sys/block/mmcblk[0-9]; do if readlink -f "$d" | grep -q "/$1.mmc/"; then basename "$d"; fi; done; }
EMMC=$(blk_on fe310000); SD=$(blk_on fe2b0000)
[ -n "$EMMC" ] && [ "$(cat /sys/block/$EMMC/device/type)" = MMC ] || die "eMMC not found"
[ "$(cat /sys/block/$EMMC/size)" = "$EMMC_SECTORS" ] || die "eMMC size unexpected"
[ -n "$SD" ] || die "no card in TF1"
[ "$(lsblk -dnbo SIZE /dev/$SD)" = "$TEST_CARD_BYTES" ] && [ "$(lsblk -no LABEL /dev/${SD}p1)" = rootfs ] \
  || die "the card in TF1 is not the 32 GB Debian test card"
[ -f "$NEW" ] && [ -n "${KNOWN[$(sha256sum < "$NEW" | cut -c1-64)]:-}" ] || die "$NEW is not a known build"

# What is on the eMMC now? It must be a known build we hold a copy of.
ON_EMMC=""
for sha in "${!KNOWN[@]}"; do
  f="$HOME_DIR/${KNOWN[$sha]}"
  [ -f "$f" ] && [ "$(sha256sum < "$f" | cut -c1-64)" = "$sha" ] || continue
  len=$(stat -c%s "$f")
  if dd if=/dev/$EMMC bs=512 skip=64 count=$(( (len+511)/512 )) status=none | head -c "$len" | cmp -s - "$f"; then
    ON_EMMC="$f"; break
  fi
done
if [ -n "$ON_EMMC" ]; then
  echo "eMMC holds $(basename "$ON_EMMC") (rollback copy verified)."
  echo "Rollback later with: sudo bash ~/device-setup/spl-write-emmc.sh $ON_EMMC"
elif [ "$(dd if=/dev/$EMMC bs=512 skip=64 count=16320 status=none | tr -d '\0' | wc -c)" = 0 ]; then
  echo "eMMC bootloader area is already blank."
else
  die "eMMC bootloader area holds something unexpected"
fi

echo "== Writing $(basename "$NEW") to the TF1 test card (/dev/$SD)"
LEN=$(stat -c%s "$NEW")
dd if="$NEW" of=/dev/$SD bs=512 seek=64 conv=fsync,notrunc status=none
dd if=/dev/$SD bs=512 skip=64 count=$(( (LEN+511)/512 )) status=none | head -c "$LEN" | cmp - "$NEW" \
  || die "verify on the TF1 card failed"

echo "== Blanking the eMMC bootloader area (/dev/$EMMC sectors 64-16383)"
dd if=/dev/zero of=/dev/$EMMC bs=512 seek=64 count=16320 conv=fsync status=none
[ "$(dd if=/dev/$EMMC bs=512 skip=64 count=16320 status=none | tr -d '\0' | wc -c)" = 0 ] || die "blanking did not verify"
sync

cat <<EOF

Done. Now reboot with the test card still in TF1 (no FN):
  sudo reboot
The BootROM will start the NEW SPL from the card. If the screen stays black
for over 2 minutes, see "If it does not boot" in the instructions.
EOF
