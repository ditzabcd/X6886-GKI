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

# LTO boleh berbeda dari baseline hanya sesuai input LTO (default thin), dan
# tidak boleh mengubah config lain. Pilihan LTO diverifikasi eksplisit di bawah.
LTO="${LTO:-thin}"
EXTRA_ALLOW=''
case "$LTO" in
  none)
    grep -q '^CONFIG_LTO_NONE=y$' "$NEW" || fail "LTO=none diminta tapi CONFIG_LTO_NONE tidak y"
    if grep -qE '^CONFIG_LTO_CLANG_(THIN|FULL)=y$' "$NEW"; then
      fail "LTO=none tapi LTO_CLANG thin/full aktif"
    fi
    ;;
  thin)
    grep -q '^CONFIG_LTO_CLANG_THIN=y$' "$NEW" || fail "LTO=thin diminta tapi CONFIG_LTO_CLANG_THIN tidak y"
    if grep -qE '^CONFIG_LTO_(NONE|CLANG_FULL)=y$' "$NEW"; then
      fail "LTO=thin tapi LTO_NONE/FULL aktif"
    fi
    # LTO thin + DEBUG_INFO_BTF=y mematikan CONFIG_RUST; Rust binder/ashmem
    # jatuh ke dummy/C. Pastikan fallback itu benar dan ABI CFI/modversions
    # tidak ikut berubah.
    grep -q '^# CONFIG_RUST is not set$' "$NEW" || ! grep -q '^CONFIG_RUST=y$' "$NEW" \
      || fail "LTO=thin tapi CONFIG_RUST masih y (harus mati karena BTF+LTO)"
    grep -q '^CONFIG_ANDROID_BINDER_IPC_RUST_DUMMY=m$' "$NEW" \
      || fail "LTO=thin tapi CONFIG_ANDROID_BINDER_IPC_RUST_DUMMY=m tidak ada"
    ! grep -q '^CONFIG_ANDROID_BINDER_IPC_RUST=m$' "$NEW" \
      || fail "LTO=thin tapi CONFIG_ANDROID_BINDER_IPC_RUST masih m"
    grep -q '^CONFIG_ASHMEM_C=y$' "$NEW" || fail "LTO=thin tapi CONFIG_ASHMEM_C tidak y"
    ! grep -q '^CONFIG_ASHMEM_RUST=y$' "$NEW" || fail "LTO=thin tapi CONFIG_ASHMEM_RUST masih y"
    grep -q '^CONFIG_CFI_ICALL_NORMALIZE_INTEGERS=y$' "$NEW" \
      || fail "LTO=thin tapi CONFIG_CFI_ICALL_NORMALIZE_INTEGERS hilang (ABI CFI berubah)"
    grep -q '^CONFIG_EXTENDED_MODVERSIONS=y$' "$NEW" \
      || fail "LTO=thin tapi CONFIG_EXTENDED_MODVERSIONS hilang (ABI modul berubah)"
    EXTRA_ALLOW='|^CONFIG_RUST=|^# CONFIG_RUST is not set$|^CONFIG_RUST_[A-Z0-9_]+=|^# CONFIG_RUST_[A-Z0-9_]+ is not set$|^CONFIG_RUSTC_[A-Z0-9_]+=|^# CONFIG_RUSTC_[A-Z0-9_]+ is not set$|^CONFIG_ASHMEM_(RUST|C)=|^# CONFIG_ASHMEM_(RUST|C) is not set$|^CONFIG_ANDROID_BINDER_IPC_RUST=|^# CONFIG_ANDROID_BINDER_IPC_RUST is not set$|^CONFIG_ANDROID_BINDER_IPC_RUST_DUMMY=|^# CONFIG_ANDROID_BINDER_IPC_RUST_DUMMY is not set$|^CONFIG_BINDGEN_VERSION_TEXT=|^CONFIG_(GENKSYMS|GENDWARFKSYMS)=|^# CONFIG_(GENKSYMS|GENDWARFKSYMS) is not set$|^CONFIG_BLK_DEV_RUST_NULL=|^# CONFIG_BLK_DEV_RUST_NULL is not set$|^CONFIG_FRAME_WARN='
    ;;
  *) fail "LTO tidak valid: $LTO" ;;
esac
ok "pilihan LTO=$LTO terverifikasi di config hasil build"

# Perbedaan yang wajar: versi toolchain, nama/versi kernel, header komentar,
# baris pilihan LTO (diverifikasi di atas), dan delta yang disetujui pengguna
# (zram default LZ4 + TCP default BBR; diverifikasi di bawah).
ALLOW='^CONFIG_(CC_VERSION_TEXT|CC_VERSION|LD_VERSION|AS_VERSION|CLANG_VERSION|GCC_VERSION|LLD_VERSION|LOCALVERSION|LOCALVERSION_AUTO)=|^CONFIG_LTO(_NONE|_CLANG|_CLANG_THIN|_CLANG_FULL)?=|^# CONFIG_LTO(_NONE|_CLANG|_CLANG_THIN|_CLANG_FULL)? is not set$|^# Linux/arm64|^CONFIG_ZRAM_DEF_COMP(_LZ4|_LZORLE)?=|^# CONFIG_ZRAM_DEF_COMP(_LZ4|_LZORLE)? is not set$|^CONFIG_DEFAULT_(BBR|CUBIC)=|^# CONFIG_DEFAULT_(BBR|CUBIC) is not set$|^CONFIG_DEFAULT_TCP_CONG=|^CONFIG_ANDROID_BINDER_IPC_RUST_DUMMY=|^# CONFIG_ANDROID_BINDER_IPC_RUST_DUMMY is not set$'"$EXTRA_ALLOW"

# Delta disetujui wajib benar-benar terpasang.
grep -q '^CONFIG_ZRAM_DEF_COMP_LZ4=y$' "$NEW" || fail "zram default LZ4 tidak aktif"
! grep -q '^CONFIG_ZRAM_DEF_COMP_LZORLE=y$' "$NEW" || fail "zram default LZORLE masih aktif"
grep -q '^CONFIG_ZRAM_DEF_COMP="lz4"$' "$NEW" || fail 'CONFIG_ZRAM_DEF_COMP bukan "lz4"'
grep -q '^CONFIG_DEFAULT_BBR=y$' "$NEW" || fail "TCP default BBR tidak aktif"
! grep -q '^CONFIG_DEFAULT_CUBIC=y$' "$NEW" || fail "TCP default CUBIC masih aktif"
grep -q '^CONFIG_DEFAULT_TCP_CONG="bbr"$' "$NEW" || fail 'CONFIG_DEFAULT_TCP_CONG bukan "bbr"'
ok "delta disetujui terverifikasi: zram=LZ4, TCP default=BBR"

diff_out=$(diff -u "$BASE" "$NEW" --label baseline --label built || true)
[ -z "$diff_out" ] && { ok "config IDENTIK dengan baseline"; exit 0; }

bad=$(printf '%s\n' "$diff_out" | grep -E '^[+-]' | grep -vE '^(---|\+\+\+)' | \
  awk -v allow="$ALLOW" '{ body=substr($0,2); if (body !~ allow) print $0 }' || true)
count_bad=$(printf '%s' "$bad" | grep -c '^' || true)

if [ -n "$bad" ] && [ "$count_bad" -gt 0 ]; then
  printf '%s\n' "$bad" | head -40
  fail "$count_bad baris config beda dari baseline -> risiko gagal boot; kembalikan ke stock"
fi
ok "config sama dengan baseline (hanya versi/nama yang beda)"
