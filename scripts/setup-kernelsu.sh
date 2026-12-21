#!/usr/bin/env bash
# Install KernelSU Next into the synced kernel tree using the same setup path
# as Nyanmaru. This runs in GitHub Actions only; no local kernel build occurs.
set -euo pipefail

SRC="${1:?kernel tree root required}"
WS="${GITHUB_WORKSPACE:-$(pwd)}"
KSU_SETUP_URL="${KSU_SETUP_URL:-https://raw.githubusercontent.com/KernelSU-Next/KernelSU-Next/dev/kernel/setup.sh}"
KERNEL="$SRC/common"
[ -d "$KERNEL/drivers" ] || {
  echo "FATAL: common kernel tree missing at $KERNEL" >&2
  exit 1
}

cd "$KERNEL"
curl -fL --retry 5 --retry-delay 5 --retry-all-errors "$KSU_SETUP_URL" | bash -s dev

KSU_DIR="$KERNEL/KernelSU-Next"
KSU_KERNEL_DIR="$KSU_DIR/kernel"
[ -f "$KSU_KERNEL_DIR/Kbuild" ] || {
  echo "FATAL: KernelSU Next setup did not create KernelSU-Next/kernel" >&2
  exit 1
}

# KSU's upstream Kbuild guard assumes probes or SUSFS; this device uses the
# integrated KSU implementation without SUSFS-in-kernel. Match Nyanmaru's
# warning-only adjustment; the X6886 config/KMI checks stay enabled.
if grep -q 'KernelSU requires either CONFIG_KPROBES' "$KSU_KERNEL_DIR/Kbuild"; then
  sed -i 's/$(error "KernelSU requires either CONFIG_KPROBES=y or CONFIG_KSU_SUSFS=y")/$(warning "KernelSU requires either CONFIG_KPROBES=y or CONFIG_KSU_SUSFS=y")/' \
    "$KSU_KERNEL_DIR/Kbuild"
fi

hide_file="$KSU_KERNEL_DIR/feature/selinux_hide.c"
[ -f "$hide_file" ] || { echo "FATAL: KernelSU Next selinux_hide.c missing" >&2; exit 1; }
if ! grep -q '^static int security_context_to_sid_with_policy' "$hide_file"; then
  (cd "$(dirname "$hide_file")" && patch -p0 < "$WS/scripts/patches/kernelsu-static.patch")
fi

# Preserve Nyanmaru's version stamping convention without fetching full KSU
# history; the kernel integration itself remains from the setup script above.
if git -C "$KSU_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  count=$(git -C "$KSU_DIR" rev-list --count HEAD)
  tag=$(git -C "$KSU_DIR" describe --tags --abbrev=0 2>/dev/null || echo v0.0.1)
  sed -i "s/^KSU_VERSION_FALLBACK := 1$/KSU_VERSION_FALLBACK := $((30000 + count))/" "$KSU_KERNEL_DIR/Kbuild"
  sed -i "s/^KSU_VERSION_TAG_FALLBACK := v0.0.1$/KSU_VERSION_TAG_FALLBACK := $tag/" "$KSU_KERNEL_DIR/Kbuild"
  echo "KernelSU Next: commit=$(git -C "$KSU_DIR" rev-parse --short HEAD), count=$count, tag=$tag"
else
  echo "KernelSU Next setup source is not a git checkout; version stamping skipped"
fi

grep -q '^CONFIG_KSU=y$' "$KERNEL/arch/arm64/configs/gki_defconfig" \
  && echo "[=] gki_defconfig already enables KSU" \
  || echo "[+] CONFIG_KSU=y will be supplied via X6886 pre-defconfig fragment"
