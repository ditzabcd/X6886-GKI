# Audit read-only: Voltaz-STABLE-Low (X6886, android16-6.12)

Tanggal: 19 Desember 2026. Sifat: audit konfigurasi + batas nyata build GKI.
Tidak ada perubahan source kernel upstream; semua perubahan hanya lewat
`pre_defconfig_fragments` (`config/lightweight.fragment`) + cmdline boot image.

## 0. Metode dan bukti

- Konfigurasi final build sebelumnya diekstrak dari IKCFG di `Image`
  (8086 baris, `CONFIG_MODULE_SIG_PROTECT=y`, `CONFIG_LOCALVERSION="-4k"`).
- 186 modul vendor (`.ko`) dari HP ditarik dan dibaca tabel symbol-nya:
  3034 undefined symbol unik (`/tmp/opencode/undef.txt`).
- Referensi symbol per fitur dihitung dari tabel itu (bukan asumsi).
- Bukti runtime WiFi: kernel dengan `protected_symbol_exports_count=0`
  berhasil memuat `rfkill`, `cfg80211`, `mac80211`, `wlan_drv_gen4m_6789`
  dan terhubung ke AP (SSID `DIOR BUAH 4G`, IP 192.168.1.34).

## 1. Batas arsitektur (temuan terpenting)

Yang kita build hanya **GKI core** (`//common:kernel_aarch64`). Semua item
roadmap yang menyangkut perilaku perangkat di bawah ini **tidak ada di binary
kita**, melainkan di modul vendor prebuilt + DTB/DTBO + userspace:

| Roadmap | Lokasi sebenarnya | Bisa kita ubah? |
| --- | --- | --- |
| §1 CPUFreq/schedutil/EAS/uclamp | modul vendor MTK + DTBO | Tidak (prebuilt) |
| §3 runtime PM/regulator/interconnect | modul vendor + DTBO | Tidak |
| §4 thermal framework MTK | modul vendor (`mtk_thermal*`, `thermal_*`) | Tidak |
| §5 Mali GPU/devfreq | modul vendor (`ged_*`, `mtk_gpu*`) | Tidak |
| §8 UFS/block tuning | modul vendor + fstab | Tidak (runtime saja) |
| §9 WiFi/modem/BT PM | modul vendor (mis. `wlan_drv_gen4m_6789`) | Tidak |

Konsekuensi: perubahan yang bisa kita lakukan dan **terukur** adalah
(a) konfigurasi GKI, (b) cmdline kernel, (c) nama/vermagic. Klaim tuning
scheduler/thermal/GPU dari sisi kita akan hoaks; itu tidak di binary ini.

## 2. Konfigurasi yang dikunci (tidak boleh dimatikan)

Bukti dari 3034 undefined symbol modul vendor:

- `CONFIG_DEBUG_FS` → 10 symbol `debugfs_*` (`debugfs_create_file`, `debugfs_remove`, …)
- `CONFIG_FTRACE` + `CONFIG_TRACEPOINTS` → 41 symbol `trace_*`
- `CONFIG_BPF_SYSCALL`/JIT → 13 symbol `bpf_*` (`bpf_trace_run2..12`)
- `CONFIG_PERF_EVENTS` → 29 symbol `perf_*`
- `CONFIG_SCHED_DEBUG` → `sched_feat_keys` dipakai modul MTK (scheduler vendor)
- `CONFIG_KPROBES`/`CONFIG_KALLSYMS` → dipakai KernelSU Next LKM
- `CONFIG_MEMCG` + `CONFIG_PSI` → dipakai userspace Android (lmkd/cgroup)
- `CONFIG_THERMAL`, `CONFIG_CPU_FREQ`, `CONFIG_CPU_IDLE`, `CONFIG_PM_SLEEP`,
  `CONFIG_PM_GENERIC_DOMAINS`, `CONFIG_ENERGY_MODEL`, `CONFIG_UCLAMP_TASK`
  → pondasi yang dipakai modul vendor; mematikannya = device mati
