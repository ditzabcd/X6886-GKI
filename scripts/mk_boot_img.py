#!/usr/bin/env python3
"""Bikin boot_b image X6886 dari Image GKI mentah + header/ramdisk KSU terbukti.

Resep (identik byte-per-byte dengan image yang TERBUKTI boot + root di HP,
20 Des 2026: boot_b_voltaz_mitoff_rootfix.img, SHA-256 bf313e97...):
  header v4 4096 B (dari boot_b_kernelsu_next.img, kernel_size diupdate)
  + kernel LZ4-legacy di 0x1000
  + pad ke 4096
  + ramdisk KernelSU LZ4-legacy (502214 B, cpio valid) di offset aligned
  + pad ke 4096
Tanpa AVB footer, cmdline kosong, page size 4096.

PENTING: ramdisk WAJIB page-aligned (ALIGN(4096+ksz, 4096)). Versi lama
mk_boot_b.py menaruhnya di 4096+ksz (tidak aligned) -> cpio bergeser ->
KernelSU gagal "unsupported cpio header" dan root tidak ada.

pakai: mk_boot_img.py <Image_mentah> <header.bin> <ramdisk-ksu.lz4> <out.img>
"""
import hashlib
import pathlib
import shutil
import struct
import subprocess
import sys
import tempfile

PAGE = 4096
LZ4_LEGACY = bytes.fromhex("02214c18")
RAMDISK_SHA = "7ced514049c954b80d12c75e3064ed68acf18bf4066fa47440d30ad38af1fe54"
HEADER_SHA = "5d3dd00d72ff7d3ce8faba364618edeef0d636159311d55076c1d763d426db4f"

if len(sys.argv) != 5:
    sys.exit(__doc__)
raw_p, hdr_p, ram_p, out_p = (pathlib.Path(a) for a in sys.argv[1:4 + 1])

raw = raw_p.read_bytes()
header = hdr_p.read_bytes()
ramdisk = ram_p.read_bytes()

# --- guard aset boot-base (provenance tetap, jangan berubah diam-diam) ---
if len(header) != PAGE or header[:8] != b"ANDROID!":
    sys.exit("FATAL: header.bin bukan boot image header 4096 B")
if hashlib.sha256(header).hexdigest() != HEADER_SHA:
    sys.exit("FATAL: header.bin berubah dari template terbukti (sha mismatch)")
if hashlib.sha256(ramdisk).hexdigest() != RAMDISK_SHA or len(ramdisk) != 502214:
    sys.exit("FATAL: ramdisk-ksu.lz4 berubah dari ramdisk terbukti (sha/size mismatch)")
if ramdisk[:4] != LZ4_LEGACY:
    sys.exit("FATAL: ramdisk bukan LZ4 legacy")

hv = struct.unpack_from("<I", header, 40)[0]
if hv != 4:
    sys.exit(f"FATAL: header_version {hv} != 4")
if header[44:44 + 1536] != b"\0" * 1536:
    sys.exit("FATAL: cmdline template tidak kosong")
if raw[0x38:0x3c] != b"ARM\x64":
    sys.exit("FATAL: Image bukan arm64 Image")

with tempfile.TemporaryDirectory() as td:
    td = pathlib.Path(td)
    # --- validasi ramdisk: harus bisa didekompres jadi cpio valid ---
    rd_cpio = td / "rd.cpio"
    subprocess.run(["lz4", "-d", "-f", str(ram_p), str(rd_cpio)],
                   check=True, capture_output=True)
    cpio = rd_cpio.read_bytes()
    if cpio[:6] != b"070701":
        sys.exit("FATAL: ramdisk bukan cpio 070701")
    for need in (b"init", b"kernelsu.ko", b"ksu_config", b"TRAILER!!!"):
        if need not in cpio:
            sys.exit(f"FATAL: ramdisk tidak memuat {need.decode()}")

    # --- kompres kernel LZ4 legacy, cek roundtrip identik ---
    lz4_p = td / "kernel.lz4"
    subprocess.run(["lz4", "-l", "-12", "-f", str(raw_p), str(lz4_p)],
                   check=True, capture_output=True)
    kern = lz4_p.read_bytes()
    if kern[:4] != LZ4_LEGACY:
        sys.exit("FATAL: hasil lz4 kernel bukan legacy frame")
    dec_p = td / "kernel.dec"
    subprocess.run(["lz4", "-d", "-f", str(lz4_p), str(dec_p)],
                   check=True, capture_output=True)
    if hashlib.sha256(dec_p.read_bytes()).hexdigest() != hashlib.sha256(raw).hexdigest():
        sys.exit("FATAL: kernel hasil dekompres != Image mentah")

    # --- rakit image ---
    hdr = bytearray(header)
    struct.pack_into("<I", hdr, 8, len(kern))       # kernel_size
    struct.pack_into("<I", hdr, 12, len(ramdisk))   # ramdisk_size
    img = bytearray(hdr) + kern
    img += b"\0" * ((-len(img)) % PAGE)
    ram_off = len(img)
    if ram_off % PAGE != 0:
        sys.exit("FATAL: ramdisk tidak page-aligned")
    img += ramdisk
    img += b"\0" * ((-len(img)) % PAGE)

    # --- verifikasi akhir ---
    chk = bytes(img)
    if len(chk) % PAGE != 0:
        sys.exit("FATAL: ukuran image tidak kelipatan 4096")
    ksz, rsz = struct.unpack_from("<2I", chk, 8)
    if ksz != len(kern) or rsz != len(ramdisk):
        sys.exit("FATAL: field header tidak cocok")
    if chk[44:44 + 1536] != b"\0" * 1536:
        sys.exit("FATAL: cmdline image tidak kosong")
    if chk[PAGE:PAGE + 4] != LZ4_LEGACY:
        sys.exit("FATAL: kernel bukan di 0x1000/LZ4 legacy")
    if chk[ram_off:ram_off + 4] != LZ4_LEGACY:
        sys.exit("FATAL: ramdisk tidak di offset aligned")
    if chk[ram_off:ram_off + len(ramdisk)] != ramdisk:
        sys.exit("FATAL: ramdisk berubah saat dirakit")

    out_p.write_bytes(chk)

print(f"[boot] kernel raw {len(raw)} B  sha256 {hashlib.sha256(raw).hexdigest()}")
print(f"[boot] kernel lz4 {len(kern)} B  (dekompres identik)")
print(f"[boot] ramdisk KSU {len(ramdisk)} B  @ {hex(ram_off)} (aligned)")
print(f"[boot] image {len(chk)} B  sha256 {hashlib.sha256(chk).hexdigest()}")
