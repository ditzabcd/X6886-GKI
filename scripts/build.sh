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
DISK_CACHE="$HOME/.bazel_disk_cache"
# Cache incremental kleaf (--config=fast/local): $OUT_DIR disimpan di luar
# kernel-src supaya tidak ikut terhapus saat cache source dirapikan.
CACHE_DIR="${KLEAF_CACHE_DIR:-$WS/kleaf-cache}"
mkdir -p "$CACHE_DIR"
CACHE_DIR="$(cd "$CACHE_DIR" && pwd)"
CACHE_FLAG="--cache_dir=$CACHE_DIR"

step() { printf '\n== %s\n' "$*"; }

step "sumber kernel ($ACK_REF)"
mkdir -p "$SRC" "$OUT" "$DISK_CACHE" "$CACHE_DIR"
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

step "default VM: dirty_background_ratio=5, dirty_ratio=15, compaction_proactiveness=0, swappiness=45"
python3 "$WS/scripts/patch_vm_defaults.py" "$SRC"

step "fragment config: $FRAGMENT (pre_defconfig_fragments, gki_defconfig tidak disentuh)"
if ! cmp -s "$WS/$FRAGMENT" common/arch/arm64/configs/x6886.fragment; then
  cp "$WS/$FRAGMENT" common/arch/arm64/configs/x6886.fragment
else
  echo "[=] x6886.fragment sudah identik (mtime dipertahankan)"
fi
if [ "$LTO" = "thin" ]; then
  # Thin-only delta adalah POST fragment: RUST mati karena lto_thin_defconfig
  # (bukan karena pre fragment; pre RUST off melanggar cek gki_defconfig
  # RUST_INLINE_HELPERS). Dummy rust_binder harus sudah ada di source.
  [ -f "$WS/config/thin.fragment" ] || { echo "FATAL: config/thin.fragment hilang"; exit 1; }
  if ! cmp -s "$WS/config/thin.fragment" common/arch/arm64/configs/x6886-thin.fragment; then
    cp "$WS/config/thin.fragment" common/arch/arm64/configs/x6886-thin.fragment
  else
    echo "[=] x6886-thin.fragment sudah identik (mtime dipertahankan)"
  fi
  python3 "$WS/scripts/patch_binder_dummy.py" "$SRC"
  python3 "$WS/scripts/patch_ashmem_c_exports.py" "$SRC"
  python3 "$WS/scripts/patch_thinlto_cache.py" "$SRC"
  echo "[+] thin: post fragment x6886-thin.fragment + dummy rust_binder + export ashmem C + ThinLTO cache siap"
else
  rm -f common/arch/arm64/configs/x6886-thin.fragment
fi
python3 - "$SRC/common/BUILD.bazel" "$LTO" <<'PYBUILD'
import pathlib, re, sys
p = pathlib.Path(sys.argv[1])
lto = sys.argv[2]
s = p.read_text()
orig = s
anchor = 'common_kernel(\n    name = "kernel_aarch64",\n'
if anchor not in s:
    sys.exit("FATAL: tidak menemukan target kernel_aarch64 di BUILD.bazel")
pre_line = '    pre_defconfig_fragments = ["arch/arm64/configs/x6886.fragment"],\n'
post_line = '    post_defconfig_fragments = ["arch/arm64/configs/x6886-thin.fragment"],\n'
if pre_line not in s:
    s = s.replace(anchor, anchor + pre_line, 1)
    print("[+] BUILD.bazel: kernel_aarch64 diberi pre_defconfig_fragments")
else:
    print("[=] BUILD.bazel sudah punya pre fragment")
# Normalisasi post fragment sesuai LTO (cache source bisa membawa sisa run lain).
if lto == "thin":
    if post_line not in s:
        if pre_line in s:
            s = s.replace(pre_line, pre_line + post_line, 1)
        else:
            s = s.replace(anchor, anchor + post_line, 1)
        print("[+] BUILD.bazel: kernel_aarch64 diberi post_defconfig_fragments (thin)")
    else:
        print("[=] BUILD.bazel sudah punya post fragment thin")
else:
    s2 = re.sub(r'^[ \t]*post_defconfig_fragments = \["arch/arm64/configs/x6886-thin\.fragment"\],\n', '', s, flags=re.M)
    if s2 != s:
        s = s2
        print("[-] BUILD.bazel: post fragment thin dihapus untuk LTO none")
if s != orig:
    p.write_text(s)
else:
    print("[=] BUILD.bazel tidak berubah (mtime dipertahankan)")
