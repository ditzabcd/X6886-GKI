#!/usr/bin/env python3
"""Set default VM dirty ratios & compaction proactiveness untuk X6886-GKI.

Target list extreme lightweight (disetujui pengguna 20 Des 2026):
- vm.dirty_background_ratio = 5   (upstream default 10)
- vm.dirty_ratio = 15             (upstream default 20)
- vm.compaction_proactiveness = 0 (upstream default 20)
- vm.swappiness = 45                (upstream default 60; target extreme lightweight)

Tidak ada opsi Kconfig untuk ketiganya, jadi default di source kernel dipatch
sebelum compile. Script idempotent: source cache CI bisa sudah berisi nilai
target dari build sebelumnya.

Mode:
  patch_vm_defaults.py <kernel-src>                 # patch source (sebelum build)
  patch_vm_defaults.py --verify <Image> <System.map> # verifikasi nilai di Image
"""
import pathlib
import re
import struct
import sys

TARGETS = [
    ("mm/page-writeback.c",
     r"(static int dirty_background_ratio = )(\d+)(;)",
     "dirty_background_ratio", {10, 5}, 5),
    ("mm/page-writeback.c",
     r"(static int vm_dirty_ratio = )(\d+)(;)",
     "vm_dirty_ratio", {20, 15}, 15),
    ("mm/compaction.c",
     r"(static unsigned int __read_mostly sysctl_compaction_proactiveness)(?:\s*=\s*(\d+))?\s*;",
     "sysctl_compaction_proactiveness", {None, 20, 0}, 0),
    ("mm/vmscan.c",
     r"(int vm_swappiness = )(\d+)(;)",
     "vm_swappiness", {60, 45}, 45),
]


def patch_source(src_root: pathlib.Path) -> None:
    common = src_root / "common"
    if not common.is_dir():
        sys.exit(f"FATAL: {common} bukan direktori source kernel")
    for rel, pattern, name, allowed, want in TARGETS:
        p = common / rel
        if not p.is_file():
            sys.exit(f"FATAL: source tidak ada: {p}")
        s = p.read_text()
        matches = list(re.finditer(pattern, s))
        if len(matches) != 1:
            sys.exit(f"FATAL: {rel}: pola {name} cocok {len(matches)}x (harap 1)")
        raw = matches[0].group(2)
        cur = int(raw) if raw is not None else None
        if cur not in allowed:
            accepted = ", ".join(sorted(str(value) for value in allowed))
            sys.exit(f"FATAL: {rel}: {name} nilai tak dikenal {cur} (bukan {accepted})")
        if cur == want:
            state = "implicit zero" if cur is None else str(cur)
            print(f"[vm-defaults] {name} sudah {want} ({rel}; {state})")
            continue
        if name == "sysctl_compaction_proactiveness":
            replacement = matches[0].group(1) + f" = {want};"
        else:
            replacement = matches[0].group(1) + str(want) + matches[0].group(3)
        s = s[:matches[0].start()] + replacement + s[matches[0].end():]
        p.write_text(s)
        print(f"[vm-defaults] {name}: {cur if cur is not None else 'implicit zero'} -> {want} ({rel})")


def verify_image(img_p: pathlib.Path, map_p: pathlib.Path) -> None:
    syms = {}
    for line in map_p.read_text().splitlines():
        parts = line.split()
        if len(parts) == 3:
            syms[parts[2]] = int(parts[0], 16)
    for need in ["_text"] + [t[2] for t in TARGETS]:
        if need not in syms:
            sys.exit(f"FATAL: symbol {need} tidak ada di {map_p}")
    img = img_p.read_bytes()
    base = syms["_text"]
    bss_start = syms.get("__bss_start")
    bss_stop = syms.get("__bss_stop")
    for _rel, _pat, name, _allowed, want in TARGETS:
        addr = syms[name]
        if bss_start is not None and bss_stop is not None and bss_start <= addr < bss_stop:
            cur = 0  # ELF BSS is zero-initialized by the kernel image loader.
            print(f"[vm-defaults] verify {name} @ BSS {addr:#x} = {cur} (target {want})")
            if cur != want:
                sys.exit(f"FATAL: {name} di BSS = 0, bukan {want}")
            continue
        off = addr - base
        if off < 0 or off + 4 > len(img):
            sys.exit(f"FATAL: offset {name} {off:#x} di luar Image ({len(img)} B)")
        cur = struct.unpack_from("<I", img, off)[0]
        print(f"[vm-defaults] verify {name} @ {off:#x} = {cur} (target {want})")
        if cur != want:
            sys.exit(f"FATAL: {name} di Image = {cur}, bukan {want}")


def main() -> None:
    if len(sys.argv) >= 2 and sys.argv[1] == "--verify":
        if len(sys.argv) != 4:
            sys.exit("usage: patch_vm_defaults.py --verify <Image> <System.map>")
        verify_image(pathlib.Path(sys.argv[2]), pathlib.Path(sys.argv[3]))
        return
    if len(sys.argv) != 2:
        sys.exit("usage: patch_vm_defaults.py <kernel-src> | --verify <Image> <System.map>")
    patch_source(pathlib.Path(sys.argv[1]))


if __name__ == "__main__":
    main()
