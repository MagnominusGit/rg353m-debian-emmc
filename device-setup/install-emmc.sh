#!/bin/bash
# Copy the running Debian (booted from the TF1 SD card) to the RG353M's internal eMMC.
#   sudo bash ~/device-setup/install-emmc.sh
#
# Order matters for safety: the root filesystem is written first and U-Boot LAST.
# Until U-Boot is written the eMMC has no SPL, so any failure leaves the device
# booting from SD exactly as before.
set -euo pipefail

EMMC=/dev/mmcblk0
EMMC_SECTORS=61071360          # measured via Linux and rkdeveloptool rfi
UBOOT="$(dirname "$0")/../u-boot-rockchip-fn3.bin"
UBOOT_SHA=b93cbd11ba1a285587105e0f53aa9bc5478c343b97bc562f1600f64b8738085b  # build 3, tested from SD and eMMC
ROOT_START=32768               # 16 MiB, same layout as the SD card
MNT=/mnt/emmc-root

die() { echo "ABORT: $*" >&2; exit 1; }
[ "$(id -u)" = 0 ] || die "run with sudo"

echo "== Safety checks"
ROOTDISK=$(lsblk -no PKNAME "$(findmnt -no SOURCE /)")
[ "$ROOTDISK" = mmcblk1 ] || die "running system is on $ROOTDISK, expected the SD card mmcblk1"
[ "$(cat /sys/block/mmcblk0/device/type)" = MMC ] || die "mmcblk0 is not the eMMC"
[ "$(readlink -f /sys/block/mmcblk0 | grep -o 'fe310000\.mmc')" = fe310000.mmc ] || die "mmcblk0 is not on the eMMC controller fe310000"
[ "$(cat /sys/block/mmcblk0/size)" = "$EMMC_SECTORS" ] || die "mmcblk0 size is not $EMMC_SECTORS sectors"
findmnt -rno SOURCE | grep -q '^/dev/mmcblk0' && die "something on the eMMC is mounted"
[ -f "$UBOOT" ] || die "missing $UBOOT"
echo "$UBOOT_SHA  $UBOOT" | sha256sum -c --quiet || die "U-Boot file is not the tested build"
USIZE=$(stat -c%s "$UBOOT"); USECT=$(( (USIZE + 511) / 512 ))
dd if=/dev/mmcblk1 bs=512 skip=64 count=$USECT status=none | cmp -s - "$UBOOT" \
  || die "U-Boot on this SD card differs from $UBOOT (we only install what just booted)"
if [ "${1:-}" != --force ]; then
  nz=$(dd if=$EMMC bs=1M count=16 status=none | tr -d '\0' | wc -c)
  [ "$nz" = 0 ] || die "eMMC is not blank in its first 16 MiB (re-run with --force to overwrite)"
fi
echo "All checks passed."

echo "== Packages"
command -v rsync >/dev/null || apt-get install -y rsync

echo "== Partitioning $EMMC (GPT, root at sector $ROOT_START)"
wipefs -q -a $EMMC
sfdisk --quiet $EMMC <<EOF
label: gpt
start=$ROOT_START, type=linux, name=rootfs, attrs="LegacyBIOSBootable"
EOF
partx -u $EMMC 2>/dev/null || true; udevadm settle
mkfs.ext4 -q -F -L emmc-root ${EMMC}p1
NEW_UUID=$(blkid -s UUID -o value ${EMMC}p1)
OLD_UUID=$(findmnt -no UUID /)
echo "eMMC root UUID: $NEW_UUID (SD root: $OLD_UUID)"

echo "== Copying the running system (stopping the desktop to keep it quiet)"
systemctl stop sddm || true
mkdir -p $MNT
mount ${EMMC}p1 $MNT
rsync -aHAXx --numeric-ids --info=progress2 \
  --exclude='/var/cache/apt/archives/*.deb' --exclude='/var/log/journal/*' \
  / $MNT/

echo "== Pointing the eMMC copy at its own root"
sed -i "s/$OLD_UUID/$NEW_UUID/g" $MNT/etc/fstab $MNT/etc/default/u-boot
grep -q "$NEW_UUID" $MNT/etc/fstab && grep -q "$NEW_UUID" $MNT/etc/default/u-boot || die "UUID update failed"
for m in dev proc sys; do mount --bind /$m $MNT/$m; done
chroot $MNT u-boot-update
for m in sys proc dev; do umount $MNT/$m; done
grep -q "root=UUID=$NEW_UUID" $MNT/boot/extlinux/extlinux.conf || die "extlinux.conf not updated"
grep -E 'linux |append' $MNT/boot/extlinux/extlinux.conf | head -2
umount $MNT
sync

echo "== Writing U-Boot to eMMC sector 64 (last step)"
dd if="$UBOOT" of=$EMMC bs=512 seek=64 conv=fsync,notrunc status=none
if ! dd if=$EMMC bs=512 skip=64 count=$USECT status=none | cmp - "$UBOOT"; then
  # A damaged SPL on the eMMC is the brick scenario: erase it so the boot ROM
  # falls back to the SD card again.
  dd if=/dev/zero of=$EMMC bs=512 seek=64 count=$USECT conv=fsync status=none
  sync
  die "U-Boot verify failed; the eMMC U-Boot area was erased again (device still boots from SD). Do not reboot until we look at it."
fi
sync
echo "U-Boot verified on eMMC."
echo
echo "Done. Power off, remove the TF1 card, and power on to boot from the eMMC."
