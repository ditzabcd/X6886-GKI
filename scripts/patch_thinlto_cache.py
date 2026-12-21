#!/usr/bin/env python3
"""Tambahkan --thinlto-cache-dir ke link ThinLTO.

Cache link ThinLTO disimpan di $(abs_objtree)/.thinlto-cache, yaitu di dalam
OUT_DIR yang dipersist oleh kleaf --cache_dir (cache `kleaf-cache`). Dengan
begitu perubahan satu file tidak perlu mengulang optimasi ThinLTO seluruh
modul; hanya modul yang berubah yang di-optimasi ulang.

Idempotent. Dipanggil build.sh hanya saat LTO=thin.
"""
import pathlib
import sys

MARKER = "--thinlto-cache-dir=$(abs_objtree)/.thinlto-cache"


def main():
    if len(sys.argv) != 2:
        sys.exit("usage: patch_thinlto_cache.py <kernel-src>")
    p = pathlib.Path(sys.argv[1]) / "common" / "Makefile"
    if not p.is_file():
        sys.exit(f"FATAL: {p} tidak ada")
    s = p.read_text()
    if MARKER in s:
        print("[=] ThinLTO cache-dir sudah ada di common/Makefile")
        return
    old = "CC_FLAGS_LTO\t:= -flto=thin -fsplit-lto-unit\n"
    if s.count(old) != 1:
        sys.exit(f"FATAL: blok CONFIG_LTO_CLANG_THIN tidak ditemukan ({s.count(old)}x)")
    s = s.replace(old, old + "KBUILD_LDFLAGS += " + MARKER + "\n", 1)
    p.write_text(s)
    print("[+] common/Makefile: KBUILD_LDFLAGS += " + MARKER)


if __name__ == "__main__":
    main()
