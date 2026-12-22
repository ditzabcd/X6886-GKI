#!/usr/bin/env bash
# Exact known-booting artifact; all downloads happen on the Actions runner.
set -euo pipefail
[ "${GITHUB_ACTIONS:-}" = true ] || { echo 'CI only'; exit 1; }
WS="${GITHUB_WORKSPACE:?}"
OUT="$WS/out"
curl -fL --retry 3 \
  https://github.com/usermahiro/GKI_KernelSU_SUSFS/releases/download/r7/AK3-6.12.58-Nyanmaru-20261221-1742.zip \
  -o "$OUT/.r7-reference.zip"
python3 "$WS/scripts/audit_r7.py" reference "$OUT/.r7-reference.zip" "$OUT"
rm "$OUT/.r7-reference.zip"
