#!/usr/bin/env bash
# Manual GitHub Actions only. Follow r7's Bazel Normal path, not its legacy path.
set -euo pipefail
[ "${GITHUB_ACTIONS:-}" = true ] || { echo 'CI only; no local builds'; exit 1; }
WS="${GITHUB_WORKSPACE:?}"
SRC="$WS/kernel-src"
OUT="$WS/out"
SOURCE_REF=84b147c8527197079338e8eb617343b49d91fcf9
ACK_REF=common-android16-6.12-2025-12
mkdir -p "$SRC" "$OUT" "$HOME/.cache/bazel"
cd "$SRC"
git config --global user.name ci
git config --global user.email ci@localhost
repo init -u https://android.googlesource.com/kernel/manifest -b "$ACK_REF" --depth=1
synced=0
for attempt in 1 2 3; do
  if timeout 15m repo sync -c --current-branch --no-clone-bundle --no-tags --jobs-checkout=4 -j4; then
    synced=1
    break
  fi
  if [ "$attempt" -lt 3 ]; then
    sleep 15
  fi
done
[ "$synced" = 1 ] || { echo 'repo sync failed'; exit 1; }

# The immediate parent of Mahiro's BORE-only commit. Keep its defconfig/POC.
git -C common remote add mahiro https://github.com/usermahiro/android_kernel_common.git
git -C common fetch --no-tags --depth=1 mahiro "$SOURCE_REF"
git -C common checkout --detach FETCH_HEAD
[ "$(git -C common rev-parse HEAD)" = "$SOURCE_REF" ]
grep -qx 'SUBLEVEL = 58' common/Makefile
grep -qx 'PATCHLEVEL = 12' common/Makefile
test -f common/kernel/sched/poc_selector.c
test ! -e common/kernel/sched/bore.c
if grep -RqE 'CONFIG_SCHED_BORE|^config SCHED_BORE' common/kernel/sched common/init common/include/linux/sched.h common/arch/arm64/configs/gki_defconfig; then
  echo 'Unexpected BORE source/config'; exit 1
fi

# Download and inspect the exact user-confirmed Normal artifact on the runner.
bash "$WS/scripts/reference-r7.sh"
python3 "$WS/scripts/audit_r7.py" require-thin "$OUT/r7.config"
bash "$WS/scripts/setup-kernelsu.sh" "$SRC"
# Integrate the existing, pinned VoidZMount source verbatim. Never run NoMount setup.
echo dab7642911272ec64a9bfe4c5d18d3b250d5ff4c > "$OUT/voidzmount-commit.txt"
git -C KernelSU-Next rev-parse HEAD > "$OUT/kernelsu-commit.txt"
git -C build/kernel rev-parse HEAD > "$OUT/kleaf-commit.txt"
repo manifest -r > "$OUT/manifest.xml"
python3 "$WS/scripts/audit_r7.py" source-defaults "$SRC" "$OUT"
python3 "$WS/scripts/prepare_mahiro.py" "$SRC"

# Match r7: source-level branding and clean SCM stamp, no post-link Image patch.
export SOURCE_DATE_EPOCH="$(date -u +%s)"
export KBUILD_BUILD_TIMESTAMP="$(date -u -d "@$SOURCE_DATE_EPOCH" '+%a %b %d %H:%M:%S UTC %Y')"
export GIT_COMMITTER_DATE="$(date -u -d "@$SOURCE_DATE_EPOCH" '+%Y-%m-%dT%H:%M:%SZ')"
export GIT_AUTHOR_DATE="$GIT_COMMITTER_DATE"
sed -i '/stable_scmversion_cmd/s/-maybe-dirty//g' build/kernel/kleaf/impl/stamp.bzl
git -C common add -A
git -C common commit -qm 'X6886: Mahiro Normal without BORE, VoidZMount instead of NoMount' || git -C common diff --cached --quiet
git -C common diff "$SOURCE_REF" -- > "$OUT/source-adaptations.patch"
cp common/arch/arm64/configs/gki_defconfig "$OUT/gki_defconfig.effective"

# Latest user requirement: ThinLTO, but only after the exact r7 Image confirms it.
touch "$WS/wild_gki.fragment"
if ! tools/bazel build --config=fast --config=stamp --kconfig_check=none \
    --lto=thin --disk_cache="$HOME/.cache/bazel" //common:kernel_aarch64/Image 2>&1 | tee "$OUT/bazel.log"; then
  tools/bazel build --config=fast --config=stamp \
    --lto=thin --disk_cache="$HOME/.cache/bazel" //common:kernel_aarch64/Image 2>&1 | tee -a "$OUT/bazel.log"
fi
cp bazel-bin/common/kernel_aarch64/Image "$OUT/Image"
cp bazel-bin/common/kernel_aarch64/System.map "$OUT/System.map"
python3 "$WS/scripts/audit_r7.py" verify-mitigations "$OUT/Image" "$OUT/System.map" "$OUT"
python3 "$WS/scripts/audit_r7.py" compare "$OUT/r7.config" "$OUT/Image" "$OUT"
(cd "$OUT" && sha256sum Image > Image.sha256)
echo "IMG_SIZE=$(stat -c%s "$OUT/Image")" >> "$GITHUB_ENV"
