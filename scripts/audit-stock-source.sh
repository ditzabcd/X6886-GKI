#!/usr/bin/env bash
# Verify the source-fork commit already contains the requested source-level
# removals and the pinned VoidZMount integration. Do not mutate source here.
set -euo pipefail

SRC="${1:?usage: audit-stock-source.sh <kernel-src>}"
COMMON="$SRC/common"
[ -d "$COMMON/kernel/sched" ] || { echo "[source-audit][FATAL] kernel/sched missing" >&2; exit 1; }
[ -d "$COMMON/drivers" ] || { echo "[source-audit][FATAL] drivers missing" >&2; exit 1; }

if find "$COMMON/kernel/sched" -type f \
    \( -iname '*bore*' -o -iname '*poc_selector*' \) -print -quit | grep -q .; then
  echo "[source-audit][FATAL] BORE/POC scheduler file detected" >&2
  exit 1
fi

if grep -RInEi --exclude-dir=.git --exclude-dir=.github \
    'CONFIG_SCHED_BORE|SCHED_BORE|sched_bore|bore\.o|bore\.c|CONFIG_SCHED_POC_SELECTOR|sched_poc_selector|poc_selector' "$COMMON"; then
  echo "[source-audit][FATAL] BORE/POC source or config reference detected" >&2
  exit 1
fi

if find "$COMMON/drivers" -type f -print | \
    grep -iE '(^|/|[-_.])(oplus|oneplus)(/|[-_.]|$)' -q; then
  echo "[source-audit][FATAL] Oplus/OnePlus driver file detected" >&2
  exit 1
fi
if grep -RInEi --exclude-dir=.git 'CONFIG_CPU_FREQ_GOV_REFLEX|CPU_FREQ_GOV_REFLEX|cpufreq_reflex|reflex_governor' "$COMMON/drivers"; then
  echo "[source-audit][FATAL] Reflex CPU governor source or config reference detected" >&2
  exit 1
fi

if find "$COMMON/fs" -mindepth 1 -maxdepth 1 \
    \( -iname '*nomount*' -o -iname 'nomount' \) -print -quit | grep -q .; then
  echo "[source-audit][FATAL] standalone NoMount filesystem source detected" >&2
  exit 1
fi
if grep -nEi 'CONFIG_NOMOUNT|source[[:space:]]+"?fs/nomount|obj-.*nomount' \
    "$COMMON/fs/Kconfig" "$COMMON/fs/Makefile"; then
  echo "[source-audit][FATAL] standalone NoMount is wired into fs Kconfig/Makefile" >&2
  exit 1
fi

for f in Kconfig Makefile voidzmount.c voidzmount.h; do
  [ -f "$COMMON/fs/voidzmount/$f" ] || { echo "[source-audit][FATAL] VoidZMount $f missing" >&2; exit 1; }
done
grep -q 'obj-$(CONFIG_VOIDZMOUNT) += voidzmount/' "$COMMON/fs/Makefile" \
  || { echo "[source-audit][FATAL] VoidZMount missing from fs/Makefile" >&2; exit 1; }
grep -q 'source "fs/voidzmount/Kconfig"' "$COMMON/fs/Kconfig" \
  || { echo "[source-audit][FATAL] VoidZMount missing from fs/Kconfig" >&2; exit 1; }

echo "[source-audit][ok] clean Mahiro fork: no BORE/POC, Reflex governor, Oplus drivers, or NoMount; VoidZMount is source-integrated"
