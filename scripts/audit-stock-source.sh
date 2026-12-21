#!/usr/bin/env bash
# Reject the Mahiro-only scheduler/governor/driver additions. The build uses
# common from the selected upstream Android ACK manifest, so no custom tree is
# fetched or surgically edited.
set -euo pipefail

SRC="${1:?usage: audit-stock-source.sh <kernel-src>}"
COMMON="$SRC/common"
[ -d "$COMMON/kernel/sched" ] || { echo "[source-audit][FATAL] kernel/sched missing" >&2; exit 1; }
[ -d "$COMMON/drivers" ] || { echo "[source-audit][FATAL] drivers missing" >&2; exit 1; }

if find "$COMMON/kernel/sched" -type f \
    \( -iname '*bore*' -o -iname '*poc_selector*' -o -iname '*reflex*' \) -print -quit | grep -q .; then
  echo "[source-audit][FATAL] BORE/POC/Reflex scheduler file detected" >&2
  exit 1
fi

if grep -RIlE '(^|[^[:alnum:]_])(SCHED_BORE|POC_SELECTOR|[[:alnum:]_]*REFLEX[[:alnum:]_]*)([^[:alnum:]_]|$)' \
    "$COMMON/kernel/sched" "$COMMON/arch/arm64/configs" "$COMMON/drivers/cpufreq" 2>/dev/null; then
  echo "[source-audit][FATAL] BORE/POC/Reflex config or scheduler code detected" >&2
  exit 1
fi

if find "$COMMON/drivers" -type f \
    \( -iname '*oplus*' -o -iname '*oneplus*' -o -iname '*reflex*' \) -print -quit | grep -q .; then
  echo "[source-audit][FATAL] Oplus/OnePlus/Reflex driver file detected" >&2
  exit 1
fi
if grep -RIlE '(^|[^[:alnum:]_])(OPLUS|ONEPLUS|[[:alnum:]_]*REFLEX[[:alnum:]_]*)([^[:alnum:]_]|$)' \
    "$COMMON/drivers" 2>/dev/null; then
  echo "[source-audit][FATAL] Oplus/OnePlus/Reflex driver reference detected" >&2
  exit 1
fi

echo "[source-audit][ok] stock ACK common has no BORE, POC Selector, Reflex Governor, or Oplus/OnePlus drivers"
