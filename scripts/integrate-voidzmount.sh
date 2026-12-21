#!/usr/bin/env bash
# Tempel source VoidZMount ke dalam pohon kernel ACK (setara `setup.sh --local`,
# tapi tanpa symlink keluar workspace supaya aman di runner CI).
# Tidak mengubah satu baris pun voidzmount.c / voidzmount.h.
set -euo pipefail

SRC="${1:?kernel tree root}"
VZM="${2:?VoidZMount kernel/src dir}"

FS="$SRC/common/fs"
[ -d "$FS" ] || { echo "FATAL: $FS tidak ada"; exit 1; }
for f in Kconfig Makefile voidzmount.c voidzmount.h; do
  [ -f "$VZM/$f" ] || { echo "FATAL: $VZM/$f tidak ada"; exit 1; }
done

mkdir -p "$FS/voidzmount"
changed=0
for f in Kconfig Makefile voidzmount.c voidzmount.h; do
  if ! cmp -s "$VZM/$f" "$FS/voidzmount/$f" 2>/dev/null; then
    cp "$VZM/$f" "$FS/voidzmount/$f"
    changed=1
  fi
done
if [ "$changed" = 1 ]; then
  echo "[+] fs/voidzmount disalin/diperbarui"
else
  echo "[=] fs/voidzmount sudah identik (mtime dipertahankan)"
fi

if ! grep -q 'CONFIG_VOIDZMOUNT' "$FS/Makefile"; then
  printf '\nobj-$(CONFIG_VOIDZMOUNT) += voidzmount/\n' >> "$FS/Makefile"
  echo "[+] fs/Makefile diupdate"
fi

if ! grep -q 'source "fs/voidzmount/Kconfig"' "$FS/Kconfig"; then
  awk '
    /^endmenu/ { last = NR }
    { line[NR] = $0 }
    END {
      for (i = 1; i <= NR; i++) {
        if (i == last) print "source \"fs/voidzmount/Kconfig\""
        print line[i]
      }
    }
  ' "$FS/Kconfig" > "$FS/Kconfig.tmp" && mv -f "$FS/Kconfig.tmp" "$FS/Kconfig"
  echo "[+] fs/Kconfig diupdate"
fi

grep -n 'voidzmount' "$FS/Makefile" "$FS/Kconfig"
