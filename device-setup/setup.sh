#!/bin/bash
# RG353M Debian setup, run ON THE DEVICE as root:
#   sudo bash ~/device-setup/setup.sh
# 1. DKMS package with touchscreen (hynitron cst340) + analog stick (adc-joystick) drivers
# 2. Plasma Mobile with SDDM auto-login
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
USER_NAME="${SUDO_USER:?run this with sudo from your user account}"
DKMS_NAME=rg353-input
DKMS_VER=7.3.4
export DEBIAN_FRONTEND=noninteractive

[ "$(id -u)" = 0 ] || { echo "Run with sudo"; exit 1; }

echo "== Kernel headers should follow the backports kernel too"
cat > /etc/apt/preferences.d/kernel-backports <<'EOF'
Package: linux-image-arm64 linux-image-*-arm64 linux-base-*-arm64 linux-binary-*-arm64 linux-modules-*-arm64 linux-headers-arm64 linux-headers-*-arm64 linux-headers-*-common linux-kbuild-*
Pin: release n=trixie-backports
Pin-Priority: 600
EOF
apt-get update

echo "== Installing headers + DKMS"
apt-get install -y -t trixie-backports linux-headers-arm64
apt-get install -y dkms evtest

echo "== Installing $DKMS_NAME/$DKMS_VER"
if dkms status -m "$DKMS_NAME" -v "$DKMS_VER" | grep -q .; then
  dkms remove -m "$DKMS_NAME" -v "$DKMS_VER" --all || true
fi
rm -rf "/usr/src/$DKMS_NAME-$DKMS_VER"
cp -r "$HERE/rg353-input-dkms" "/usr/src/$DKMS_NAME-$DKMS_VER"
dkms install -m "$DKMS_NAME" -v "$DKMS_VER"
dkms status -m "$DKMS_NAME"

echo "== Loading drivers"
modprobe hynitron_cstxxx
modprobe adc_joystick
sleep 2
grep -E '^N: Name' /proc/bus/input/devices

echo "== Installing Plasma Mobile (this is the long part)"
apt-get install -y plasma-mobile sddm sddm-theme-breeze pipewire-audio \
  plasma-discover qmlkonsole angelfish xwayland

SESSION=$(ls /usr/share/wayland-sessions/ | grep -i mobile | head -1 | sed 's/\.desktop$//')
[ -n "$SESSION" ] || { echo "No Plasma Mobile wayland session found!"; ls /usr/share/wayland-sessions/; exit 1; }
echo "Plasma Mobile session: $SESSION"

mkdir -p /etc/sddm.conf.d
cat > /etc/sddm.conf.d/10-rg353m-autologin.conf <<EOF
[Autologin]
User=$USER_NAME
Session=$SESSION
Relogin=true

[Theme]
Current=breeze
EOF
usermod -aG input,video,render "$USER_NAME" 2>/dev/null || true
systemctl set-default graphical.target
systemctl enable sddm

echo
echo "Done. Reboot to start Plasma Mobile:  sudo reboot"
