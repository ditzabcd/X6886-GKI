#!/usr/bin/env bash
# Preflight: gagal cepat sebelum compile mahal.
# Dipanggil workflow sebelum restore cache & build.
set -euo pipefail

WS="${GITHUB_WORKSPACE:-$(pwd)}"
FRAGMENT="${FRAGMENT:-config/lightweight.fragment}"
LTO="${LTO:-none}"
DEBUG_INFO="${DEBUG_INFO:-none}"
SRC="$WS/kernel-src"
OUT="$WS/out"
EXPECT_SUB="${EXPECT_SUB:-58}"

fail() { printf '\n[preflight][FATAL] %s\n' "$*" >&2; exit 1; }
ok()   { printf '[preflight][ok] %s\n' "$*"; }

# 1. struktur proyek
for f in "$WS/$FRAGMENT" "$WS/anykernel/anykernel.sh" \
         "$WS/scripts/build.sh" "$WS/scripts/package.sh" \
         "$WS/scripts/rename_kernel.py" "$WS/scripts/integrate-voidzmount.sh" \
         "$WS/scripts/patch_mitigations.py" "$WS/scripts/patch_vm_defaults.py"; do
  [ -f "$f" ] || fail "file wajib hilang: $f"
done
ok "struktur proyek lengkap"

# 2. alat wajib
for c in git python3 zip unzip bc bison flex make lz4 zstd curl rsync; do
  command -v "$c" >/dev/null || fail "perintah wajib tidak ada: $c"
done
ok "alat build tersedia"

# 3. flag bazel valid (kleaf menolak --debug_info individual nilai)
case "$LTO" in
  none) ;;
  thin)
    # Thin + BTF mematikan CONFIG_RUST (lewat lto_thin post fragment) ->
    # wajib dummy rust_binder. Fragment thin adalah POST fragment; RUST tidak
    # boleh dimatikan di pre fragment (melanggar cek gki_defconfig).
    [ -f "$WS/config/thin.fragment" ] || fail "config/thin.fragment hilang (wajib untuk LTO thin)"
    grep -q '^CONFIG_ANDROID_BINDER_IPC_RUST_DUMMY=m$' "$WS/config/thin.fragment" \
      || fail "config/thin.fragment wajib memuat CONFIG_ANDROID_BINDER_IPC_RUST_DUMMY=m (RUST mati karena BTF+LTO)"
    if grep -qE '^(# )?CONFIG_RUST[ =]' "$WS/config/thin.fragment"; then
      fail "config/thin.fragment tidak boleh mengubah CONFIG_RUST (harus post fragment, biarkan lto_thin yang mematikan RUST)"
    fi
    [ -f "$WS/scripts/patch_binder_dummy.py" ] \
      || fail "scripts/patch_binder_dummy.py hilang (dummy rust_binder untuk branch 2025-12)"
    grep -q 'scripts/patch_binder_dummy.py' "$WS/scripts/build.sh" \
      || fail "scripts/build.sh tidak memanggil patch_binder_dummy.py"
    # ASHMEM_C tidak mengekspor helper ashmem Rust -> KMI strict gagal.
    [ -f "$WS/scripts/patch_ashmem_c_exports.py" ] \
      || fail "scripts/patch_ashmem_c_exports.py hilang (export ashmem C untuk thin)"
    grep -q 'scripts/patch_ashmem_c_exports.py' "$WS/scripts/build.sh" \
      || fail "scripts/build.sh tidak memanggil patch_ashmem_c_exports.py"
    grep -q 'x6886-thin.fragment' "$WS/scripts/build.sh" \
      || fail "scripts/build.sh tidak memasang post fragment x6886-thin.fragment"
    ;;
  *) fail "lto=$LTO ditolak: hanya none|thin yang diizinkan" ;;
esac
case "$DEBUG_INFO" in none|default) ;; *) fail "debug_info tidak valid: $DEBUG_INFO" ;; esac
grep -q '^CONFIG_LTO_NONE=y' "$WS/config/baseline-live.config" \
  || fail "baseline config kehilangan CONFIG_LTO_NONE=y"
if grep -qE '^CONFIG_LTO_CLANG_(THIN|FULL)=y' "$WS/config/baseline-live.config"; then
  fail "baseline config memuat LTO_CLANG thin/full (harus none)"
fi
KN="${KERNEL_NAME:-6.12.58-android16-Voltaz-Stable-Low-Thin-MitOff-4k}"
case "$KN" in
  6.12.58-android16-Voltaz-Stable-Low-*-4k) ;;
  *) fail "KERNEL_NAME='$KN' tidak sesuai pola 6.12.58-android16-Voltaz-Stable-Low-<varian>-4k" ;;
esac
[ "${#KN}" -le 65 ] || fail "KERNEL_NAME terlalu panjang (${#KN} > 65)"
ok "lto=$LTO debug_info=$DEBUG_INFO kernel_name=$KN"

# 4. guard WiFi + hotspot (tidak boleh hilang dari fragment)
# Config kernel harus STOCK: mengubah MODULE_SIG_PROTECT_LIST lewat config
# menghasilkan kernel yang gagal boot di HP (20 Des). Fix WiFi lewat biner.
if grep -qE '^CONFIG_MODULE_SIG_PROTECT_LIST' "$WS/$FRAGMENT"; then
  fail "$FRAGMENT mengubah MODULE_SIG_PROTECT_LIST lewat config -> kernel gagal boot; fix WiFi lewat scripts/patch_protected.py"
fi
grep -q 'scripts/patch_protected.py' "$WS/scripts/build.sh" \
  || fail "scripts/build.sh tidak memanggil patch_protected.py -> WiFi/hotspot mati (rfkill EACCES)"

