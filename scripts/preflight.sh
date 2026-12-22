#!/usr/bin/env bash
set -euo pipefail
[ "${GITHUB_ACTIONS:-}" = true ] || { echo 'CI only'; exit 1; }
WS="${GITHUB_WORKSPACE:?}"
for f in scripts/build.sh scripts/package.sh scripts/setup-kernelsu.sh \
  scripts/prepare_mahiro.py scripts/audit_r7.py scripts/reference-r7.sh \
  scripts/patches/kernelsu-static.patch tests/test_mahiro_r7.py \
  VoidZMount/src/Kconfig VoidZMount/src/Makefile \
  VoidZMount/src/voidzmount.c VoidZMount/src/voidzmount.h; do
  test -s "$WS/$f" || { echo "Missing $f"; exit 1; }
done
python3 -B "$WS/tests/test_mahiro_r7.py"
bash -n "$WS/scripts/build.sh" "$WS/scripts/package.sh" \
  "$WS/scripts/setup-kernelsu.sh" "$WS/scripts/reference-r7.sh" "$WS/scripts/preflight.sh"
for tool in git repo python3 zip unzip bc bison flex make curl rsync patch perl; do
  command -v "$tool" >/dev/null || { echo "Missing $tool"; exit 1; }
done
avail=$(df -Pk "$HOME" | awk 'NR==2{print int($4/1024)}')
[ "$avail" -ge 40000 ] || { echo "Need 40000 MB, available $avail"; exit 1; }
mkdir -p "$WS/out"
echo 'Preflight OK: Mahiro r7 Normal / no BORE / VoidZMount replaces NoMount / actual-LTO audit'
