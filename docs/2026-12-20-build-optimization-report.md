# Voltaz-STABLE-Low — build system & kernel optimization report

Tanggal: 20 Desember 2026
Repo: `ditzabcd/X6886-GKI` (private), branch `main`
Target: Infinix Hot 60 Pro+ X6886, XOS 16, GKI `android16-6.12`, sublevel 58

## 1. Files inspected

- `.github/workflows/build.yml`
- `scripts/build.sh`, `scripts/preflight.sh`, `scripts/package.sh`,
  `scripts/check_config.sh`, `scripts/rename_kernel.py`,
  `scripts/patch_protected.py`, `scripts/patch_mitigations.py`,
  `scripts/integrate-voidzmount.sh`, `scripts/ikconfig.py`
- `config/lightweight.fragment`, `config/aggressive.fragment`,
  `config/baseline-live.config`
- `anykernel/anykernel.sh`, `VoidZMount/src/*`
- `packaging/update-binary`, `packaging/updater-script`
- `boot-base/header.bin`, `boot-base/ramdisk-ksu.lz4`
- Referensi lokal: `/home/ditz/X6886_16/` (image live, backup, ZIP),
  `/home/ditz/X6886TWRP/vendor_boot-XOS16.3.0.1-X6886.img` (tidak diubah)
- Log run sebelumnya: `50501553520`, `50631313839`

## 2. Files modified

- `.github/workflows/build.yml`: tambah cache incremental kleaf `--cache_dir`
  (restore/save + statistik hit/size), upload `boot_b.img` + `bazel.log`,
  ringkasan ZIP flashable.
- `scripts/build.sh`: pakai `--cache_dir` di semua percobaan
  `--config=fast`; cache disimpan di `kleaf-cache` (di luar `kernel-src`).
- `scripts/preflight.sh`: guard `cache_dir` dan packaging dd.
- `scripts/package.sh`: ZIP dd slot B (satu-satunya custom flashable recovery;
  AK3 dihapus karena recovery X6886 tidak punya `magiskboot`).
- `README.md`: dokumentasi build/cache/paket terbaru.

## 3. Files added / removed

Ditambah:
- `scripts/patch_mitigations.py`
- `scripts/mk_boot_img.py`
- `packaging/update-binary`, `packaging/updater-script`
- `boot-base/header.bin`, `boot-base/ramdisk-ksu.lz4`
- `docs/2026-12-20-build-optimization-report.md` (dokumen ini)

Dihapus: tidak ada file sumber yang dihapus. Packaging AnyKernel3 lama diganti
menjadi paket sekunder; jalur utama adalah ZIP dd `boot_b` slot B.

## 4. Build bottlenecks identified

1. **Sync source ~7–8 menit** saat cache source miss (run 50501553520:
   14:56:58 → 15:04:19). Cache source sekarang tersedia (`acksrc-*`).
2. **Compile kernel ~29 menit** (run 50501553520: `COMPILE_SEC=1740`).
   Penyebab utama: kleaf membangun kernel dalam satu action `local`; cache
   `~/.bazel_disk_cache` hanya ~11 MB dan tidak menyimpan objek kernel.
3. **`kernel-src/out` dihapus sebelum cache source disimpan**, sehingga cache
   `$OUT_DIR` kleaf (`--config=fast`/`--config=local`) tidak pernah terbawa.
4. Packaging lama ~5 detik (bukan bottleneck).

## 5. Cache implementation

- **Cache source**: `actions/cache` untuk `kernel-src` (key `acksrc-*`).
- **Cache incremental kleaf**: `scripts/build.sh` sekarang meneruskan
  `--cache_dir="$KLEAF_CACHE_DIR"` (`$WORKSPACE/kleaf-cache`, di luar
  `kernel-src`) ke `tools/bazel build --config=fast`. Kleaf menyimpan `$OUT_DIR`
  per konfigurasi di direktori ini dan memakai ulang objek yang tidak berubah.
- Workflow melakukan restore/save `kleaf-cache` dengan key yang memuat:
  `ack_ref`, `lto`, `debug_info`, hash `scripts/build.sh`,
  `scripts/integrate-voidzmount.sh`, `scripts/rename_kernel.py`,
  `scripts/patch_protected.py`, `scripts/patch_mitigations.py`,
  `config/lightweight.fragment`, `VoidZMount/src/**`; restore key fallback per
  `ack_ref`/`lto`/`debug_info`.
