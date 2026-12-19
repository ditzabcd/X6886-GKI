#!/usr/bin/env python3
"""Nolkan protected_symbol_exports_count di Image GKI (fix WiFi/hotspot X6886).

Kenapa: `CONFIG_MODULE_SIG_PROTECT=y` (def_bool y karena LIST != "") membuat
kernel menolak modul vendor yang meng-export symbol protected ->
"rfkill: exports protected symbol rfkill_alloc" -> insmod EACCES -> rantai
rfkill -> cfg80211 -> mac80211 -> wlan_drv_gen4m_6789 mati.

Mengubah config (LIST="") membuat kernel hasil build gagal boot di X6886
(belum terbukti, 19-20 Des). Jadi config dibiarkan stock dan tabelnya dinolkan
di biner: bsearch pada tabel kosong selalu NULL -> tidak ada symbol protected.

pakai: patch_protected.py <Image> <System.map>
"""
import pathlib
import struct
import sys

img_p, map_p = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
SYM = "protected_symbol_exports_count"

syms = {}
for line in map_p.read_text().splitlines():
    parts = line.split()
    if len(parts) == 3:
        syms[parts[2]] = int(parts[0], 16)

for need in ("_text", SYM):
    if need not in syms:
        sys.exit(f"FATAL: symbol {need} tidak ada di {map_p}")

base = syms["_text"]
off = syms[SYM] - base
img = bytearray(img_p.read_bytes())
if off < 0 or off + 4 > len(img):
    sys.exit(f"FATAL: offset {off:#x} di luar Image ({len(img)} B)")

cur = struct.unpack_from("<I", img, off)[0]
print(f"[patch] {SYM} @ {off:#x} (vaddr {syms[SYM]:#x}, _text {base:#x}) = {cur}")
if cur == 0:
    print("[patch] sudah 0, tidak diapa-apakan")
else:
    struct.pack_into("<I", img, off, 0)
    img_p.write_bytes(bytes(img))
    print("[patch] diset 0 -> modul vendor yang export symbol protected diterima")
