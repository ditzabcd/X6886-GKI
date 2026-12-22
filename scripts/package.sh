#!/usr/bin/env bash
# Match r7 Normal's raw Image and upstream installer; no Bypass-Image.
set -euo pipefail
[ "${GITHUB_ACTIONS:-}" = true ] || { echo 'CI only'; exit 1; }
WS="${GITHUB_WORKSPACE:?}"
OUT="$WS/out"
AK3="$OUT/.anykernel3"
test -s "$OUT/compatibility.json"
test ! -e "$AK3" || { echo 'Packaging directory already exists'; exit 1; }
git clone --depth=1 --branch gki-2.0 https://github.com/usermahiro/AnyKernel3.git "$AK3"
git -C "$AK3" rev-parse HEAD > "$OUT/anykernel-commit.txt"
# Keep the upstream split_boot/unpack_ramdisk/write_boot/flash_boot sequence.
# The only installer customization is restricting this experimental ZIP to X6886.
python3 "$WS/scripts/prepare_mahiro.py" --installer "$AK3/anykernel.sh"
cp "$OUT/Image" "$AK3/Image"
ZIP_NAME="Voltaz-Stable-Low-Mahiro-Normal-NoBORE-VoidZMount-r${GITHUB_RUN_NUMBER:?}-X6886.zip"
test ! -e "$OUT/$ZIP_NAME"
(cd "$AK3" && zip -r9q "$OUT/$ZIP_NAME" . -x '.git/*')
unzip -tq "$OUT/$ZIP_NAME"
python3 "$WS/scripts/audit_r7.py" package "$OUT/$ZIP_NAME" "$OUT/Image"
(cd "$OUT" && sha256sum "$ZIP_NAME" > "$ZIP_NAME.sha256")
{
  echo "ZIP_NAME=$ZIP_NAME"
  echo "ZIP_SIZE=$(stat -c%s "$OUT/$ZIP_NAME")"
} >> "$GITHUB_ENV"
