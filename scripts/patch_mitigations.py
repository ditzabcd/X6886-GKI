#!/usr/bin/env python3
"""Set cpu_mitigations = OFF di Image GKI (tweak mitigations=off, tanpa cmdline).

Kenapa: cmdline HP kosong dan `mitigations=off` lewat cmdline tidak dipakai.
Variabel `cpu_mitigations` (enum: 0=OFF, 1=AUTO, 2=AUTO_NOSMT) di-set dari
nilai awal di Image. Nolkan -> semua `cpu_mitigations_off()` true.

Alamat diambil dari System.map build yang sama: offset = vaddr - _text.
Sudah terbukti boot + root di HP (varian MitOff, 20 Des).

pakai: patch_mitigations.py <Image> <System.map>
"""
import pathlib
import sys

img_p, map_p = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
SYM = "cpu_mitigations"

syms = {}
for line in map_p.read_text().splitlines():
    parts = line.split()
    if len(parts) == 3:
        syms[parts[2]] = int(parts[0], 16)

for need in ("_text", SYM):
    if need not in syms:
        sys.exit(f"FATAL: symbol {need} tidak ada di {map_p}")

off = syms[SYM] - syms["_text"]
img = bytearray(img_p.read_bytes())
if off < 0 or off >= len(img):
    sys.exit(f"FATAL: offset {off:#x} di luar Image ({len(img)} B)")

cur = img[off]
print(f"[mitig] {SYM} @ {off:#x} (vaddr {syms[SYM]:#x}, _text {syms['_text']:#x}) = {cur}")
if cur != 1:
    print(f"[mitig] PERINGATAN: nilai awal {cur} bukan 1 (AUTO); tetap diset 0")
img[off] = 0
img_p.write_bytes(bytes(img))
print("[mitig] diset 0 (OFF) -> mitigations=off aktif")
