#!/usr/bin/env bash
# 从源码包重新编译带 NVMe 支持的 U-Boot，并重新打包 FIT（外部数据格式）
#
# 依赖：gcc-aarch64-linux-gnu(或本机 aarch64 gcc)、make、bison、flex、dtc、
#       u-boot-tools（mkimage/dumpimage）
#
# 产物：本目录下 u-boot-nvme-ext-new.itb
set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
SRC_TAR="$HERE/uboot-2022.07-station-p1-src.tar.xz"
FIT_REF="$HERE/u-boot-nvme-ext.itb"
ITS="$HERE/uboot-nvme.its"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

[ -f "$SRC_TAR" ] || { echo "缺少 $SRC_TAR"; exit 1; }
[ -f "$FIT_REF" ] || { echo "缺少 $FIT_REF（用来提取 BL31 段和 u-boot.dtb）"; exit 1; }

CROSS=${CROSS_COMPILE:-}
if [ -z "$CROSS" ] && [ "$(uname -m)" != "aarch64" ]; then
	CROSS=aarch64-linux-gnu-
fi

echo "==> 解压源码"
mkdir -p "$WORK/src"
tar -C "$WORK/src" -xf "$SRC_TAR"

echo "==> 配置并编译 u-boot-nodtb.bin"
make -C "$WORK/src" O="$WORK/build" roc-pc-rk3399_defconfig >/dev/null
cat "$HERE/uboot-nvme.config" >> "$WORK/build/.config"
make -C "$WORK/src" O="$WORK/build" olddefconfig >/dev/null
make -C "$WORK/src" O="$WORK/build" CROSS_COMPILE="$CROSS" \
	u-boot-nodtb.bin -j"$(nproc)"

echo "==> 提取原 FIT 里的 BL31 段与 u-boot.dtb"
cd "$WORK"
for p in 1 2 3 4; do
	dumpimage -T flat_dt -p "$p" -o "part$p.bin" "$FIT_REF" >/dev/null
done
cp "$WORK/build/u-boot-nodtb.bin" uboot-new.bin
cp "$ITS" uboot-nvme.its

echo "==> 打包 FIT（-E 外部数据，必须）"
mkimage -E -f uboot-nvme.its u-boot-nvme-ext.itb >/dev/null
cp u-boot-nvme-ext.itb "$HERE/u-boot-nvme-ext-new.itb"

echo
echo "完成：$HERE/u-boot-nvme-ext-new.itb"
echo "写入设备：dd if=u-boot-nvme-ext-new.itb of=/dev/mmcblk1 bs=512 seek=16384 conv=fsync"
