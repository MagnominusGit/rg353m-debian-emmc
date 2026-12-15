#!/bin/bash
# Build mainline U-Boot for Anbernic RGxx3 (RG353M) -> u-boot/u-boot-rockchip.bin
set -euo pipefail
cd "$(dirname "$0")"

# Use the system Python (has pyelftools from apt), not Anaconda's.
export PATH=/usr/bin:/bin:$PATH
export CROSS_COMPILE=aarch64-linux-gnu-
export BL31="$PWD/rkbin/bin/rk35/rk3568_bl31_v1.46.elf"
export ROCKCHIP_TPL="$PWD/rkbin/bin/rk35/rk3568_ddr_1560MHz_v1.26.bin"  # same DDR blob ROCKNIX ships for RK3566

cd u-boot
make anbernic-rgxx3-rk3566_defconfig
make -j"$(nproc)"
ls -l u-boot-rockchip.bin
sha256sum u-boot-rockchip.bin
