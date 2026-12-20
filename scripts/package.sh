#!/usr/bin/env bash
# Paket recovery ZIP khusus TWRP X6886 (dd boot_b.img ke boot_b, slot B) +
# paket sekunder AnyKernel3 untuk recovery yang punya magiskboot.
# TWRP di X6886 tidak punya magiskboot -> ZIP dd adalah jalur utama.
# Isi boot_b.img identik byte-per-byte dengan image yang terbukti boot + root:
# header v4 + kernel LZ4-legacy + ramdisk KernelSU aligned (lihat mk_boot_img.py).
set -euo pipefail

WS="${GITHUB_WORKSPACE:-$(pwd)}"
SRC="$WS/kernel-src"
OUT="$WS/out"
NAME="${NAME:-Voltaz-STABLE-Low-MitOff-root}"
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

ZIP="$OUT_ABS/$NAME-X6886-slotB.zip"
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

# 4. Paket sekunder AnyKernel3 (untuk recovery yang punya magiskboot).
# X6886 TWRP tidak punya magiskboot -> tetap pakai ZIP dd di atas.
AK3="$WS/ak3"
if [ ! -f "$AK3/tools/ak3-core.sh" ]; then
  rm -rf "$AK3"
  git clone -q --depth=1 https://github.com/osm0sis/AnyKernel3 "$AK3" \
    || fail "gagal clone AnyKernel3"
fi
[ -f "$AK3/META-INF/com/google/android/update-binary" ] || fail "AnyKernel3 tidak lengkap"
[ -f "$WS/anykernel/anykernel.sh" ] || fail "anykernel/anykernel.sh tidak ada"
lz4 -l -12 -f "$OUT/Image" "$AK3/Image.lz4" || fail "lz4 kompresi kernel gagal"
magic=$(od -An -tx1 -N4 "$AK3/Image.lz4" | tr -d ' \n')
[ "$magic" = "02214c18" ] || fail "kernel AK3 bukan LZ4 legacy (magic=$magic)"
rm -f "$AK3/Image"
cp "$WS/anykernel/anykernel.sh" "$AK3/anykernel.sh"
ZIP_AK3="$OUT_ABS/Voltaz-STABLE-Low-6.12.$sub-android16-6.12.zip"
rm -f "$ZIP_AK3"
(
  cd "$AK3"
  rm -rf .git
  rm -f "$ZIP_AK3"
  entries=(Image.lz4 anykernel.sh META-INF tools)
  for extra in patch ramdisk modules LICENSE; do
    [ -e "$extra" ] && entries+=("$extra")
  done
  zip -r9 -q "$ZIP_AK3" "${entries[@]}" -x '*.git*' '*.md'
)
unzip -tq "$ZIP_AK3" >/dev/null || fail "ZIP AK3 rusak"
ak3_list=$(unzip -Z1 "$ZIP_AK3")
for e in Image.lz4 anykernel.sh META-INF/com/google/android/update-binary tools/ak3-core.sh; do
  printf '%s\n' "$ak3_list" | grep -qx "$e" || fail "entri wajib hilang di ZIP AK3: $e"
done
if printf '%s\n' "$ak3_list" | grep -qx "Image"; then
  fail "ZIP AK3 memuat Image mentah (harus Image.lz4)"
fi
printf '%s\n' "$ak3_list" | grep -qE '\.(o|cmd|d|tmp)$' && fail "ZIP AK3 memuat file objek/temporer"
grep -qE '^device\.name1=Infinix-X6886' "$AK3/anykernel.sh" || fail "device.name1 bukan Infinix-X6886"
grep -qE '^BLOCK=boot;' "$AK3/anykernel.sh" || fail "BLOCK bukan boot"
grep -qE '^IS_SLOT_DEVICE=1;' "$AK3/anykernel.sh" || fail "IS_SLOT_DEVICE bukan 1 (A/B)"
( cd "$OUT" && sha256sum "$(basename "$ZIP_AK3")" | tee "$(basename "$ZIP_AK3").sha256" )
ok "ZIP AK3 sekunder $(stat -c%s "$ZIP_AK3")B (LZ4-legacy, tanpa Image mentah)"

# 5. checksum + ringkasan
( cd "$OUT" && sha256sum boot_b.img | tee boot_b.img.sha256 )
( cd "$OUT" && sha256sum "$(basename "$ZIP")" | tee "$(basename "$ZIP").sha256" )

img_sz=$(stat -c%s "$OUT/Image"); zip_sz=$(stat -c%s "$ZIP")
ok "Image ${img_sz}B, boot_b.img ${boot_sz}B, ZIP dd ${zip_sz}B"
{
  echo "ZIP=$ZIP"
  echo "ZIP_NAME=$(basename "$ZIP")"
  echo "ZIP_SIZE=$zip_sz"
  echo "IMG_SIZE=$img_sz"
  echo "BOOT_IMG_SIZE=$boot_sz"
  echo "ZIP_AK3=$(basename "$ZIP_AK3")"
  echo "ZIP_AK3_SIZE=$(stat -c%s "$ZIP_AK3")"
} >> "${GITHUB_ENV:-/dev/null}"
