#!/bin/bash
# Rebuild and reinstall the rg353-input DKMS package from ~/device-setup.
#   sudo bash ~/device-setup/dkms-reinstall.sh
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
NAME=rg353-input
VER=$(sed -n 's/^PACKAGE_VERSION="\(.*\)"/\1/p' "$HERE/rg353-input-dkms/dkms.conf")
[ "$(id -u)" = 0 ] || { echo "Run with sudo"; exit 1; }

for v in $(dkms status -m "$NAME" 2>/dev/null | sed -n "s|^$NAME/\([^,:]*\).*|\1|p" | sort -u); do
  dkms remove -m "$NAME" -v "$v" --all || true
done
rm -rf "/usr/src/$NAME-$VER"
cp -r "$HERE/rg353-input-dkms" "/usr/src/$NAME-$VER"
dkms install -m "$NAME" -v "$VER"

for m in hynitron_cstxxx iio_mux adc_joystick pwm_vibra; do modprobe -r "$m" 2>/dev/null || true; done
modprobe mux_gpio
for m in iio_mux adc_joystick hynitron_cstxxx pwm_vibra; do modprobe "$m"; done
sleep 2
dkms status -m "$NAME"
grep -E '^N: Name' /proc/bus/input/devices
echo "Panel driver that will load at next boot: $(modinfo -n panel_sitronix_st7703)"
