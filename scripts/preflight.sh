#!/usr/bin/env bash
# Preflight: gagal cepat sebelum compile mahal.
# Dipanggil workflow sebelum restore cache & build.
set -euo pipefail

WS="${GITHUB_WORKSPACE:-$(pwd)}"
FRAGMENT="${FRAGMENT:-config/lightweight.fragment}"
LTO="${LTO:-thin}"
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
         "$WS/scripts/patch_mitigations.py" "$WS/scripts/mk_boot_img.py" \
         "$WS/scripts/patch_vm_defaults.py" \
         "$WS/packaging/update-binary" "$WS/packaging/updater-script" \
         "$WS/boot-base/header.bin" "$WS/boot-base/ramdisk-ksu.lz4"; do
  [ -f "$f" ] || fail "file wajib hilang: $f"
done
ok "struktur proyek lengkap"

# 1b. aset boot-base harus sama dengan yang terbukti boot + root di HP (20 Des)
[ "$(sha256sum "$WS/boot-base/header.bin" | awk '{print $1}')" = \
  "5d3dd00d72ff7d3ce8faba364618edeef0d636159311d55076c1d763d426db4f" ] \
  || fail "boot-base/header.bin berubah dari template terbukti"
[ "$(sha256sum "$WS/boot-base/ramdisk-ksu.lz4" | awk '{print $1}')" = \
  "7ced514049c954b80d12c75e3064ed68acf18bf4066fa47440d30ad38af1fe54" ] \
  || fail "boot-base/ramdisk-ksu.lz4 berubah dari ramdisk KSU terbukti"
[ "$(od -An -tx1 -N4 "$WS/boot-base/ramdisk-ksu.lz4" | tr -d ' \n')" = "02214c18" ] \
  || fail "boot-base/ramdisk-ksu.lz4 bukan LZ4 legacy"
ok "boot-base header + ramdisk KSU cocok dengan yang terbukti di HP"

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
    [ -f "$WS/scripts/patch_thinlto_cache.py" ] \
      || fail "scripts/patch_thinlto_cache.py hilang (cache link ThinLTO)"
    grep -q 'scripts/patch_thinlto_cache.py' "$WS/scripts/build.sh" \
      || fail "scripts/build.sh tidak memanggil patch_thinlto_cache.py"
    grep -q 'cmp -s' "$WS/scripts/integrate-voidzmount.sh" \
      || fail "integrate-voidzmount.sh harus conditional (cmp -s) agar mtime source tidak berubah -> ThinLTO link tidak terulang"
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
grep -q 'scripts/mk_boot_img.py' "$WS/scripts/package.sh" \
  || fail "scripts/package.sh tidak memakai mk_boot_img.py (boot_b.img aligned)"
grep -q 'cache_dir' "$WS/scripts/build.sh" \
  || fail "scripts/build.sh tidak memakai kleaf --cache_dir (incremental build hilang)"
grep -q '@EXPECTED_SIZE@' "$WS/packaging/update-binary" \
  || fail "packaging/update-binary kehilangan placeholder @EXPECTED_SIZE@"
grep -q '/dev/block/by-name/boot_b' "$WS/packaging/update-binary" \
  || fail "packaging/update-binary tidak menulis ke boot_b"
ok "guard WiFi/hotspot + VoidZMount + MitOff + dd boot_b slot B + cache_dir ada"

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

# 8. cache Google Drive via rclone hanya boleh aktif kalau secret tersedia.
if [ -n "${RCLONE_CONF_B64:-}" ]; then
  command -v rclone >/dev/null || fail "RCLONE_CONF_B64 diisi tapi rclone tidak terpasang"
  grep -q 'RCLONE_CONF_B64' "$WS/.github/workflows/build.yml" \
    || fail "workflow tidak memakai secret RCLONE_CONF_B64"
  ok "cache Google Drive (rclone) aktif lewat secret RCLONE_CONF_B64"
else
  if grep -rqiE 'rclone|google[ ._-]?drive' \
       "$WS/.github" "$WS/scripts" "$WS/anykernel" \
       --exclude=preflight.sh 2>/dev/null; then
    fail "integrasi rclone/Google Drive ada tapi secret RCLONE_CONF_B64 belum diisi"
  fi
  ok "tanpa rclone/Google Drive (secret RCLONE_CONF_B64 belum ada)"
fi
