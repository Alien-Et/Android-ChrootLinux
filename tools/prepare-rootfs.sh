#!/usr/bin/env bash
# 从 Ubuntu 官方下载 ubuntu-base arm64 rootfs，装好 SSH 工作区需要的包，
# 再按模块要求打包成 chroot-linux-ubuntu.tar.xz（顶层目录 rootfs-ubuntu）。
# GitHub Actions x86_64 runner 用 qemu 用户态模拟；本机 aarch64 直接 chroot。
set -euo pipefail

BASE_VERSION="${UBUNTU_BASE_VERSION:-26.04.1}"
BASE_URL="https://cdimage.ubuntu.com/ubuntu-base/releases/${BASE_VERSION}/release"
ARCHIVE="ubuntu-base-${BASE_VERSION}-base-arm64.tar.gz"
HERE="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$HERE/.rootfs-build"
STAGE="$WORK/stage"
ROOTFS="$STAGE/rootfs-ubuntu"
OUT="$HERE/chroot-linux-ubuntu.tar.xz"

if [ "$(id -u)" -eq 0 ]; then
    SUDO=()
elif command -v sudo >/dev/null 2>&1; then
    SUDO=(sudo)
else
    echo "需要 root 或 sudo" >&2
    exit 1
fi

HOST_ARCH="$(uname -m)"
case "$HOST_ARCH" in
    x86_64|amd64) USE_QEMU=1 ;;
    aarch64|arm64) USE_QEMU=0 ;;
    *) echo "不支持的宿主架构: $HOST_ARCH" >&2; exit 1 ;;
esac

"${SUDO[@]}" apt-get update
"${SUDO[@]}" apt-get install -y ca-certificates curl coreutils xz-utils tar

QEMU_HOST_BIN=""
if [ "$USE_QEMU" -eq 1 ]; then
    QEMU_PKG=""
    for cand in qemu-user-static qemu-user-binfmt qemu-user-binfmt-hwe; do
        candidate="$(apt-cache policy "$cand" 2>/dev/null | awk '/Candidate:/ {print $2; exit}')" || candidate=""
        if [ -n "$candidate" ] && [ "$candidate" != "(none)" ]; then
            QEMU_PKG="$cand"
            break
        fi
    done
    if [ -z "$QEMU_PKG" ]; then
        echo "找不到可安装的 qemu aarch64 用户态包" >&2
        exit 1
    fi
    echo "QEMU_PKG=$QEMU_PKG"
    "${SUDO[@]}" apt-get install -y "$QEMU_PKG"

    for cand in /usr/bin/qemu-aarch64-static /usr/bin/qemu-aarch64; do
        if [ -x "$cand" ]; then
            QEMU_HOST_BIN="$cand"
            break
        fi
    done
    if [ -z "$QEMU_HOST_BIN" ]; then
        QEMU_HOST_BIN="$(dpkg -L "$QEMU_PKG" 2>/dev/null | grep -E '/qemu-aarch64(-static)?$' | head -n1 || true)"
    fi
    if [ -z "$QEMU_HOST_BIN" ] || [ ! -x "$QEMU_HOST_BIN" ]; then
        echo "找不到 qemu-aarch64 可执行文件" >&2
        exit 1
    fi
    echo "QEMU_HOST_BIN=$QEMU_HOST_BIN"
fi

rm -rf "$WORK"
mkdir -p "$ROOTFS"

curl -fsSL -o "$WORK/SHA256SUMS" "$BASE_URL/SHA256SUMS"
EXPECTED="$(awk -v f="$ARCHIVE" '$2 == f {print $1}' "$WORK/SHA256SUMS" | head -n1)"
if [ -z "$EXPECTED" ]; then
    echo "SHA256SUMS 里找不到 $ARCHIVE" >&2
    exit 1
fi
curl -fsSL -o "$WORK/$ARCHIVE" "$BASE_URL/$ARCHIVE"
echo "$EXPECTED  $WORK/$ARCHIVE" | "${SUDO[@]}" sha256sum -c -

tar -xzf "$WORK/$ARCHIVE" -C "$ROOTFS"
[ -d "$ROOTFS/usr/bin" ] || { echo "rootfs 结构异常" >&2; exit 1; }
cp /etc/resolv.conf "$ROOTFS/etc/resolv.conf"

cleanup_mounts() {
    "${SUDO[@]}" umount "$ROOTFS/dev/pts" 2>/dev/null || true
    "${SUDO[@]}" umount "$ROOTFS/dev" 2>/dev/null || true
    "${SUDO[@]}" umount "$ROOTFS/sys" 2>/dev/null || true
    "${SUDO[@]}" umount "$ROOTFS/proc" 2>/dev/null || true
}
trap cleanup_mounts EXIT

"${SUDO[@]}" mount --bind /proc "$ROOTFS/proc"
"${SUDO[@]}" mount --bind /sys "$ROOTFS/sys"
"${SUDO[@]}" mount --bind /dev "$ROOTFS/dev"
"${SUDO[@]}" mount --bind /dev/pts "$ROOTFS/dev/pts"

if [ "$USE_QEMU" -eq 1 ]; then
    "${SUDO[@]}" "$QEMU_HOST_BIN" -L "$ROOTFS" /bin/bash -lc '
        set -e
        export DEBIAN_FRONTEND=noninteractive
        apt-get update
        apt-get install -y --no-install-recommends \
            openssh-server openssl python3 ca-certificates
        apt-get clean
        rm -rf /var/lib/apt/lists/*
    '
else
    "${SUDO[@]}" chroot "$ROOTFS" /bin/bash -lc '
        set -e
        export DEBIAN_FRONTEND=noninteractive
        apt-get update
        apt-get install -y --no-install-recommends \
            openssh-server openssl python3 ca-certificates
        apt-get clean
        rm -rf /var/lib/apt/lists/*
    '
fi

cleanup_mounts
trap - EXIT

tar -cJf "$OUT" -C "$STAGE" rootfs-ubuntu
rm -rf "$WORK"

echo "ROOTFS=$OUT"
sha256sum "$OUT"
