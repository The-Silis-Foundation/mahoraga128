# Mahoraga64 Userspace Overlay (`musl-1.2.5` + `BusyBox 1.36.1`)

This directory archives the **text-only** `musl-1.2.5` architecture port used to build static userspace binaries (including `BusyBox 1.36.1` `ash` + coreutils) for native `CONFIG_MMU=y` `Sv39` Linux `7.4.0-rc7-mahoraga64`.

## Contents

- `musl-arch-mahoraga64/arch/mahoraga64/` — ABI headers (`bits/`, `syscall_arch.h`, `crt_arch.h`, `pthread_arch.h`, `atomic_arch.h`, `kstat.h`, `reloc.h`; `LDBL_MANT_DIG=53`).
- `musl-arch-mahoraga64/src/{internal,setjmp,signal,thread}/mahoraga64/` — minimal assembly stubs (`syscall.s`, `setjmp.s`, `longjmp.s`, `restore.s`, `clone.s`, `__set_thread_area.s`, `__unmapself.s`, `syscall_cp.s`).
- `build_userspace.sh` — portable reproduction script driven entirely by environment variables (zero hardcoded hostnames or absolute user paths).

## Reproducing Static `musl-1.2.5` + `BusyBox 1.36.1` + `initramfs`

1. Build [`llvm-mahoraga128`](https://github.com/The-Silis-Foundation/llvm-mahoraga128) (`clang`, `lld`, `llvm-ar`, `llvm-ranlib`, `llvm-nm`, `llvm-strip`, `llvm-objcopy`).
2. Extract upstream `musl-1.2.5` and `busybox-1.36.1`, and clone [`mahoraga128-linux`](https://github.com/The-Silis-Foundation/mahoraga128-linux) (`mahoraga/main`).
3. Run:
   ```bash
   export MAHORAGA_LLVM_BIN=/path/to/llvm-mahoraga128/build/bin
   export MUSL_SRC=/path/to/musl-1.2.5
   export BUSYBOX_SRC=/path/to/busybox-1.36.1
   export LINUX_SRC=/path/to/mahoraga128-linux
   chmod +x build_userspace.sh
   ./build_userspace.sh
   ```
4. Build `libcompiler_rt.a` from LLVM `compiler-rt/lib/builtins/` for soft-FP helpers and link static `BusyBox 1.36.1` against `musl-sysroot/lib/{crt1.o,crti.o,libc.a,crtn.o}` + `libcompiler_rt.a`.
5. Stage `/etc/banner`, `/bin/busybox`, `/init`, and symlinks (`/bin/sh`, `/bin/ls`, `/bin/cat`, `/bin/ps`, `/bin/grep`, `/bin/free`, `/bin/mount`, `/bin/poweroff`, `/bin/reboot`, `/sbin/init -> /init`) into a Linux `CONFIG_INITRAMFS_SOURCE` list and rebuild `vmlinux`.

> Zero build artifacts (`.o`, `.a`, `.elf`, `.cpio`, tarballs) are committed under `sw/userspace/`.
