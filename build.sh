#!/bin/sh
# Build the RB493G images: a small initramfs to boot over TFTP and the
# sysupgrade image to install from it.
#
#   ./build.sh [work directory]
#
# Needs the usual OpenWrt build dependencies, see
# https://openwrt.org/docs/guide-developer/toolchain/install-buildsystem
set -e

TAG=v25.12.7
REV=r33554
TOP=$(cd "$(dirname "$0")" && pwd)
WORK=${1:-$TOP/work}
JOBS=${JOBS:-$(nproc)}
OUT=$TOP/images

# some tools refuse to configure as root otherwise (containers)
[ "$(id -u)" != 0 ] || export FORCE_UNSAFE_CONFIGURE=1

if [ ! -d "$WORK/.git" ]; then
	git clone --depth 1 -b $TAG https://github.com/openwrt/openwrt "$WORK"
	cd "$WORK"
	git switch -c rb493g
	git -c user.name=rb493g -c user.email=rb493g@localhost am "$TOP"/patches/*.patch
	echo "$REV+$(ls "$TOP"/patches/*.patch | wc -l)-$(git rev-parse --short=10 $TAG^{commit})" > version
	./scripts/feeds update -a
	./scripts/feeds install -a
fi
cd "$WORK"

build() {
	cat "$TOP/config/common.config" "$TOP/config/$1.config" > .config
	make defconfig
	make download -j8
	rm -rf bin/targets
	make -j"$JOBS" || make -j1 V=s
}

# OpenWrt only warns about and drops an image that is too large
image() {
	if [ ! -s "$(echo bin/targets/ath79/mikrotik/*"$1")" ]; then
		echo "no $1, was it too large?" >&2
		exit 1
	fi
	cp bin/targets/ath79/mikrotik/*"$1" "$OUT/"
}

rm -rf "$OUT"
mkdir -p "$OUT/packages"

build initramfs
image -initramfs-kernel.bin

build sysupgrade
image -squashfs-sysupgrade.bin
cp bin/targets/ath79/mikrotik/*.manifest "$OUT/"
# kernel modules that are not in the image, they only fit this kernel
for p in bin/targets/ath79/mikrotik/packages/kmod-*.apk; do
	n=$(basename "$p"); n=${n%%-6.*}
	grep -q "^$n - " "$OUT"/*.manifest || cp "$p" "$OUT/packages/"
done

cd "$OUT"
sha256sum *.bin packages/*.apk > sha256sums
ls -l
