#!/usr/bin/env bash
# Bandingkan config kernel hasil build dengan baseline yang TERBUKTI BOOT di HP
# (config/baseline-live.config, hasil `zcat /proc/config.gz` dari kernel live
# 6.12.58-android16-6-Voltaz-V1.1-4k, 20 Des 2026).
#
# Gagal keras kalau ada perbedaan selain yang diizinkan: kernel dengan config
# berbeda terbukti gagal boot di X6886 (MODULE_SIG_PROTECT_LIST="" dan
# INIT_ON_ALLOC_DEFAULT_ON off -> bootloop walau image LZ4-legacy-nya benar).
set -euo pipefail

WS="${GITHUB_WORKSPACE:-$(pwd)}"
OUT="$WS/out"
SRC="$WS/kernel-src"
BASE="$WS/config/baseline-live.config"
NEW="$OUT/.config"

fail() { printf '\n[config][FATAL] %s\n' "$*" >&2; exit 1; }
ok()   { printf '[config][ok] %s\n' "$*"; }

[ -f "$BASE" ] || fail "baseline hilang: $BASE"
[ -f "$OUT/Image" ] || fail "out/Image tidak ada"
# Urutan: extract-ikconfig dari source (lokasinya beda antar-tree: common/scripts
# atau scripts/), lalu fallback python yang membaca blok IKCFG di Image.
(
  for p in "$SRC/common/scripts/extract-ikconfig" "$SRC/scripts/extract-ikconfig"; do
    [ -x "$p" ] && { "$p" "$OUT/Image"; exit 0; }
  done
  exit 1
) > "$NEW" 2>/dev/null || true
if [ ! -s "$NEW" ]; then
  python3 "$WS/scripts/ikconfig.py" "$OUT/Image" > "$NEW" 2>/dev/null || true
fi
[ -s "$NEW" ] || fail "Image hasil build tidak memuat IKCONFIG (CONFIG_IKCONFIG y?)"
ok "config diekstrak dari Image ($(wc -l < "$NEW") baris)"

# Perbedaan yang wajar: versi toolchain, nama/versi kernel, dan header komentar.
ALLOW='^CONFIG_(CC_VERSION_TEXT|CC_VERSION|LD_VERSION|AS_VERSION|CLANG_VERSION|GCC_VERSION|LLD_VERSION|LOCALVERSION|LOCALVERSION_AUTO)=|^# Linux/arm64'

diff_out=$(diff -u "$BASE" "$NEW" --label baseline --label built || true)
[ -z "$diff_out" ] && { ok "config IDENTIK dengan baseline"; exit 0; }

bad=$(printf '%s\n' "$diff_out" | grep -E '^[+-]' | grep -vE '^(---|\+\+\+)' | grep -vE "^[+-]${ALLOW}" || true)
count_bad=$(printf '%s' "$bad" | grep -c '^' || true)

if [ -n "$bad" ] && [ "$count_bad" -gt 0 ]; then
  printf '%s\n' "$diff_out" | grep -E '^[+-]' | grep -vE '^(---|\+\+\+)' | head -40
  fail "$count_bad baris config beda dari baseline -> risiko gagal boot; kembalikan ke stock"
fi
ok "config sama dengan baseline (hanya versi/nama yang beda)"