- `CONFIG_SLUB_DEBUG` → **terbukti gagal** `kmi_symbol_list_strict_mode`
  (get_each_kmemcache_object, get_slabinfo, get_track)
- `CONFIG_PRINTK` → tetap (panic/watchdog report wajib hidup)

## 3. Konfigurasi yang diubah (dan alasannya)

| Opsi | Nilai baru | Alasan | Risiko |
| --- | --- | --- | --- |
| `MODULE_SIG_PROTECT_LIST` | `""` | WiFi/hotspot mati: `rfkill: exports protected symbol rfkill_alloc` → `EACCES` | Modul tak terverifikasi boleh export symbol protected; `MODULE_SIG_FORCE` sudah off, device unlocked |
| `INIT_ON_ALLOC_DEFAULT_ON` | off | memset tiap alokasi = biaya hot path allocator | Info leak lokal jika ada bug uninit-read |
| `KFENCE` | off | hook sampling di alloc/free (debug) | Kehilangan deteksi UAF sampling |
| `SCHEDSTATS` | off | akuntansi di `update_curr()` | `/proc/schedstat` kosong (ROM nolog, tak terbaca siapa pun) |
| `PM_DEBUG` | off | file debugfs PM (debug) | Tidak ada |

Yang **tidak** diubah walau terlihat menggoda: `SLUB_DEBUG`, `SCHED_DEBUG`,
`PAGE_OWNER`, `SHUFFLE_PAGE_ALLOCATOR` — keuntungan marginal, risiko KMI /
kompatibilitas modul tidak sepadan.

## 4. Logging (§6)

- Kernel tidak bisa "log-off" total: `PRINTK` wajib untuk panic/watchdog.
- Yang dilakukan: `quiet loglevel=0` di cmdline (console hanya KERN_EMERG),
  plus `DYNAMIC_DEBUG`/`FUNCTION_TRACER`/`FTRACE_SYSCALLS` sudah off sejak awal.
- `DEBUG_FS` dan `TRACEPOINTS` tetap hidup karena dipakai modul vendor; trafik
  nol selama tidak ada yang membuka/mengaktifkan.
- Di level ROM log sudah mati total (logd/dmesg/traced dihapus dari
  `system_b`/`system_ext_b`/`vendor_b` nolog).

## 5. Perubahan yang diterapkan pada build

1. `config/lightweight.fragment` — 5 delta di §3 (WiFi fix wajib ikut).
2. `anykernel/anykernel.sh` — `kernel.string=Voltaz-STABLE-Low`, plus
   `patch_cmdline mitigations=off`, `quiet`, `loglevel=0` (ramdisk & vendor_boot
   tidak disentuh, KernelSU Next tetap).
3. `scripts/rename_kernel.py` — ganti `utsname.release` (65 byte, NUL-padded)
   jadi `Voltaz-STABLE-Low-4k`; `VERMAGIC_STRING` dibiarkan supaya cek vermagic
   modul vendor tidak berubah.
4. Packaging tetap AnyKernel3 (flashable dari recovery/TWRP) + `boot_b.img`
   untuk jalur fastboot.

## 6. Validasi yang disepakati

Build: kompilasi sukses + `kmi_symbol_list_strict_mode` lolos.
HP (setelah flash): `uname -r` = `Voltaz-STABLE-Low-4k`; `cat /proc/cmdline`
memuat `mitigations=off quiet loglevel=0`; WiFi + hotspot; `lsmod` memuat
`rfkill/cfg80211/mac80211/wlan_drv_gen4m_6789`; KernelSU `su` + modul jalan;
charger/baterai terbaca; thermal throttling tetap aktif; suspend/resume normal.

Rollback: `X6886_16/backup-boot-20261219-pre-voltaz/boot_b.img` (fastboot) atau
zip kernel sebelumnya di TWRP.
