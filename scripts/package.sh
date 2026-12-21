#!/usr/bin/env bash
# Paket kernel X6886 lewat AnyKernel3 untuk OrangeFox/YARP.
# Image kernel wajib LZ4-legacy; AnyKernel3 mempertahankan ramdisk boot aktif.
set -euo pipefail

WS="${GITHUB_WORKSPACE:-$(pwd)}"
SRC="$WS/kernel-src"
OUT="$WS/out"
PKG_NAME="${PKG_NAME:-Voltaz-Stable-Low-Thin-MitOff-root}"
fail() { printf '\n[package][FATAL] %s\n' "$*" >&2; exit 1; }
ok()   { printf '[package][ok] %s\n' "$*"; }

[ -f "$OUT/Image" ] || fail "out/Image tidak ada (compile gagal?)"
[ -f "$WS/anykernel/anykernel.sh" ] || fail "anykernel/anykernel.sh hilang"

sub=$(awk '/^SUBLEVEL = /{print $3}' "$SRC/common/Makefile" 2>/dev/null || echo 0)
[ "$sub" = 0 ] && fail "tidak bisa membaca sublevel kernel"

# 2. AnyKernel3 package. The kernel must be legacy-LZ4 compressed: raw Image
# has caused LK boot failure on this device. The device script deliberately
# keeps cmdline untouched and selects the active slot automatically.
AK3="$OUT/.anykernel3"
rm -rf "$AK3"
git clone --depth=1 --branch gki-2.0 \
  https://github.com/usermahiro/AnyKernel3.git "$AK3" \
  || fail "AnyKernel3 gki-2.0 checkout failed"
cp "$WS/anykernel/anykernel.sh" "$AK3/anykernel.sh"
lz4 -l -12 -f "$OUT/Image" "$AK3/Image.lz4" >/dev/null \
  || fail "legacy-LZ4 Image compression failed"
[ "$(od -An -tx1 -N4 "$AK3/Image.lz4" | tr -d ' \n')" = "02214c18" ] \
  || fail "AK3 kernel is not LZ4-legacy"
AK3_ZIP="$OUT/$PKG_NAME-X6886-AnyKernel3.zip"
rm -f "$AK3_ZIP"
( cd "$AK3" && zip -r9 -q -D "$AK3_ZIP" . -x '.git/*' ) \
  || fail "AnyKernel3 ZIP creation failed"
unzip -tq "$AK3_ZIP" >/dev/null || fail "AnyKernel3 ZIP failed unzip test"
unzip -p "$AK3_ZIP" anykernel.sh | grep -q 'BLOCK=boot' \
  || fail "AnyKernel3 device script missing boot target"
python3 - "$AK3_ZIP" <<'PY'
import sys, zipfile
with zipfile.ZipFile(sys.argv[1]) as z:
    with z.open("Image.lz4") as f:
        if f.read(4) != bytes.fromhex("02214c18"):
            raise SystemExit("AnyKernel3 ZIP kernel compression magic mismatch")
PY
ok "AnyKernel3 ZIP valid; legacy-LZ4 kernel included"
rm -rf "$AK3"

# 3. checksum + ringkasan
( cd "$OUT" && sha256sum "$(basename "$AK3_ZIP")" | tee "$(basename "$AK3_ZIP").sha256" )

img_sz=$(stat -c%s "$OUT/Image"); zip_sz=$(stat -c%s "$AK3_ZIP")
ok "Image ${img_sz}B, AnyKernel3 ZIP ${zip_sz}B"
{
  echo "ZIP=$AK3_ZIP"
  echo "ZIP_NAME=$(basename "$AK3_ZIP")"
  echo "ZIP_SIZE=$zip_sz"
  echo "IMG_SIZE=$img_sz"
} >> "${GITHUB_ENV:-/dev/null}"
