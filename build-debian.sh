#!/bin/bash
# Build a Debian 13 (trixie) arm64 image for the Anbernic RG353M:
#   sector 64      : mainline U-Boot (u-boot/u-boot-rockchip.bin)
#   16 MiB onward  : one ext4 root partition (GPT, LegacyBIOSBootable)
# Kernel: trixie-backports linux-image-arm64 (7.3.x). Boot menu: u-boot-menu (extlinux).
#
# Run as root from this folder:  sudo ./build-debian.sh
# Produces debian-rg353m.img. It does NOT write to any card or device.
set -euo pipefail
cd "$(dirname "$0")"

IMG=debian-rg353m.img
IMG_SIZE=6G
SUITE=trixie
MIRROR=http://deb.debian.org/debian
HOSTNAME_NEW=rg353m
UBOOT_BIN=u-boot/u-boot-rockchip.bin
USER_NAME="${SUDO_USER:-}"
ROOT_START=32768          # sectors (16 MiB); U-Boot ends at ~20500
CACHE="$PWD/cache"        # downloaded .debs are kept here and reused on rebuilds

[ "$(id -u)" = 0 ] || { echo "Run with sudo"; exit 1; }
[ -n "$USER_NAME" ] || { echo "Run via sudo from your normal account"; exit 1; }
[ -f "$UBOOT_BIN" ] || { echo "Missing $UBOOT_BIN - run ./build.sh first"; exit 1; }
command -v debootstrap >/dev/null || { echo "Install debootstrap: apt install debootstrap"; exit 1; }
[ -e /proc/sys/fs/binfmt_misc/qemu-aarch64 ] || { echo "No arm64 binfmt (install qemu-user-binfmt)"; exit 1; }
[ -e "$IMG" ] && { echo "$IMG already exists; delete it first"; exit 1; }

PUBKEY="/home/$USER_NAME/.ssh/id_ed25519.pub"

# Ask for everything up front, so the long build runs unattended.
echo "A user '$USER_NAME' (sudo) will be created on the device."
read -rp "Wi-Fi network name (SSID) for first boot (blank to skip): " WIFI_SSID
WIFI_PSK=""
if [ -n "$WIFI_SSID" ]; then
  read -rsp "Wi-Fi password: " WIFI_PSK; echo
fi

MNT=$(mktemp -d)
LOOP=""
cleanup() {
  set +e
  for m in var/cache/apt/archives dev/pts dev proc sys; do mountpoint -q "$MNT/$m" && umount "$MNT/$m"; done
  mountpoint -q "$MNT" && umount "$MNT"
  [ -n "$LOOP" ] && losetup -d "$LOOP"
  rmdir "$MNT" 2>/dev/null
}
trap cleanup EXIT

echo "== Creating $IMG ($IMG_SIZE)"
truncate -s "$IMG_SIZE" "$IMG"
sfdisk --quiet "$IMG" <<EOF
label: gpt
start=$ROOT_START, type=linux, name=rootfs, attrs="LegacyBIOSBootable"
EOF
LOOP=$(losetup --find --show --partscan "$IMG")
mkfs.ext4 -q -L rootfs "${LOOP}p1"
ROOT_UUID=$(blkid -s UUID -o value "${LOOP}p1")
mount "${LOOP}p1" "$MNT"

echo "== debootstrap $SUITE arm64 (takes a while under emulation)"
mkdir -p "$CACHE/debootstrap" "$CACHE/apt/partial"
debootstrap --cache-dir="$CACHE/debootstrap" --arch=arm64 --components=main,contrib,non-free-firmware \
  --include=ca-certificates,locales,systemd-sysv,dbus \
  "$SUITE" "$MNT" "$MIRROR"

for m in dev dev/pts proc sys; do mount --bind "/$m" "$MNT/$m"; done
mount --bind "$CACHE/apt" "$MNT/var/cache/apt/archives"
cp /etc/resolv.conf "$MNT/etc/resolv.conf"
# Don't start services inside the chroot.
printf '#!/bin/sh\nexit 101\n' > "$MNT/usr/sbin/policy-rc.d"; chmod +x "$MNT/usr/sbin/policy-rc.d"
# Keep our pre-written config files (e.g. /etc/default/u-boot) without prompting.
printf 'Dpkg::Options { "--force-confdef"; "--force-confold"; };\n' > "$MNT/etc/apt/apt.conf.d/99build-keep-conf"

cat > "$MNT/etc/apt/sources.list" <<EOF
deb $MIRROR $SUITE main contrib non-free-firmware
deb $MIRROR $SUITE-updates main contrib non-free-firmware
deb http://security.debian.org/debian-security $SUITE-security main contrib non-free-firmware
deb $MIRROR $SUITE-backports main contrib non-free-firmware
EOF
# Keep the kernel (and its firmware) following backports on future upgrades.
cat > "$MNT/etc/apt/preferences.d/kernel-backports" <<EOF
Package: linux-image-arm64 linux-image-*-arm64 linux-base-*-arm64 linux-binary-*-arm64 linux-modules-*-arm64 linux-headers-arm64 linux-headers-*-arm64 linux-headers-*-common linux-kbuild-*
Pin: release n=$SUITE-backports
Pin-Priority: 600
EOF