- Cache bazel disk cache tetap dipertahankan (kecil), dengan statistik ukuran.
- Catatan ccache: kleaf memakai `LLVM=1` dan action kernel lokal; ccache tidak
  diinterpose karena tidak ada hook resmi di kleaf dan berisiko merusak
  hermeticity. Pengganti yang didesain kleaf adalah `--cache_dir` di atas.
- Belum ada pengukuran warm build setelah perubahan ini; angka akan diisi
  setelah run CI berikutnya selesai.

## 6. Build-time measurements

| Run | Perubahan | Source sync | Compile | Package | Total |
| --- | --- | --- | --- | --- | --- |
| `50501553520` | cold source cache, tanpa kleaf cache | ~7m21s | 1740s (~29m) | 5s | ~36m |
| `50631313839` | source cache, tweak MitOff + ZIP dd, tanpa kleaf cache | cache hit | belum selesai saat laporan | - | - |
| run berikutnya | tambah cache `kleaf-cache` | cache hit | belum diukur | belum diukur | belum diukur |

Target warm build ~10 menit belum diklaim; menunggu bukti run CI.

## 7. Kernel configuration changes

- Config kernel **tidak diubah dari baseline live** (`config/baseline-live.config`,
  diekstrak dari kernel yang terbukti boot). `config/lightweight.fragment`
  hanya `CONFIG_VOIDZMOUNT=y`; `scripts/check_config.sh` menggagalkan build
  kalau ada beda config selain versi toolchain/nama.
- Alasan: perubahan config sebelumnya terbukti gagal:
  - `INIT_ON_ALLOC_DEFAULT_ON` off → bootloop di HP.
  - `MODULE_SIG_PROTECT_LIST=""` → tidak diterapkan kleaf / risiko WiFi.
  - `KFENCE` off, `PM_DEBUG` off → ditolak kleaf (nilai dipatok).
  - `SCHEDSTATS` off → KMI strict gagal.
  - `SLUB_DEBUG` off → KMI strict gagal.
- Tweak kernel-side yang terbukti dan dipakai (biner, bukan config):
  - `cpu_mitigations` 1(AUTO) → 0(OFF) via `scripts/patch_mitigations.py`
    (MitOff).
  - `protected_symbol_exports_count` 590 → 0 via
    `scripts/patch_protected.py` (WiFi/hotspot).
  - VoidZMount built-in (`CONFIG_VOIDZMOUNT=y`).
  - Nama kernel `6.12.58-android16-Voltaz-STABLE-Low-MitOff-4k` (pola `-4k`).
- Tidak menonaktifkan thermal protection, watchdog, LMKD, memory safety, atau
  interface GKI/MediaTek.

## 8. Wi-Fi and hotspot audit

- Gejala WiFi mati pada build ACK: `CONFIG_MODULE_SIG_PROTECT=y` menolak modul
  vendor yang meng-export symbol protected (`rfkill: exports protected symbol
  rfkill_alloc`), `insmod` EACCES, rantai `rfkill → cfg80211 → mac80211 →
  wlan_drv_gen4m_6789` mati.
- Fix yang dipakai: nolkan `protected_symbol_exports_count` di Image (bukan
  ubah config). Terbukti di HP: `rfkill`, `cfg80211`, `mac80211`,
  `wlan_drv_gen4m_6789` termuat; WiFi + hotspot berfungsi (konfirmasi
  pengguna/uji live sebelumnya).
- Hotspot/SoftAP memakai rantai driver yang sama; tidak ada komponen
  networking yang dihapus/dimatikan. Build CI baru tetap wajib diverifikasi
  di HP setelah flash.

## 9. Custom flashable recovery packaging

- Satu-satunya paket flashable: `Voltaz-STABLE-Low-MitOff-root-X6886-slotB.zip`
  — installer recovery `dd` `boot_b.img` ke `/dev/block/by-name/boot_b`, cek
  slot `_b` dan ukuran eksak. Dipilih karena recovery X6886 tidak punya
  `magiskboot` (AnyKernel3 tidak bisa jalan).
- `boot_b.img` dirakit `scripts/mk_boot_img.py`: header v4 + kernel LZ4-legacy
  (`02214c18`) + ramdisk KernelSU page-aligned (`0x12ea000`), kernel bernama
  `6.12.58-android16-Voltaz-STABLE-Low-MitOff-4k`. Diverifikasi lokal identik
  byte-per-byte dengan image live yang terbukti boot + root
  (`bf313e97b0af7248b7ba40c8e1d2b1448d900241999a155b5d5ac7e039cdc27d`).
