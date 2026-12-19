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
NAME="${NAME:-Voltaz-Stable-VNL}"
DISK_CACHE="$HOME/.bazel_disk_cache"

step() { printf '\n== %s\n' "$*"; }

step "sumber kernel ($ACK_REF)"
mkdir -p "$SRC" "$OUT" "$DISK_CACHE"
cd "$SRC"
git config --global user.name "ci" || true
git config --global user.email "ci@localhost" || true
if [ -f .repo/manifests/default.xml ]; then
  echo "[cache] pohon kernel dipulihkan dari cache, sync dilewati"
  rm -f bazel-* 2>/dev/null || true
  rm -rf out || true
else
  repo init -u https://android.googlesource.com/kernel/manifest -b "$ACK_REF" --depth=1
  repo sync -c -j"$(($(nproc) * 2))" --no-tags --fail-fast --force-sync --no-clone-bundle
fi

SUB=$(awk '/^SUBLEVEL = /{print $3}' common/Makefile)
step "sublevel=$SUB (harap $EXPECT_SUB)"
[ "$SUB" = "$EXPECT_SUB" ] || { echo "FATAL: sublevel $SUB != $EXPECT_SUB"; exit 1; }
grep -q '^PATCHLEVEL = 12$' common/Makefile || { echo "FATAL: bukan 6.12"; exit 1; }

step "integrasi VoidZMount (pin dab7642, source verbatim)"
sh "$WS/scripts/integrate-voidzmount.sh" "$SRC" "$WS/VoidZMount/src"

step "fragment config: $FRAGMENT (pre_defconfig_fragments, gki_defconfig tidak disentuh)"
cp "$WS/$FRAGMENT" common/arch/arm64/configs/x6886.fragment
python3 - "$SRC/common/BUILD.bazel" <<'PY'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
s = p.read_text()
if "x6886.fragment" not in s:
    anchor = 'common_kernel(\n    name = "kernel_aarch64",\n'
    if anchor not in s:
        sys.exit("FATAL: tidak menemukan target kernel_aarch64 di BUILD.bazel")
    s = s.replace(anchor, anchor + '    pre_defconfig_fragments = ["arch/arm64/configs/x6886.fragment"],\n', 1)
    p.write_text(s)
    print("[+] BUILD.bazel: kernel_aarch64 diberi pre_defconfig_fragments")
else:
    print("[=] BUILD.bazel sudah punya fragment")
PY
grep -n 'x6886.fragment' common/BUILD.bazel

step "bazel build //common:kernel_aarch64"
IMG_REL="bazel-bin/common/kernel_aarch64/Image"
ok=0
for flags in \
  "--config=fast --lto=$LTO --debug_info=$DEBUG_INFO --disk_cache=$DISK_CACHE" \
  "--config=fast --lto=$LTO --debug_info=$DEBUG_INFO" \
  "--config=fast --lto=$LTO" \
  "--config=fast"
do
  echo "--> tools/bazel build $flags //common:kernel_aarch64"
  # shellcheck disable=SC2086
  if tools/bazel build $flags //common:kernel_aarch64 && [ -f "$IMG_REL" ]; then
    ok=1
    echo "[ok] $flags"
    break
  fi
  echo "!! gagal/Image kosong: $flags"
done
[ "$ok" = 1 ] || { echo "FATAL: semua kombinasi build gagal"; exit 1; }

step "validasi Image"
IMG="$SRC/$IMG_REL"
[ -f "$IMG" ] || IMG=$(find "$SRC" -maxdepth 6 -path '*kernel_aarch64/Image' -type f | head -1)
[ -f "$IMG" ] || { echo "FATAL: Image tidak ditemukan"; exit 1; }
python3 - "$IMG" <<'PY'
import pathlib, sys
b = pathlib.Path(sys.argv[1]).read_bytes()
assert b[0x38:0x3c] == b'ARM\x64', "bukan arm64 Image (magic salah)"
print("Image OK, size =", len(b))
PY
cp "$IMG" "$OUT/Image"
cp "${IMG%/Image}/System.map" "$OUT/System.map" 2>/dev/null || true

step "nama kernel: ${KERNEL_NAME:-Voltaz-STABLE-Low-4k}"
python3 "$WS/scripts/rename_kernel.py" "$OUT/Image" "${KERNEL_NAME:-Voltaz-STABLE-Low-4k}"

( cd "$OUT" && sha256sum Image | tee Image.sha256 )

step "paket AnyKernel3"
git clone -q --depth=1 https://github.com/osm0sis/AnyKernel3 "$WS/ak3"
cp "$OUT/Image" "$WS/ak3/Image"
cp "$WS/anykernel/anykernel.sh" "$WS/ak3/anykernel.sh"
ZIP="$OUT/$NAME-6.12.$SUB-android16-6.12.zip"
( cd "$WS/ak3" && rm -rf .git && zip -r9 -q "$ZIP" ./* -x '*.git*' )
( cd "$OUT" && sha256sum "$(basename "$ZIP")" | tee "$(basename "$ZIP").sha256" )
ls -l "$OUT"
echo "ZIP=$ZIP" >> "${GITHUB_ENV:-/dev/null}"
