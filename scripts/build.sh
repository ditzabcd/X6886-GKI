#!/usr/bin/env bash
# X6886-GKI :: build kernel GKI android16-6.12 di runner GitHub Actions.
# Tidak dipakai untuk build lokal (tidak ada NDK/SDK lokal).
set -euo pipefail

WS="${GITHUB_WORKSPACE:-$(pwd)}"
ACK_REF="${ACK_REF:-common-android16-6.12-2025-12}"
EXPECT_SUB="${EXPECT_SUB:-58}"
SOURCE_REPO="${SOURCE_REPO:-https://github.com/ditzabcd/android_kernel_common.git}"
SOURCE_REF="${SOURCE_REF:-e3ae765a159b9ec0debf392975865f46dd547779}"
LTO="${LTO:-none}"
DEBUG_INFO="${DEBUG_INFO:-none}"
FRAGMENT="${FRAGMENT:-config/lightweight.fragment}"
SRC="$WS/kernel-src"
OUT="$WS/out"
DISK_CACHE="$HOME/.cache/bazel"

step() { printf '\n== %s\n' "$*"; }

case "$LTO" in
  none|thin) ;;
  *) echo "FATAL: invalid LTO '$LTO' (expected none or thin)"; exit 1 ;;
esac

step "sumber kernel ($ACK_REF)"
mkdir -p "$SRC" "$OUT" "$DISK_CACHE"
cd "$SRC"
git config --global user.name "ci" || true
git config --global user.email "ci@localhost" || true
repo init -u https://android.googlesource.com/kernel/manifest -b "$ACK_REF" --depth=1
sync_ok=0
for attempt in 1 2 3; do
  echo "repo sync attempt ${attempt}/3..."
  if timeout 15m repo sync -c --current-branch --no-clone-bundle --no-tags \
      --jobs-checkout=4 -j4 --fail-fast --force-sync; then
    sync_ok=1
    break
  fi
  if [ "$attempt" -lt 3 ]; then
    rm -rf .repo
    sleep 15
    repo init -u https://android.googlesource.com/kernel/manifest -b "$ACK_REF" --depth=1
  fi
done
[ "$sync_ok" = 1 ] || { echo "FATAL: repo sync failed after 3 attempts"; exit 1; }

step "replace ACK common with pinned X6886 Mahiro source ($SOURCE_REF)"
[ -f common/Makefile ] || { echo "FATAL: repo sync tidak menyediakan common/Makefile"; exit 1; }
ACK_DEFCONFIG="common/arch/arm64/configs/gki_defconfig"
[ -s "$ACK_DEFCONFIG" ] || { echo "FATAL: ACK gki_defconfig hilang sebelum source replacement"; exit 1; }
cp "$ACK_DEFCONFIG" "$OUT/gki_defconfig.ack"
if git -C common remote get-url x6886-source >/dev/null 2>&1; then
  git -C common remote set-url x6886-source "$SOURCE_REPO"
else
  git -C common remote add x6886-source "$SOURCE_REPO"
fi
git -C common fetch --no-tags --depth=1 x6886-source "$SOURCE_REF"
SOURCE_SHA="$(git -C common rev-parse FETCH_HEAD)"
git -C common checkout --detach "$SOURCE_SHA"
echo "X6886 common source commit: $SOURCE_SHA"
cmp -s "$OUT/gki_defconfig.ack" "$ACK_DEFCONFIG" || cp "$OUT/gki_defconfig.ack" "$ACK_DEFCONFIG"
cmp -s "$OUT/gki_defconfig.ack" "$ACK_DEFCONFIG" \
  || { echo "FATAL: failed to restore ACK gki_defconfig"; exit 1; }
echo "Restored manifest ACK gki_defconfig for X6886 config baseline"
if ! bash "$WS/scripts/audit-stock-source.sh" "$SRC"; then
  echo "FATAL: X6886 source audit failed (BORE/POC/Reflex/Oplus or VoidZMount integration issue)"
  exit 1
