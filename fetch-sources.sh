#!/bin/bash
# Fetch the exact upstream sources this project was built and tested with,
# and apply our U-Boot patch. Run once before ./build.sh.
set -euo pipefail
cd "$(dirname "$0")"

UBOOT_TAG=v2026.10                                     # 5508406582f6f7120dce0c4b3059819a41788db2
RKBIN_COMMIT=3e288fe814e059dd06833495f845cab04ac20a5c   # BL31 v1.46, DDR 1560MHz v1.26
RKDEVTOOL_COMMIT=304f073752fd25c854e1bcf05d8e7f925b1f4e14

fetch_commit() {  # repo dir commit
  mkdir -p "$2" && git -C "$2" init -q && git -C "$2" remote add origin "$1" 2>/dev/null || true
  git -C "$2" fetch -q --depth 1 origin "$3" && git -C "$2" checkout -q FETCH_HEAD
}

[ -d u-boot ] || {
  git clone -q --depth 1 --branch "$UBOOT_TAG" https://github.com/u-boot/u-boot.git u-boot
  git -C u-boot apply ../patches/0001-rgxx3-hold-FN-to-boot-from-eMMC.patch
}
[ -d rkbin ] || fetch_commit https://github.com/rockchip-linux/rkbin.git rkbin "$RKBIN_COMMIT"
[ -d rkdeveloptool ] || fetch_commit https://github.com/rockchip-linux/rkdeveloptool.git rkdeveloptool "$RKDEVTOOL_COMMIT"
echo "Sources ready. Next: ./build.sh"
