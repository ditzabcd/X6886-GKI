# Extreme lightweight list — status pada build kernel X6886

Tanggal: 20 Desember 2026. Acuan device live: XOS 16
`X6886-16.3.0.165SP09(OP007PF001AZ)`, slot `_b`, kernel
`6.12.58-android16-Voltaz-Stable-Low-MitOff-4k` (rename dari `STABLE` ke
`Stable`). Build aktif memakai LTO `none` (proven boot, paling cepat); LTO
`thin` dicoba 20 Des dan gagal karena `CONFIG_RUST` bergantung pada `!LTO` saat
`DEBUG_INFO_BTF=y` -> `rust_binder.ko` tidak dibangun. Nama kernel
`6.12.58-android16-Voltaz-Stable-Low-MitOff-4k` dan ZIP
`Voltaz-Stable-Low-MitOff-root-r<run>-X6886-slotB.zip`.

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
| zram algorithm | lz4 | `[lzo-rle] lzo lz4 zstd` (aktif lzo-rle) | beda; ditambahkan di build baru: default kernel LZ4 (`CONFIG_ZRAM_DEF_COMP_LZ4=y`) |
| zram writeback | disabled | `backing_dev` none | cocok |
| vm.swappiness | 45 | 45 | cocok |
| vm.page-cluster | 0 | 0 | cocok |
| vm.vfs_cache_pressure | 100 | 100 | cocok |
| vm.dirty_background_ratio | 5 | 10 | beda; ditambahkan di build baru: default kernel source 5 (`mm/page-writeback.c`) |
| vm.dirty_ratio | 15 | 20 | beda; ditambahkan di build baru: default kernel source 15 (`mm/page-writeback.c`) |
| vm.dirty_expire_centisecs | 3000 | 3000 | cocok |
| vm.dirty_writeback_centisecs | 500 | 500 | cocok |
| vm.compaction_proactiveness | 0 | 20 | beda; ditambahkan di build baru: default kernel source 0 (`mm/compaction.c`) |
| TCP congestion default | bbr | `cubic` default kernel (BBR built-in `CONFIG_TCP_CONG_BBR=y`; vendor init menulis `bic` tapi `CONFIG_TCP_CONG_BIC` tidak ada) | ditambahkan di build baru: default kernel BBR (`CONFIG_DEFAULT_BBR=y`, `CONFIG_DEFAULT_TCP_CONG="bbr"`) |
| governor | schedutil | `schedutil` (available: sugov_ext conservative powersave performance schedutil) | cocok |
| thermal | preserve | thermal_zone/cooling_device utuh | tidak diubah |
| lto | none | live `CONFIG_LTO_NONE=y` | `thin` gagal build (RUST+BTF), kembali ke `none` yang terbukti boot |
| mitigations | preserve current | `cpu_mitigations=0` (MitOff) live | dipertahankan |
| wifi/hotspot | preserve | `rfkill/cfg80211/mac80211/wlan_drv_gen4m_6789` live | fix `protected_symbol_exports_count=0` |
| kernel config | preserve GKI/KSU | config identik baseline; `CONFIG_VOIDZMOUNT=y` | cocok |

## Yang diterapkan di kernel CI

- Nama project/kernel: `Voltaz-Stable-Low`; kernel release
  `6.12.58-android16-Voltaz-Stable-Low-MitOff-4k` (pola `-4k`).
- LTO `none` di workflow + preflight (opsi `thin` ditolak cepat); `check_config.sh`
  memverifikasi pilihan LTO sesuai input dan hanya mengizinkan baris LTO yang
  berbeda dari baseline, config lain tetap harus identik kecuali delta
  zram/TCP di bawah. Catatan: `none` paling cepat/hemat RAM; `thin` lebih cepat/
  hemat daripada `full`, tetapi tidak didukung bersama RUST+BTF di ACK ini.
- MitOff (`cpu_mitigations=0`) dan fix WiFi/hotspot
  (`protected_symbol_exports_count=0`) tetap diterapkan seperti build yang
  terbukti boot.
- VoidZMount built-in (`CONFIG_VOIDZMOUNT=y`), ramdisk KernelSU sama
  (`7ced5140…`), ZIP dd slot `_b` dengan nomor build otomatis `r<run_number>`.
- Release otomatis bernomor: tag `build-r<run_number>.<attempt>-<timestamp>`,
  judul `Voltaz-Stable-Low build #<run_number>`.

## Yang belum diterapkan / batas

- Build baru (setelah run #18 dibatalkan) menerapkan 4 item yang sebelumnya
  beda + default TCP BBR:
  - config fragment: `CONFIG_ZRAM_DEF_COMP_LZ4=y`, `CONFIG_ZRAM_DEF_COMP="lz4"`,
    `CONFIG_DEFAULT_BBR=y`, `CONFIG_DEFAULT_TCP_CONG="bbr"`.
  - source patch `scripts/patch_vm_defaults.py`: `dirty_background_ratio=5`,
    `vm_dirty_ratio=15`, `sysctl_compaction_proactiveness=0`; diverifikasi
    ulang dari `Image` + `System.map` setelah build.
  - gate `scripts/check_config.sh` mengizinkan hanya delta tersebut + LTO, dan
    preflight mewajibkan semuanya.
- Catatan runtime: vendor `init.mt6789.rc` menulis `comp_algorithm lz4` dan
  `init.rc` menulis `dirty_background_ratio 5` hanya saat `ro.config.low_ram=true`;
  `networksetting.rc` menulis `tcp_congestion_control bic` tetapi BIC tidak
  di-build (`# CONFIG_TCP_CONG_BIC is not set`) sehingga default kernel BBR
  yang berlaku. Belum diuji di HP sampai pengguna flash + lapor.
- Optimisasi CPU/scheduler/thermal/workqueue di level kernel source tidak
  ditambah; area itu vendor module/DT/userspace atau berisiko KMI/bootloop.
- Pengukuran idle power, RAM, suhu, dan responsiveness before/after belum
  dilakukan; tidak ada klaim peningkatan.