fi
SUB=$(awk '/^SUBLEVEL = /{print $3}' common/Makefile)
step "sublevel=$SUB (harap $EXPECT_SUB)"
[ "$SUB" = "$EXPECT_SUB" ] || { echo "FATAL: sublevel $SUB != $EXPECT_SUB"; exit 1; }
grep -q '^PATCHLEVEL = 12$' common/Makefile || { echo "FATAL: bukan 6.12"; exit 1; }

step "KernelSU Next setup (Nyanmaru method; in-kernel CONFIG_KSU=y)"
bash "$WS/scripts/setup-kernelsu.sh" "$SRC"

step "default VM: dirty_background_ratio=5, dirty_ratio=15, compaction_proactiveness=0, swappiness=45"
python3 "$WS/scripts/patch_vm_defaults.py" "$SRC"

step "fragment config: $FRAGMENT + CONFIG_KSU=y (gki_defconfig tidak disentuh)"
cp "$WS/$FRAGMENT" common/arch/arm64/configs/x6886.fragment
grep -qx 'CONFIG_KSU=y' common/arch/arm64/configs/x6886.fragment \
  || printf '\nCONFIG_KSU=y\n' >> common/arch/arm64/configs/x6886.fragment
if [ "$LTO" = thin ]; then
  cp "$WS/config/thin.fragment" common/arch/arm64/configs/x6886-thin.fragment
  python3 "$WS/scripts/patch_binder_dummy.py" "$SRC"
  python3 "$WS/scripts/patch_ashmem_c_exports.py" "$SRC"
fi
python3 - "$SRC/common/BUILD.bazel" "$LTO" <<'PYBUILD'
import pathlib, re, sys
p = pathlib.Path(sys.argv[1])
lto = sys.argv[2]
s = p.read_text()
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
if lto == "thin" and post_line not in s:
    s = s.replace(pre_line, pre_line + post_line, 1)
    print("[+] BUILD.bazel: ThinLTO post fragment enabled")
elif lto == "none":
    s2 = re.sub(r'^[ \t]*post_defconfig_fragments = \["arch/arm64/configs/x6886-thin\.fragment"\],\n', '', s, flags=re.M)
    if s2 != s:
        s = s2
        print("[-] BUILD.bazel: stale ThinLTO post fragment removed")
p.write_text(s)
PYBUILD
grep -n 'x6886.*fragment' common/BUILD.bazel

step "bazel build //common:kernel_aarch64/Image (lto=$LTO debug_info=$DEBUG_INFO, disk_cache=$DISK_CACHE)"
echo "[cache] bazel disk cache: $(du -sh "$DISK_CACHE" 2>/dev/null | cut -f1 || echo 0)"
IMG_REL="bazel-bin/common/kernel_aarch64/Image"
# kleaf menolak --debug_info=<nilai> individual; hanya bentuk --debug_info (default).
DBG=""
[ "$DEBUG_INFO" != "none" ] && DBG="--debug_info=$DEBUG_INFO"
ok=0
LOG="$OUT/bazel.log"
for flags in \
  "--config=fast --config=stamp --lto=$LTO $DBG --disk_cache=$DISK_CACHE --verbose_failures" \
  "--config=fast --config=stamp --lto=$LTO $DBG --verbose_failures"
do
  echo "--> tools/bazel build $flags //common:kernel_aarch64/Image"
  t0=$SECONDS
  # shellcheck disable=SC2086
  if tools/bazel build $flags //common:kernel_aarch64/Image 2>&1 | tee "$LOG"; then rc=0; else rc=$?; fi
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

echo "[cache] bazel disk cache sesudah build: $(du -sh "$DISK_CACHE" 2>/dev/null | cut -f1 || echo 0)"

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

KN="${KERNEL_NAME:-6.12.58-android16-Voltaz-Stable-Low-4k}"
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
