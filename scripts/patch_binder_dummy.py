#!/usr/bin/env python3
"""Tambahkan dukungan CONFIG_ANDROID_BINDER_IPC_RUST_DUMMY ke source ACK.

Manifest branch `common-android16-6.12-2025-12` belum memuat dummy rust_binder
(tag android16-6.12-2025-12_r1 sudah). Saat LTO thin + DEBUG_INFO_BTF=y,
CONFIG_RUST mati -> rust_binder.ko asli tidak dibangun, tetapi target build
GKI tetap mencari drivers/android/binder/rust_binder.ko. Dummy module kosong
resmi Android (dari tag _r1) mengisi file itu; C binder tetap dipakai.

Idempotent. Dipanggil build.sh hanya saat LTO=thin.
"""
import pathlib
import sys

DUMMY_C = """// SPDX-License-Identifier: GPL-2.0

#include <linux/module.h>
#include <linux/init.h>

static int __init rbd_init(void)
{
\tpr_warn("Using Rust Binder dummy module");
\treturn 0;
}

module_init(rbd_init);
MODULE_DESCRIPTION("Dummy Rust Binder module");
MODULE_LICENSE("GPL");
MODULE_AUTHOR("Alice Ryhl <aliceryhl@google.com>");
"""

KCONFIG_BLOCK = """
config ANDROID_BINDER_IPC_RUST_DUMMY
\ttristate "Empty module called rust_binder.ko"
\tdepends on ANDROID_BINDER_IPC && !ANDROID_BINDER_IPC_RUST
\thelp
\t  This creates an empty module of the same name as the Rust Binder
\t  module. This option can be used to trick the build system into
\t  thinking that Rust Binder was successfully built in cases where Rust
\t  support is unavailable.
"""

MAKEFILE_BLOCK = """
obj-$(CONFIG_ANDROID_BINDER_IPC_RUST_DUMMY) += rust_binder.o
rust_binder-$(CONFIG_ANDROID_BINDER_IPC_RUST_DUMMY) := dummy.o
"""

def main():
    if len(sys.argv) != 2:
        sys.exit("usage: patch_binder_dummy.py <kernel-src>")
    root = pathlib.Path(sys.argv[1]) / "common" / "drivers" / "android" / "binder"
    if not root.is_dir():
        sys.exit(f"FATAL: direktori binder tidak ada: {root}")

    kconfig = root / "Kconfig"
    s = kconfig.read_text()
    if "ANDROID_BINDER_IPC_RUST_DUMMY" not in s:
        kconfig.write_text(s.rstrip("\n") + "\n" + KCONFIG_BLOCK)
        print("[+] binder/Kconfig: tambah ANDROID_BINDER_IPC_RUST_DUMMY")
    else:
        print("[=] binder/Kconfig sudah punya ANDROID_BINDER_IPC_RUST_DUMMY")

    makefile = root / "Makefile"
    s = makefile.read_text()
    if "ANDROID_BINDER_IPC_RUST_DUMMY" not in s:
        makefile.write_text(s.rstrip("\n") + "\n" + MAKEFILE_BLOCK)
        print("[+] binder/Makefile: tambah rule dummy rust_binder.ko")
    else:
        print("[=] binder/Makefile sudah punya rule dummy")

    dummy = root / "dummy.c"
    if not dummy.exists():
        dummy.write_text(DUMMY_C)
        print("[+] binder/dummy.c: ditulis")
    else:
        print("[=] binder/dummy.c sudah ada")

if __name__ == "__main__":
    main()