- Paket AnyKernel3 sekunder dihapus dari `scripts/package.sh`; `anykernel/`
  hanya dipertahankan sebagai referensi dan tetap dicek preflight (tanpa
  `patch_cmdline`).
- Validasi paket: `unzip -t`, daftar entri wajib (`META-INF/.../update-binary`,
  `updater-script`, `boot_b.img`), hash `boot_b.img` di ZIP = hash
  `out/boot_b.img`, SHA-256 semua artifact. Packaging gagal tidak meng-upload
  artifact/release.

## 10. Flashable ZIP output location

Artifact CI (setelah run sukses):
- `out/Voltaz-STABLE-Low-MitOff-root-X6886-slotB.zip` (+ `.sha256`)
- `out/Voltaz-STABLE-Low-6.12.58-android16-6.12.zip` (+ `.sha256`)
- `out/boot_b.img` (+ `.sha256`), `out/Image` (+ `.sha256`), `out/System.map`,
  `out/bazel.log`

Lokal uji packaging (bukan hasil CI final):
- `/tmp/opencode/pkgtest/out/Voltaz-STABLE-Low-MitOff-root-X6886-slotB.zip`
- `boot_b.img` SHA-256 `bf313e97b0af7248b7ba40c8e1d2b1448d900241999a155b5d5ac7e039cdc27d`

## 11. Checksum output

- `boot_b.img` uji lokal: `bf313e97b0af7248b7ba40c8e1d2b1448d900241999a155b5d5ac7e039cdc27d`
  (identik dengan `X6886_16/boot_b_voltaz_mitoff_rootfix.img` live).
- ZIP flashable: checksum dibuat otomatis per build dan diunggah sebagai
  `*.sha256`; nilai final menunggu artifact run CI.

## 12. Tests passed and failed

Passed (host):
- `bash -n` untuk `scripts/build.sh`, `scripts/preflight.sh`,
  `scripts/package.sh`.
- `scripts/preflight.sh` dengan stub `bc`/`rsync` lokal: semua guard lulus.
- `scripts/mk_boot_img.py` dengan `Image` MitOff menghasilkan `boot_b.img`
  byte-identik dengan image live `bf313e97…`; cpio ramdisk valid (`070701`,
  `init`, `kernelsu.ko`, `ksu_config`).
- `scripts/package.sh` lokal: ZIP dd valid, ukuran eksak `20336640`, hash
  `boot_b.img` di ZIP cocok, nama ZIP `Voltaz-STABLE-Low-MitOff-root-X6886-slotB.zip`
  (tidak tertimpa env `NAME`).
- Local package test (setelah perubahan cache belum dijalankan di CI).

Belum diuji / gagal:
- Warm build dengan `kleaf-cache` belum diukur sampai run CI baru selesai.
- Artifact kernel hasil CI baru belum di-flash/diuji di HP.
- WiFi/hotspot pada build CI baru belum diverifikasi ulang di HP (modul live
  sebelumnya sudah terbukti; jangan klaim sampai dicek pasca-flash).
- Recovery X6886 tidak mendukung AnyKernel3 (`magiskboot` tidak ada) — maka
  dipakai ZIP dd, bukan bug.

## 13. Remaining risks and unverified hardware behavior

- Perubahan workflow/cache belum tervalidasi end-to-end sampai run CI baru
  selesai; kalau cache `kleaf-cache` terlalu besar untuk kuota GitHub Actions,
  save akan gagal (ditandai `continue-on-error`, build tetap jalan).
- Warm build ~10 menit belum terbukti; angka aktual akan dicatat.
- Kernel hasil compile CI adalah build baru (bukan byte-identik dengan kernel
  live yang sudah terbukti boot) meskipun config/tweak/nama sama; wajib uji
  boot + root + WiFi/hotspot + telepon di HP sebelum dianggap stabil.
- Rollback tetap: ZIP live `Voltaz-STABLE-Low-X6886-slotB.zip` atau image live
  `bf313e97…` / `boot_b_voltaz_mitoff_rootfix.img`.
- Jangan lock bootloader, jangan format/wipe, jangan disable vbmeta; flash dan
  reboot hanya oleh pengguna.