echo "$HOSTNAME_NEW" > "$MNT/etc/hostname"
printf '127.0.0.1\tlocalhost\n127.0.1.1\t%s\n' "$HOSTNAME_NEW" > "$MNT/etc/hosts"
echo "UUID=$ROOT_UUID / ext4 defaults,noatime 0 1" > "$MNT/etc/fstab"

# Kernel command line for u-boot-menu (it writes /boot/extlinux/extlinux.conf).
cat > "$MNT/etc/default/u-boot" <<EOF
U_BOOT_ROOT="root=UUID=$ROOT_UUID"
U_BOOT_PARAMETERS="rootwait console=ttyS2,1500000 console=tty1"
U_BOOT_TIMEOUT="30"
EOF

echo "== Installing packages and the backports kernel"
chroot "$MNT" /bin/bash -e <<'EOF'
export DEBIAN_FRONTEND=noninteractive
sed -i 's/^# *en_US.UTF-8/en_US.UTF-8/' /etc/locale.gen && locale-gen
apt-get update
apt-get install -y u-boot-menu initramfs-tools
apt-get install -y -t trixie-backports linux-image-arm64
apt-get install -y firmware-realtek network-manager openssh-server sudo \
  cloud-guest-utils e2fsprogs bash-completion less nano wget curl \
  systemd-timesyncd bluez alsa-utils
u-boot-update
EOF

echo "== User, SSH key, Wi-Fi"
chroot "$MNT" useradd -m -s /bin/bash -G sudo,video,audio,input,plugdev,netdev "$USER_NAME"
echo "Set the password for '$USER_NAME' on the device:"
until chroot "$MNT" passwd "$USER_NAME"; do echo "Try again"; done
if [ -f "$PUBKEY" ]; then
  install -d -m 700 -o 1000 -g 1000 "$MNT/home/$USER_NAME/.ssh"
  install -m 600 -o 1000 -g 1000 "$PUBKEY" "$MNT/home/$USER_NAME/.ssh/authorized_keys"
  chroot "$MNT" chown -R "$USER_NAME:$USER_NAME" "/home/$USER_NAME/.ssh"
fi
if [ -n "$WIFI_SSID" ]; then
  f="$MNT/etc/NetworkManager/system-connections/wifi.nmconnection"
  cat > "$f" <<EOF
[connection]
id=$WIFI_SSID
type=wifi
autoconnect=true

[wifi]
ssid=$WIFI_SSID
mode=infrastructure

[wifi-security]
key-mgmt=wpa-psk
psk=$WIFI_PSK

[ipv4]
method=auto

[ipv6]
method=auto
EOF
  chmod 600 "$f"
fi

# First boot: move the backup GPT to the real end of the card/eMMC and grow root.
cat > "$MNT/usr/local/sbin/grow-rootfs" <<'EOF'
#!/bin/sh
set -e
part=$(findmnt -no SOURCE /)
disk=/dev/$(lsblk -no PKNAME "$part")
# growpart rewrites the GPT itself (backup header included) and works on a
# mounted disk; a bare "sfdisk --relocate" refuses because the disk is in use.
growpart "$disk" 1 || true
resize2fs "$part"
systemctl disable grow-rootfs.service
EOF
chmod +x "$MNT/usr/local/sbin/grow-rootfs"
cat > "$MNT/etc/systemd/system/grow-rootfs.service" <<'EOF'
[Unit]
Description=Grow root filesystem to fill the disk (first boot)
After=local-fs.target

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/grow-rootfs

[Install]
WantedBy=multi-user.target
EOF
chroot "$MNT" systemctl enable grow-rootfs.service ssh NetworkManager

umount "$MNT/var/cache/apt/archives"
rm -f "$MNT/usr/sbin/policy-rc.d" "$MNT/etc/apt/apt.conf.d/99build-keep-conf"
: > "$MNT/etc/resolv.conf"

echo "== Checking boot files"
ls -l "$MNT"/boot/vmlinuz-* "$MNT"/boot/initrd.img-*
ls -l "$MNT"/usr/lib/linux-image-*/rockchip/rk3566-anbernic-rg353p.dtb
echo "--- extlinux.conf:"; cat "$MNT/boot/extlinux/extlinux.conf"

cleanup; trap - EXIT; LOOP=""

echo "== Writing U-Boot at sector 64 of the image"
dd if="$UBOOT_BIN" of="$IMG" bs=512 seek=64 conv=notrunc status=none
chown "$USER_NAME:" "$IMG"
sync
echo "Done: $IMG"
