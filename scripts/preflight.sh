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
         "$WS/scripts/rename_kernel.py" \
         "$WS/scripts/setup-kernelsu.sh" "$WS/scripts/patches/kernelsu-static.patch" \
          "$WS/scripts/patch_mitigations.py" "$WS/scripts/patch_vm_defaults.py" \
          "$WS/scripts/compare_configs.py" "$WS/tests/test_compare_configs.py" \
          "$WS/scripts/audit-stock-source.sh" "$WS/tests/test_patch_vm_defaults.py" \
          "$WS/tests/test_audit_stock_source.py"; do
  [ -f "$f" ] || fail "file wajib hilang: $f"
done
ok "struktur proyek lengkap"

python3 -B "$WS/tests/test_patch_vm_defaults.py" \
  || fail "unit test patch_vm_defaults gagal; hentikan sebelum compile"
python3 -B "$WS/tests/test_audit_stock_source.py" \
  || fail "unit test audit source gagal; hentikan sebelum compile"
python3 -B "$WS/tests/test_compare_configs.py" \
  || fail "unit test config comparator gagal; hentikan sebelum compile"
ok "unit tests VM defaults + source audit + config comparator lulus"

# 2. alat wajib
for c in git python3 zip unzip bc bison flex make lz4 zstd curl rsync; do
  command -v "$c" >/dev/null || fail "perintah wajib tidak ada: $c"
done
ok "alat build tersedia"

# 3. flag bazel valid (kleaf menolak --debug_info individual nilai)
case "$LTO" in
  none) ;;
  thin)
    [ -f "$WS/config/thin.fragment" ] || fail "config/thin.fragment hilang"
    grep -q '^CONFIG_ANDROID_BINDER_IPC_RUST_DUMMY=m$' "$WS/config/thin.fragment" \
      || fail "config/thin.fragment kehilangan rust_binder dummy"
    [ -f "$WS/scripts/patch_binder_dummy.py" ] || fail "patch_binder_dummy.py hilang"
    [ -f "$WS/scripts/patch_ashmem_c_exports.py" ] || fail "patch_ashmem_c_exports.py hilang"
    ;;
  *) fail "lto=$LTO tidak valid: gunakan none atau thin" ;;
esac
case "$DEBUG_INFO" in none|default) ;; *) fail "debug_info tidak valid: $DEBUG_INFO" ;; esac
if [ "$LTO" = none ]; then
  grep -q '^CONFIG_LTO_NONE=y' "$WS/config/baseline-live.config" \
    || fail "baseline config kehilangan CONFIG_LTO_NONE=y"
fi
KN="${KERNEL_NAME:-6.12.58-android16-Voltaz-Stable-Low-4k}"
[ "$KN" = "6.12.58-android16-Voltaz-Stable-Low-4k" ] \
  || fail "KERNEL_NAME harus persis 6.12.58-android16-Voltaz-Stable-Low-4k"
[ "${#KN}" -le 65 ] || fail "KERNEL_NAME terlalu panjang (${#KN} > 65)"
ok "lto=$LTO debug_info=$DEBUG_INFO kernel_name=$KN source=ditzabcd/android_kernel_common"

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
grep -q '^# CONFIG_DEFAULT_BBR3 is not set$' "$WS/$FRAGMENT" \
  || fail "$FRAGMENT harus menonaktifkan DEFAULT_BBR3 dari Mahiro gki_defconfig"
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
grep -q 'scripts/setup-kernelsu.sh' "$WS/scripts/build.sh" \
  || fail "scripts/build.sh tidak memasang KernelSU Next"
grep -q -- '--disk_cache=' "$WS/scripts/build.sh" \
  || fail "scripts/build.sh tidak memakai Bazel disk cache"
grep -q 'Image.lz4' "$WS/scripts/package.sh" \
  || fail "AnyKernel3 package tidak menghasilkan Image.lz4"
ok "guard WiFi/hotspot + KernelSU Next + source-integrated VoidZMount + MitOff + AnyKernel3 + Bazel cache ada"

# 4b. patch_cmdline dilarang: pernah bikin bootloop di X6886 (19 Des).
if grep -qE '^\s*patch_cmdline' "$WS/anykernel/anykernel.sh"; then
  fail "anykernel.sh memakai patch_cmdline -> pernah bootloop di X6886, hapus"
fi
ok "anykernel.sh tanpa patch_cmdline"

# 5. synced manifest source (kalau ada) harus konsisten
if [ -f "$SRC/common/Makefile" ]; then
  sub=$(awk '/^SUBLEVEL = /{print $3}' "$SRC/common/Makefile")
  [ "$sub" = "$EXPECT_SUB" ] || fail "manifest source sublevel $sub != $EXPECT_SUB"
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
