#!/usr/bin/env python3
"""Ganti nama kernel (uname) di Image arm64 tanpa mengubah layout.

Yang diubah hanya array `utsname.release` (65 byte, NUL-terminated) di
init_uts_ns, jadi panjang nama bebas (<=64). VERMAGIC_STRING dibiarkan
apa adanya supaya cek vermagic modul vendor tidak berubah.

Cara deteksi: struct utsname berurutan sysname[65], nodename[65],
release[65]. Jadi release selalu berada tepat 130 byte setelah "Linux\\0"
yang diikuti NUL sampai 65 byte.
"""
import sys

SYSNAME = b"Linux\x00"
FIELDS = 65
RELEASE_OFF = 2 * FIELDS  # sysname + nodename


def find_release_offsets(data, prefix=b"6.12."):
    offs = []
    i = data.find(SYSNAME)
    while i >= 0:
        # sysname harus NUL-padded sampai 65 byte
        if data[i + len(SYSNAME):i + FIELDS] == b"\x00" * (FIELDS - len(SYSNAME)):
            rel = i + RELEASE_OFF
            if data[rel:rel + len(prefix)] == prefix:
                offs.append(rel)
        i = data.find(SYSNAME, i + 1)
    return offs


def main(path, name):
    raw = name.encode()
    if len(raw) > FIELDS - 1:
        sys.exit("nama terlalu panjang (max 64 byte)")
    data = bytearray(open(path, "rb").read())
    offs = find_release_offsets(data)
    if not offs:
        sys.exit("utsname.release tidak ditemukan")
    for off in offs:
        old = bytes(data[off:off + FIELDS]).split(b"\x00")[0]
        data[off:off + FIELDS] = raw + b"\x00" * (FIELDS - len(raw))
        print(f"[rename] {old.decode(errors='replace')} -> {name} @ {hex(off)}")
    open(path, "wb").write(data)


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    main(sys.argv[1], sys.argv[2])
