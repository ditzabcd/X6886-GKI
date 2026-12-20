# Extreme lightweight list — status pada build kernel X6886

Tanggal: 20 Desember 2026. Acuan device live: XOS 16
`X6886-16.3.0.165SP09(OP007PF001AZ)`, slot `_b`, kernel
`6.12.58-android16-Voltaz-Stable-Low-MitOff-4k` (rename dari `STABLE` ke
`Stable`). Build baru memakai LTO `thin` (permintaan pengguna 20 Des); nama
kernel menjadi `6.12.58-android16-Voltaz-Stable-Low-Thin-MitOff-4k` dan ZIP
`Voltaz-Stable-Low-Thin-MitOff-root-r<run>-X6886-slotB.zip`.

## Prinsip

- Config kernel tetap **IDENTIK** dengan `config/baseline-live.config` (gate
  `scripts/check_config.sh`); perubahan config sebelumnya terbukti bootloop
  (`INIT_ON_ALLOC` off) atau ditolak KMI (`SLUB_DEBUG`/`SCHEDSTATS` off).
- Tidak menambah sysctl/init/boot script baru di HP; nilai userspace yang
  berbeda dari list dilaporkan apa adanya, tidak diklaim diterapkan.
- Mitigasi: list bilang "preserve current mitigation settings" — setting live
  saat ini `cpu_mitigations=0` (MitOff) dipertahankan; `spectre_v2` live =
  `Mitigation: CSV2, but not BHB`.

## Audit live (read-only, 20 Des)

| Item | Target list | Live X6886 | Status |
| --- | --- | --- | --- |
| zram enabled | ya | `/sys/block/zram0/disksize` 2.147.483.648 B | cocok |
| zram size | 2048 MB | 2048 MB | cocok |
| zram algorithm | lz4 | `[lzo-rle] lzo lz4 zstd` (aktif lzo-rle) | beda; runtime userspace, tidak diubah |
| zram writeback | disabled | `backing_dev` none | cocok |
| vm.swappiness | 45 | 45 | cocok |
| vm.page-cluster | 0 | 0 | cocok |
| vm.vfs_cache_pressure | 100 | 100 | cocok |
| vm.dirty_background_ratio | 5 | 10 | beda; runtime sysctl, tidak diubah |
| vm.dirty_ratio | 15 | 20 | beda; runtime sysctl, tidak diubah |
| vm.dirty_expire_centisecs | 3000 | 3000 | cocok |
| vm.dirty_writeback_centisecs | 500 | 500 | cocok |
| vm.compaction_proactiveness | 0 | 20 | beda; runtime sysctl, tidak diubah |
| governor | schedutil | `schedutil` (available: sugov_ext conservative powersave performance schedutil) | cocok |
| thermal | preserve | thermal_zone/cooling_device utuh | tidak diubah |
| lto | none (awal); kini thin | live `CONFIG_LTO_NONE=y`; build baru `CONFIG_LTO_CLANG_THIN=y` | diubah ke thin atas permintaan pengguna; config lain tetap baseline |
| mitigations | preserve current | `cpu_mitigations=0` (MitOff) live | dipertahankan |
| wifi/hotspot | preserve | `rfkill/cfg80211/mac80211/wlan_drv_gen4m_6789` live | fix `protected_symbol_exports_count=0` |
| kernel config | preserve GKI/KSU | config identik baseline; `CONFIG_VOIDZMOUNT=y` | cocok |

## Yang diterapkan di kernel CI

- Nama project/kernel: `Voltaz-Stable-Low`; kernel release
  `6.12.58-android16-Voltaz-Stable-Low-MitOff-4k` (pola `-4k`).
- LTO default `thin` di workflow + preflight (opsi `none` tersedia); `check_config.sh`
  memverifikasi pilihan LTO sesuai input dan hanya mengizinkan baris LTO yang
  berbeda dari baseline, config lain tetap harus identik. Catatan: `none` tetap
  paling cepat/hemat RAM; `thin` lebih cepat/hemat daripada `full`, bukan
  dibanding `none`.
- MitOff (`cpu_mitigations=0`) dan fix WiFi/hotspot
  (`protected_symbol_exports_count=0`) tetap diterapkan seperti build yang
  terbukti boot.
- VoidZMount built-in (`CONFIG_VOIDZMOUNT=y`), ramdisk KernelSU sama
  (`7ced5140…`), ZIP dd slot `_b` dengan nomor build otomatis `r<run_number>`.
- Release otomatis bernomor: tag `build-r<run_number>.<attempt>-<timestamp>`,
  judul `Voltaz-Stable-Low build #<run_number>`.

## Yang belum diterapkan / batas

- zram algorithm `lz4`, `dirty_background_ratio=5`, `dirty_ratio=15`,
  `compaction_proactiveness=0` adalah setelan **userspace/runtime** (init/
  vendor/sysctl), bukan config kernel GKI. Tidak ditambahkan otomatis karena
  aturan "avoid duplicate or conflicting boot-time settings" dan tidak ada
  boot script/daemon baru; perlu modul/init terpisah jika mau.
- Optimisasi CPU/scheduler/thermal/workqueue di level kernel source tidak
  ditambah; area itu vendor module/DT/userspace atau berisiko KMI/bootloop.
- Pengukuran idle power, RAM, suhu, dan responsiveness before/after belum
  dilakukan; tidak ada klaim peningkatan.
