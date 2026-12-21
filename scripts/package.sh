#!/usr/bin/env bash
# Paket kernel X6886: AnyKernel3 untuk OrangeFox/YARP recovery yang menyertakan
# magiskboot, plus image/ZIP dd slot B sebagai fallback eksplisit.
# Isi boot_b.img identik byte-per-byte dengan image yang terbukti boot + root:
# header v4 + kernel LZ4-legacy + ramdisk KernelSU aligned (lihat mk_boot_img.py).
set -euo pipefail

WS="${GITHUB_WORKSPACE:-$(pwd)}"
SRC="$WS/kernel-src"
OUT="$WS/out"
PKG_NAME="${PKG_NAME:-Voltaz-Stable-Low-Thin-MitOff-root}"
BASE="$WS/boot-base"
PKG="$WS/packaging"

fail() { printf '\n[package][FATAL] %s\n' "$*" >&2; exit 1; }
ok()   { printf '[package][ok] %s\n' "$*"; }

[ -f "$OUT/Image" ] || fail "out/Image tidak ada (compile gagal?)"
for f in "$BASE/header.bin" "$BASE/ramdisk-ksu.lz4" \
         "$PKG/update-binary" "$PKG/updater-script" \
         "$WS/scripts/mk_boot_img.py"; do
  [ -f "$f" ] || fail "aset packaging hilang: $f"
done

sub=$(awk '/^SUBLEVEL = /{print $3}' "$SRC/common/Makefile" 2>/dev/null || echo 0)
[ "$sub" = 0 ] && fail "tidak bisa membaca sublevel kernel"

# 1. rakit boot_b.img dari Image mentah + header/ramdisk KSU terbukti
BOOT_IMG="$OUT/boot_b.img"
python3 "$WS/scripts/mk_boot_img.py" "$OUT/Image" \
  "$BASE/header.bin" "$BASE/ramdisk-ksu.lz4" "$BOOT_IMG" \
  || fail "mk_boot_img.py gagal"
[ -f "$BOOT_IMG" ] || fail "boot_b.img tidak dihasilkan"

boot_sz=$(stat -c%s "$BOOT_IMG")
[ "$boot_sz" -gt 0 ] && [ $((boot_sz % 4096)) -eq 0 ] || fail "ukuran boot_b.img tidak valid: $boot_sz"
ok "boot_b.img ${boot_sz}B (aligned, ramdisk KSU aligned)"

# 2. ZIP installer dd: update-binary diisi ukuran eksak boot_b.img
OUT_ABS="$(cd "$OUT" && pwd)"
STG="$OUT/.ddpkg"
rm -rf "$STG"
mkdir -p "$STG/META-INF/com/google/android"
sed "s/@EXPECTED_SIZE@/$boot_sz/" "$PKG/update-binary" > "$STG/META-INF/com/google/android/update-binary"
chmod 755 "$STG/META-INF/com/google/android/update-binary"
cp "$PKG/updater-script" "$STG/META-INF/com/google/android/updater-script"
cp "$BOOT_IMG" "$STG/boot_b.img"
grep -q "$boot_sz" "$STG/META-INF/com/google/android/update-binary" \
  || fail "update-binary tidak memuat ukuran eksak $boot_sz"
grep -q '/dev/block/by-name/boot_b' "$STG/META-INF/com/google/android/update-binary" \
  || fail "update-binary tidak menulis ke boot_b"

ZIP="$OUT_ABS/$PKG_NAME-X6886-slotB.zip"
rm -f "$ZIP"
( cd "$STG" && zip -r9 -q -D "$ZIP" META-INF boot_b.img ) || fail "zip gagal"

# 3. validasi paket dd
unzip -tq "$ZIP" >/dev/null || fail "ZIP rusak (unzip -t gagal)"
list=$(unzip -Z1 "$ZIP" | sort)
expected=$(printf '%s\n' 'META-INF/com/google/android/update-binary' \
  'META-INF/com/google/android/updater-script' 'boot_b.img' | sort)
[ "$list" = "$expected" ] || fail "isi ZIP tidak sesuai: $(printf '%s' "$list" | tr '\n' ' ')"
zip_sha=$(unzip -p "$ZIP" boot_b.img | sha256sum | awk '{print $1}')
img_sha=$(sha256sum "$BOOT_IMG" | awk '{print $1}')
[ "$zip_sha" = "$img_sha" ] || fail "boot_b.img di dalam ZIP beda dari out/boot_b.img"
[ "$(unzip -p "$ZIP" META-INF/com/google/android/updater-script)" = "#MAGIC" ] \
  || fail "updater-script bukan #MAGIC"
ok "struktur ZIP dd + ukuran eksak + hash boot_b.img valid"
rm -rf "$STG"

# 4. AnyKernel3 package. The kernel must be legacy-LZ4 compressed: raw Image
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

# 5. checksum + ringkasan
( cd "$OUT" && sha256sum boot_b.img | tee boot_b.img.sha256 )
( cd "$OUT" && sha256sum "$(basename "$ZIP")" | tee "$(basename "$ZIP").sha256" )
( cd "$OUT" && sha256sum "$(basename "$AK3_ZIP")" | tee "$(basename "$AK3_ZIP").sha256" )

img_sz=$(stat -c%s "$OUT/Image"); zip_sz=$(stat -c%s "$ZIP")
ok "Image ${img_sz}B, boot_b.img ${boot_sz}B, ZIP dd ${zip_sz}B"
{
  echo "ZIP=$ZIP"
  echo "ZIP_NAME=$(basename "$ZIP")"
  echo "ZIP_SIZE=$zip_sz"
  echo "IMG_SIZE=$img_sz"
  echo "BOOT_IMG_SIZE=$boot_sz"
} >> "${GITHUB_ENV:-/dev/null}"
