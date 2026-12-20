#!/usr/bin/env python3
"""Ekstrak config dari Image GKI (IKCONFIG tanpa perlu scripts/extract-ikconfig).

pakai: ikconfig.py <Image>  -> config ke stdout
"""
import gzip
import sys

b = open(sys.argv[1], "rb").read()
s = b.find(b"IKCFG_ST")
e = b.find(b"IKCFG_ED")
if s < 0 or e < 0:
    sys.exit("FATAL: Image tidak memuat IKCONFIG (CONFIG_IKCONFIG=y?)")
sys.stdout.buffer.write(gzip.decompress(b[s + 8:e]))
