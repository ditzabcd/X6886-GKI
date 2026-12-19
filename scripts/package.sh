#!/usr/bin/env bash
# Paket AnyKernel3 (flashable dari recovery/TWRP) + validasi + sha256.
# Dipisah dari build.sh supaya kegagalan compile vs packaging jelas.
set -euo pipefail

WS="${GITHUB_WORKSPACE:-$(pwd)}"
SRC="$WS/kernel-src"
OUT="$WS/out"
NAME="${NAME:-Voltaz-STABLE-Low}"
AK3="$WS/ak3"

fail() { printf '\n[package][FATAL] %s\n' "$*" >&2; exit 1; }
ok()   { printf '[package][ok] %s\n' "$*"; }

[ -f "$OUT/Image" ] || fail "out/Image tidak ada (compile gagal?)"
[ -f "$WS/anykernel/anykernel.sh" ] || fail "anykernel/anykernel.sh tidak ada"

sub=$(awk '/^SUBLEVEL = /{print $3}' "$SRC/common/Makefile" 2>/dev/null || echo 0)
[ "$sub" = 0 ] && fail "tidak bisa membaca sublevel kernel"

# AnyKernel3 resmi (osm0sis), struktur + scripts tidak diubah
if [ ! -f "$AK3/tools/ak3-core.sh" ]; then
  rm -rf "$AK3"
  git clone -q --depth=1 https://github.com/osm0sis/AnyKernel3 "$AK3" \
    || fail "gagal clone AnyKernel3"
fi
[ -f "$AK3/META-INF/com/google/android/update-binary" ] || fail "AnyKernel3 tidak lengkap"

# Kernel X6886 harus LZ4-legacy di dalam boot image (stock: magic 02 21 4c 18).
# Image mentah 41 MB bikin LK gagal dekompres -> bootloop.
lz4 -l -12 -f "$OUT/Image" "$AK3/Image.lz4" || fail "lz4 kompresi kernel gagal"
magic=$(od -An -tx1 -N4 "$AK3/Image.lz4" | tr -d ' \n')
[ "$magic" = "02214c18" ] || fail "kernel bukan LZ4 legacy (magic=$magic)"
rm -f "$AK3/Image"
ok "kernel LZ4-legacy $(stat -c%s "$AK3/Image.lz4")B (magic $magic)"
cp "$WS/anykernel/anykernel.sh" "$AK3/anykernel.sh"

ZIP="$OUT/$NAME-6.12.$sub-android16-6.12.zip"
rm -f "$ZIP"
(
  cd "$AK3"
  rm -rf .git
  # isi minimal: Image.lz4 + script installer + tools + metadata (+LICENSE).
  # JANGAN sertakan Image mentah: AK3 memilih Image lebih dulu daripada Image.lz4.
  zip -r9 -q "$ZIP" Image.lz4 anykernel.sh META-INF tools patch ramdisk modules LICENSE \
    -x '*.git*' '*.md' 2>/dev/null || \
  zip -r9 -q "$ZIP" Image.lz4 anykernel.sh META-INF tools LICENSE
)

# --- validasi paket ---
unzip -tq "$ZIP" >/dev/null || fail "ZIP rusak (unzip -t gagal)"
list=$(unzip -Z1 "$ZIP")
for e in Image.lz4 anykernel.sh META-INF/com/google/android/update-binary tools/ak3-core.sh; do
  printf '%s\n' "$list" | grep -qx "$e" || fail "entri wajib hilang di ZIP: $e"
done
if printf '%s\n' "$list" | grep -qx "Image"; then
  fail "ZIP memuat Image mentah (AK3 akan memilihnya, bukan Image.lz4)"
fi
printf '%s\n' "$list" | grep -qE '\.(o|cmd|d|tmp)$' && fail "ZIP memuat file objek/temporer"

# metadata perangkat harus X6886, boot image harus BLOCK=boot (bukan vendor_boot/dtbo)
grep -qE '^device\.name1=Infinix-X6886' "$AK3/anykernel.sh" || fail "device.name1 bukan Infinix-X6886"
grep -qE '^BLOCK=boot;' "$AK3/anykernel.sh" || fail "BLOCK bukan boot"
grep -qE '^IS_SLOT_DEVICE=1;' "$AK3/anykernel.sh" || fail "IS_SLOT_DEVICE bukan 1 (A/B)"
ok "struktur ZIP + metadata perangkat valid"

( cd "$OUT" && sha256sum "$(basename "$ZIP")" | tee "$(basename "$ZIP").sha256" )

img_sz=$(stat -c%s "$OUT/Image"); zip_sz=$(stat -c%s "$ZIP")
ok "Image ${img_sz}B, ZIP ${zip_sz}B"
{
  echo "ZIP=$ZIP"
  echo "ZIP_NAME=$(basename "$ZIP")"
  echo "ZIP_SIZE=$zip_sz"
  echo "IMG_SIZE=$img_sz"
  echo "IMG_LZ4_SIZE=$(stat -c%s "$AK3/Image.lz4")"
} >> "${GITHUB_ENV:-/dev/null}"
