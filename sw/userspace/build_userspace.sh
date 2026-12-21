#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# Portable build script for static musl-1.2.5 + BusyBox 1.36.1 + initramfs on Mahoraga64.
#
# Required environment variables:
#   MAHORAGA_LLVM_BIN   Path to llvm-mahoraga128 build bin/ directory (clang, ld.lld, llvm-ar, ...)
#   MUSL_SRC            Path to extracted musl-1.2.5 source tree
#   BUSYBOX_SRC         Path to extracted busybox-1.36.1 source tree
#   LINUX_SRC           Path to mahoraga128-linux source tree (for UAPI headers)
# Optional:
#   OUT_DIR             Output workspace (default: ./build_userspace)
#   JOBS                Parallel build jobs (default: $(nproc))

set -euo pipefail

: "${MAHORAGA_LLVM_BIN:?Set MAHORAGA_LLVM_BIN to llvm-mahoraga128/build/bin}"
: "${MUSL_SRC:?Set MUSL_SRC to extracted musl-1.2.5 source directory}"
: "${BUSYBOX_SRC:?Set BUSYBOX_SRC to extracted busybox-1.36.1 source directory}"
: "${LINUX_SRC:?Set LINUX_SRC to mahoraga128-linux source directory}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OVERLAY_DIR="${SCRIPT_DIR}/musl-arch-mahoraga64"
OUT_DIR="${OUT_DIR:-${PWD}/build_userspace}"
JOBS="${JOBS:-$(nproc)}"
SYSROOT="${OUT_DIR}/musl-sysroot"
MUSL_BUILD="${OUT_DIR}/musl-build"
ROOTFS="${OUT_DIR}/bb_rootfs"

export PATH="${MAHORAGA_LLVM_BIN}:${OUT_DIR}/bin:${PATH}"

mkdir -p "${SYSROOT}/include" "${SYSROOT}/lib" "${MUSL_BUILD}" "${ROOTFS}/bin" "${ROOTFS}/etc" "${OUT_DIR}/bin"

echo "[1/4] Applying musl-arch-mahoraga64 overlay -> ${MUSL_SRC}"
cp -r "${OVERLAY_DIR}/arch/mahoraga64" "${MUSL_SRC}/arch/"
for sub in internal setjmp signal thread; do
  mkdir -p "${MUSL_SRC}/src/${sub}/mahoraga64"
  cp -r "${OVERLAY_DIR}/src/${sub}/mahoraga64/"* "${MUSL_SRC}/src/${sub}/mahoraga64/"
done

echo "[2/4] Building static musl-1.2.5 (libc.a + crt objects)"
(
  cd "${MUSL_BUILD}"
  CC="${MAHORAGA_LLVM_BIN}/clang" \
  AR="${MAHORAGA_LLVM_BIN}/llvm-ar" \
  RANLIB="${MAHORAGA_LLVM_BIN}/llvm-ranlib" \
  CFLAGS="-O2 -fno-pic -fno-pie -fno-stack-protector --target=mahoraga64-unknown-linux-musl" \
  "${MUSL_SRC}/configure" \
    --target=mahoraga64-unknown-linux-musl \
    --prefix="${SYSROOT}" \
    --disable-shared \
    --enable-static \
    ARCH=mahoraga64
  make -j"${JOBS}" lib/libc.a lib/crt1.o lib/crti.o lib/crtn.o
  cp -f lib/libc.a lib/crt1.o lib/crti.o lib/crtn.o "${SYSROOT}/lib/"
  make install-headers
)

echo "[3/4] Installing Linux UAPI headers -> ${SYSROOT}/include"
make -C "${LINUX_SRC}" ARCH=mahoraga INSTALL_HDR_PATH="${SYSROOT}" headers_install

echo "[4/4] Staging BusyBox rootfs & /init"
cat > "${ROOTFS}/init" << 'EOF'
#!/bin/sh
mount -t proc none /proc
mount -t sysfs none /sys
mount -t devtmpfs none /dev 2>/dev/null || true
cat /etc/banner
exec /bin/sh
EOF
chmod +x "${ROOTFS}/init"

echo "Done. Cross-compile BusyBox with:"
echo "  make -C ${BUSYBOX_SRC} -j${JOBS} ARCH=mahoraga64 LD=ld.lld AR=llvm-ar RANLIB=llvm-ranlib NM=llvm-nm STRIP=llvm-strip OBJCOPY=llvm-objcopy busybox"
echo "Then copy busybox into ${ROOTFS}/bin/busybox and configure CONFIG_INITRAMFS_SOURCE in mahoraga128-linux."