# Config wajib identik dengan kernel yang terbukti boot di HP.
[ -f "$WS/config/baseline-live.config" ] \
  || fail "config/baseline-live.config (config kernel yang terbukti boot) hilang"
[ -f "$WS/scripts/check_config.sh" ] || fail "scripts/check_config.sh hilang"
grep -q 'scripts/check_config.sh' "$WS/scripts/build.sh" \
  || fail "scripts/build.sh tidak memverifikasi config vs baseline"
grep -qE '^CONFIG_VOIDZMOUNT=y' "$WS/$FRAGMENT" \
  || fail "$FRAGMENT kehilangan CONFIG_VOIDZMOUNT=y"
# Delta disetujui pengguna (20 Des): zram LZ4 + TCP default BBR + VM defaults.
grep -q '^CONFIG_ZRAM_DEF_COMP_LZ4=y$' "$WS/$FRAGMENT" \
  || fail "$FRAGMENT kehilangan CONFIG_ZRAM_DEF_COMP_LZ4=y"
grep -q '^# CONFIG_ZRAM_DEF_COMP_LZORLE is not set$' "$WS/$FRAGMENT" \
  || fail "$FRAGMENT harus mematikan CONFIG_ZRAM_DEF_COMP_LZORLE"
grep -q '^CONFIG_ZRAM_DEF_COMP="lz4"$' "$WS/$FRAGMENT" \
  || fail "$FRAGMENT kehilangan CONFIG_ZRAM_DEF_COMP=\"lz4\""
grep -q '^CONFIG_DEFAULT_BBR=y$' "$WS/$FRAGMENT" \
  || fail "$FRAGMENT kehilangan CONFIG_DEFAULT_BBR=y"
grep -q '^# CONFIG_DEFAULT_CUBIC is not set$' "$WS/$FRAGMENT" \
  || fail "$FRAGMENT harus mematikan CONFIG_DEFAULT_CUBIC"
grep -q '^CONFIG_DEFAULT_TCP_CONG="bbr"$' "$WS/$FRAGMENT" \
  || fail "$FRAGMENT kehilangan CONFIG_DEFAULT_TCP_CONG=\"bbr\""
grep -q '^CONFIG_CFI_ICALL_NORMALIZE_INTEGERS=y$' "$WS/$FRAGMENT" \
  || fail "$FRAGMENT kehilangan CONFIG_CFI_ICALL_NORMALIZE_INTEGERS=y (ABI CFI)"
grep -q '^CONFIG_EXTENDED_MODVERSIONS=y$' "$WS/$FRAGMENT" \
  || fail "$FRAGMENT kehilangan CONFIG_EXTENDED_MODVERSIONS=y (ABI modul)"
if grep -q 'ANDROID_BINDER_IPC_RUST_DUMMY' "$WS/$FRAGMENT"; then
  fail "$FRAGMENT tidak boleh memuat RUST_DUMMY (pre-defconfig sebelum lto_thin; taruh di config/thin.fragment)"
fi
grep -q 'scripts/patch_vm_defaults.py' "$WS/scripts/build.sh" \
  || fail "scripts/build.sh tidak memanggil patch_vm_defaults.py (VM defaults tidak diterapkan)"
grep -q 'scripts/patch_mitigations.py' "$WS/scripts/build.sh" \
  || fail "scripts/build.sh tidak memanggil patch_mitigations.py (mitigations=off)"
grep -q 'cache_dir' "$WS/scripts/build.sh" \
  || fail "scripts/build.sh tidak memakai kleaf --cache_dir (incremental build hilang)"
grep -q 'Image.lz4' "$WS/scripts/package.sh" \
  || fail "AnyKernel3 package tidak menghasilkan Image.lz4"
ok "guard WiFi/hotspot + VoidZMount + MitOff + AnyKernel3 + cache_dir ada"

# 4b. patch_cmdline dilarang: pernah bikin bootloop di X6886 (19 Des).
if grep -qE '^\s*patch_cmdline' "$WS/anykernel/anykernel.sh"; then
  fail "anykernel.sh memakai patch_cmdline -> pernah bootloop di X6886, hapus"
fi
ok "anykernel.sh tanpa patch_cmdline"

# 5. source cache (kalau ada) harus konsisten
if [ -f "$SRC/common/Makefile" ]; then
  sub=$(awk '/^SUBLEVEL = /{print $3}' "$SRC/common/Makefile")
  [ "$sub" = "$EXPECT_SUB" ] || fail "cache source sublevel $sub != $EXPECT_SUB (hapus cache 'acksrc-*')"
  grep -q '^PATCHLEVEL = 12$' "$SRC/common/Makefile" || fail "cache source bukan 6.12"
  ok "cache source kernel 6.12.$sub"
else
  ok "cache source belum ada (akan repo sync)"
fi

# 6. slot disk
avail=$(df -Pk "$HOME" | awk 'NR==2{print int($4/1024)}')
[ "$avail" -ge 40000 ] || fail "disk $HOME hanya ${avail}MB, butuh >=40000MB"
ok "disk $HOME ${avail}MB"

# 7. direktori output
mkdir -p "$OUT"
[ -w "$OUT" ] || fail "$OUT tidak writable"
ok "output $OUT writable"

# 8. tidak boleh ada ketergantungan cloud storage
if grep -rqiE 'rclone|google[ ._-]?drive' \
     "$WS/.github" "$WS/scripts" "$WS/anykernel" \
     --exclude=preflight.sh 2>/dev/null; then
  fail "terdeteksi integrasi rclone/Google Drive (tidak diizinkan)"
fi
ok "tanpa rclone/Google Drive"
