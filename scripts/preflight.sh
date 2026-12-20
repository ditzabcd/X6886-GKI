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
         "$WS/scripts/patch_mitigations.py"; do
  [ -f "$f" ] || fail "file wajib hilang: $f"
done
ok "struktur proyek lengkap"

# 2. alat wajib
for c in git python3 zip unzip bc bison flex make lz4 zstd curl rsync; do
  command -v "$c" >/dev/null || fail "perintah wajib tidak ada: $c"
done
ok "alat build tersedia"

# 3. flag bazel valid (kleaf menolak --debug_info individual nilai)
case "$LTO" in none|thin|full) ;; *) fail "lto tidak valid: $LTO" ;; esac
case "$DEBUG_INFO" in none|default) ;; *) fail "debug_info tidak valid: $DEBUG_INFO" ;; esac
ok "lto=$LTO debug_info=$DEBUG_INFO"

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
grep -q 'scripts/patch_mitigations.py' "$WS/scripts/build.sh" \
  || fail "scripts/build.sh tidak memanggil patch_mitigations.py (mitigations=off)"
ok "guard WiFi/hotspot + VoidZMount + MitOff ada"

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