PYBUILD
grep -n 'x6886.*fragment' common/BUILD.bazel

step "bazel build //common:kernel_aarch64 (lto=$LTO debug_info=$DEBUG_INFO, cache_dir=$CACHE_DIR)"
echo "[cache] kleaf --cache_dir sebelum build: $(du -sh "$CACHE_DIR" 2>/dev/null | cut -f1 || echo 0)"
IMG_REL="bazel-bin/common/kernel_aarch64/Image"
# kleaf menolak --debug_info=<nilai> individual; hanya bentuk --debug_info (default).
DBG=""
[ "$DEBUG_INFO" != "none" ] && DBG="--debug_info=$DEBUG_INFO"
ok=0
LOG="$OUT/bazel.log"
for flags in \
  "--config=fast --lto=$LTO $DBG $CACHE_FLAG --disk_cache=$DISK_CACHE --verbose_failures" \
  "--config=fast --lto=$LTO $DBG $CACHE_FLAG --verbose_failures" \
  "--config=fast --lto=$LTO $CACHE_FLAG --verbose_failures" \
  "--config=fast $CACHE_FLAG --verbose_failures"
do
  echo "--> tools/bazel build $flags //common:kernel_aarch64"
  t0=$SECONDS
  # shellcheck disable=SC2086
  if tools/bazel build $flags //common:kernel_aarch64 2>&1 | tee "$LOG"; then rc=0; else rc=$?; fi
  if [ "$rc" = 0 ] && [ -f "$IMG_REL" ]; then
    ok=1
    echo "[ok] $flags ($((SECONDS-t0))s)"
    break
  fi
  echo "!! gagal/Image kosong: $flags ($((SECONDS-t0))s)"
  # Kegagalan config/KMI tidak akan sembuh dengan flag lain -> berhenti, jangan buang waktu.
  if grep -q 'Symbols missing from the ksymtab' "$LOG"; then
    echo "FATAL(KMI): fragment menghapus symbol yang masuk KMI list:"
    sed -n '/Symbols missing from the ksymtab/,+20p' "$LOG"
    exit 1
  fi
  if grep -qE '^ERROR: .*actual .*, expected' "$LOG"; then
    echo "FATAL(CONFIG): fragment bentrok dengan gki_defconfig:"
    grep -E '^ERROR: .*actual .*, expected' "$LOG" | head -20
    exit 1
  fi
done
[ "$ok" = 1 ] || { echo "FATAL: semua kombinasi build gagal"; exit 1; }

echo "[cache] kleaf --cache_dir sesudah build: $(du -sh "$CACHE_DIR" 2>/dev/null | cut -f1 || echo 0)"
echo "KLEAF_CACHE_SIZE=$(du -sm "$CACHE_DIR" 2>/dev/null | cut -f1 || echo 0)" >> "${GITHUB_ENV:-/dev/null}"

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

step "cek config vs baseline yang terbukti boot (config/baseline-live.config)"
bash "$WS/scripts/check_config.sh"

step "verifikasi default VM di Image (dirty_background_ratio=5, dirty_ratio=15, compaction_proactiveness=0, swappiness=45)"
[ -f "$OUT/System.map" ] || { echo "FATAL: System.map tidak ada, tidak bisa verifikasi default VM"; exit 1; }
python3 "$WS/scripts/patch_vm_defaults.py" --verify "$OUT/Image" "$OUT/System.map"

VAR="MitOff"; [ "$LTO" = "thin" ] && VAR="Thin-MitOff"
KN="${KERNEL_NAME:-6.12.58-android16-Voltaz-Stable-Low-${VAR}-4k}"
step "nama kernel: $KN"
python3 "$WS/scripts/rename_kernel.py" "$OUT/Image" "$KN"

step "fix WiFi: nolkan protected_symbol_exports_count (metode terbukti di HP)"
[ -f "$OUT/System.map" ] || { echo "FATAL: System.map tidak ada, tidak bisa patch tabel protected export"; exit 1; }
python3 "$WS/scripts/patch_protected.py" "$OUT/Image" "$OUT/System.map"

step "tweak mitigations=off: cpu_mitigations 1(AUTO) -> 0(OFF)"
python3 "$WS/scripts/patch_mitigations.py" "$OUT/Image" "$OUT/System.map"

( cd "$OUT" && sha256sum Image | tee Image.sha256 )
ls -l "$OUT"
echo "IMG_SIZE=$(stat -c%s "$OUT/Image")" >> "${GITHUB_ENV:-/dev/null}"
step "selesai: Image + System.map siap (packaging oleh scripts/package.sh)"
