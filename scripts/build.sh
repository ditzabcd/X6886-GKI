#!/usr/bin/env bash
# X6886-GKI :: build kernel GKI android16-6.12 di runner GitHub Actions.
# Tidak dipakai untuk build lokal (tidak ada NDK/SDK lokal).
set -euo pipefail

WS="${GITHUB_WORKSPACE:-$(pwd)}"
ACK_REF="${ACK_REF:-common-android16-6.12-2025-12}"
EXPECT_SUB="${EXPECT_SUB:-58}"
LTO="${LTO:-thin}"
DEBUG_INFO="${DEBUG_INFO:-none}"
FRAGMENT="${FRAGMENT:-config/lightweight.fragment}"
SRC="$WS/kernel-src"
OUT="$WS/out"
NAME="${NAME:-X6886-GKI}"

step() { printf '\n== %s\n' "$*"; }

step "repo init/sync $ACK_REF"
mkdir -p "$SRC" "$OUT"
cd "$SRC"
git config --global user.name "ci" || true
git config --global user.email "ci@localhost" || true
repo init -u https://android.googlesource.com/kernel/manifest -b "$ACK_REF" --depth=1
repo sync -c -j"$(nproc)" --no-tags --fail-fast --force-sync --no-clone-bundle

SUB=$(awk '/^SUBLEVEL = /{print $3}' common/Makefile)
step "sublevel=$SUB (harap $EXPECT_SUB)"
[ "$SUB" = "$EXPECT_SUB" ] || { echo "FATAL: sublevel $SUB != $EXPECT_SUB"; exit 1; }
grep -q '^VERSION = 6$' common/Makefile || { echo "FATAL: bukan 6.x"; exit 1; }
grep -q '^PATCHLEVEL = 12$' common/Makefile || { echo "FATAL: bukan 6.12"; exit 1; }

step "integrasi VoidZMount (pin dab7642, source verbatim)"
sh "$WS/scripts/integrate-voidzmount.sh" "$SRC" "$WS/VoidZMount/src"

step "fragment config: $FRAGMENT"
cat "$WS/$FRAGMENT" >> common/arch/arm64/configs/gki_defconfig
grep -c '^CONFIG_VOIDZMOUNT=y$' common/arch/arm64/configs/gki_defconfig

step "bazel build GKI aarch64"
try_build() {
  local flags="$1"
  echo "--> tools/bazel run $flags //common:kernel_aarch64_dist"
  # shellcheck disable=SC2086
  tools/bazel run $flags //common:kernel_aarch64_dist -- --dist_dir="$OUT/dist"
}
ok=0
for flags in \
  "--config=fast --lto=$LTO --debug_info=$DEBUG_INFO" \
  "--config=fast --lto=$LTO" \
  "--config=fast"
do
  if try_build "$flags"; then ok=1; break; fi
  echo "!! gagal dengan: $flags (coba fallback berikutnya)"
done
[ "$ok" = 1 ] || { echo "FATAL: semua kombinasi build gagal"; exit 1; }

step "validasi Image"
IMG="$OUT/dist/Image"
[ -f "$IMG" ] || { echo "FATAL: $IMG tidak ada"; ls -R "$OUT"; exit 1; }
python3 - "$IMG" <<'PY'
import sys, pathlib
b = pathlib.Path(sys.argv[1]).read_bytes()
assert b[0x38:0x3c] == b'ARM\x64', "bukan arm64 Image (magic salah)"
print("Image OK, size =", len(b))
PY
ls -l "$OUT/dist" | head -20
printf '%s  Image\n' "$(sha256sum "$IMG" | cut -d' ' -f1)" | tee "$OUT/dist/Image.sha256"

step "paket AnyKernel3"
git clone -q --depth=1 https://github.com/osm0sis/AnyKernel3 "$WS/ak3"
cp "$IMG" "$WS/ak3/Image"
cp "$WS/anykernel/anykernel.sh" "$WS/ak3/anykernel.sh"
KVER=$(sed -n '1,8p' "$OUT/dist/Image" >/dev/null; awk '/^VERSION = /{v=$3}/^PATCHLEVEL = /{p=$3}/^SUBLEVEL = /{s=$3}END{print v"."p"."s}' "$SRC/common/Makefile")
ZIP="$OUT/$NAME-${KVER}-android16-6.12.zip"
( cd "$WS/ak3" && rm -rf .git && zip -r9 -q "$ZIP" ./* -x '*.git*' )
( cd "$OUT" && sha256sum "$(basename "$ZIP")" | tee "$(basename "$ZIP").sha256" )
ls -l "$OUT"
echo "ZIP=$ZIP" >> "${GITHUB_ENV:-/dev/null}"
