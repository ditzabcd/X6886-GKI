#!/usr/bin/env bash
# Same workspace-root setup/layout and linkage patch as Mahiro r7.
set -euo pipefail
[ "${GITHUB_ACTIONS:-}" = true ] || { echo 'CI only'; exit 1; }
SRC="${1:?kernel workspace required}"
WS="${GITHUB_WORKSPACE:?}"
cd "$SRC"
curl -fLSs --retry 5 --retry-delay 5 --retry-all-errors \
  https://raw.githubusercontent.com/KernelSU-Next/KernelSU-Next/dev/kernel/setup.sh | bash -s dev
KSU_DIR="$SRC/KernelSU-Next"
KBUILD="$KSU_DIR/kernel/Kbuild"
test -f "$KBUILD"
test -L "$SRC/common/drivers/kernelsu"
[ "$(realpath "$SRC/common/drivers/kernelsu")" = "$KSU_DIR/kernel" ]
if [ -f "$KSU_DIR/.git/shallow" ]; then
  git -C "$KSU_DIR" fetch --unshallow --tags origin || true
fi
count=$(git -C "$KSU_DIR" rev-list --count HEAD)
tag=$(git -C "$KSU_DIR" describe --tags --abbrev=0 2>/dev/null || echo v0.0.1)
sed -i "s/^KSU_VERSION_FALLBACK := 1$/KSU_VERSION_FALLBACK := $((30000 + count))/" "$KBUILD"
sed -i "s/^KSU_VERSION_TAG_FALLBACK := v0.0.1$/KSU_VERSION_TAG_FALLBACK := $tag/" "$KBUILD"
sed -i 's/$(error "KernelSU requires either CONFIG_KPROBES=y or CONFIG_KSU_SUSFS=y")/$(warning "KernelSU requires either CONFIG_KPROBES=y or CONFIG_KSU_SUSFS=y")/' "$KBUILD"
hide_file="$KSU_DIR/kernel/feature/selinux_hide.c"
test -f "$hide_file"
if grep -q '^static DEFINE_MUTEX(selinux_hide_mutex)' "$hide_file" \
   && grep -q '^static bool ksu_selinux_hide_enabled' "$hide_file" \
   && grep -q '^static bool ksu_selinux_hide_running' "$hide_file"; then
  echo 'KSU linkage already static upstream'
elif patch -p0 --forward --dry-run "$hide_file" < "$WS/scripts/patches/kernelsu-static.patch"; then
  patch -p0 --forward "$hide_file" < "$WS/scripts/patches/kernelsu-static.patch"
elif grep -q '^static int security_context_to_sid_with_policy' "$hide_file"; then
  echo 'KSU linkage patch already present'
else
  echo 'Unexpected KSU linkage; refusing to continue'; exit 1
fi
