# Voltaz-Stable-Low (MitOff) — X6886

Build GKI `android16-6.12` (ACK) untuk Infinix X6886 (MT6789), XOS 16
`X6886-16.3.0.165SP09(OP007PF001AZ)`, slot B. Build hanya di GitHub Actions.
Tidak ada build lokal, NDK, atau SDK di mesin lokal. ThinLTO adalah default
eksperimen; lihat batasan boot di bawah.

## Isi repo

| Path | Fungsi |
| --- | --- |
| `.github/workflows/build.yml` | workflow_dispatch: sync ACK → integrasi VoidZMount → bazel → patch terbukti → AnyKernel3 ZIP + release |
| `scripts/build.sh` | patch VM defaults → integrasi VoidZMount → compile → gate config → verifikasi VM defaults → rename kernel → patch WiFi → MitOff |
| `scripts/patch_vm_defaults.py` | patch source default `dirty_background_ratio=5`, `dirty_ratio=15`, `compaction_proactiveness=0` + verifikasi nilainya di `Image` |
| `scripts/package.sh` | kompres kernel LZ4-legacy, rakit AnyKernel3 ZIP, validasi, sha256 |
| `scripts/integrate-voidzmount.sh` | salin `VoidZMount/src` ke `common/fs/voidzmount` + daftar di `fs/Makefile` & `fs/Kconfig` (setara `setup.sh --local`) |
| `VoidZMount/src/` | source driver verbatim, pin commit `dab7642` (`voidzmount.c` sha256 `c40e3d01f9dee1d863119cdce7b527d378485e35902421c00b07caae214377c5`) |
| `config/lightweight.fragment` | `CONFIG_VOIDZMOUNT=y` + delta disetujui: zram default LZ4 (`CONFIG_ZRAM_DEF_COMP_LZ4=y`, `"lz4"`), TCP default BBR (`CONFIG_DEFAULT_BBR=y`, `"bbr"`); sisanya digate `scripts/check_config.sh` vs `config/baseline-live.config` (config kernel live yang terbukti boot) |
| `anykernel/anykernel.sh` | device script AnyKernel3: target `boot`, active slot auto, tanpa perubahan cmdline |

## Kenapa begini

- KernelSU Next **tetap pada ramdisk boot yang terpasang**; AnyKernel3 hanya
  mengganti kernel, tidak membawa template ramdisk KSU baru. Jangan gunakan
  package ini jika device belum punya ramdisk/root setup yang cocok.
- Kernel tidak di-build dengan `CONFIG_KSU`. `ksud` 3.4.2 punya `kernelsu.ko`
  embedded per-KMI dan menulis ulang vermagic saat load, jadi modul tetap
  membutuhkan KMI yang cocok. Karena itu `MODULES`, `MODVERSIONS`, `MODULE_SIG`,
  `KPROBES`, `KALLSYMS_ALL`, `DEBUG_FS`, `TRACING` tidak dimatikan.
- Sublevel dipaksa cocok (`6.12.58`) supaya CRC `MODVERSIONS` sama dengan stock,
  sehingga 190 modul `/vendor/lib/modules` tetap load. Stock sendiri memaafkan
  beda git-hash di vermagic (`atf_logger.ko` `g32fc8147b5dc` load di kernel
  `g59d87130986d`) karena `same_magic()` melewati token versi saat
  `CONFIG_MODVERSIONS=y`. Jadi tidak ada patch bypass `bad_version`.
- VoidZMount masuk **built-in** (`=y`). Tanpa itu modul di `/data/adb` sudah
  punya `voidzmount.ko`; built-in hanya menghilangkan ketergantungan itu.
  Source tidak diubah sama sekali.

Ekspektasi jujur: RAM turun puluhan MB (bukan ratusan; budget kernel kecil),
boot sedikit lebih cepat, panas hampir tidak berubah (panas utama dari
governor/thermal vendor + beban app, bukan printk).

## Build

Catatan teknis: fragment masuk lewat `pre_defconfig_fragments` di
`common/BUILD.bazel` target `kernel_aarch64` (bukan menempel ke `gki_defconfig`,
karena kleaf menolak lewat cek `savedefconfig does not match`). Target
`//common:kernel_aarch64` (bukan `_dist`, lebih cepat), Image dari
`bazel-bin/common/kernel_aarch64/Image`.

Cache: `actions/cache` menyimpan `kernel-src` (repo sync ~12 menit dilewati),
`~/.bazel_disk_cache` (`--disk_cache`, hit parsial antar run via `restore-keys`),
dan `kleaf-cache` untuk `--cache_dir` kleaf (`--config=fast`/local, menyimpan
`$OUT_DIR` kernel di luar `kernel-src`; ini yang mempercepat warm build).
Key cache incremental memakai prefix stabil per ACK/LTO/debug + suffix unik per
run, jadi cache parsial tetap disimpan walau compile gagal dan run berikutnya
mengambil cache terbaru lewat `restore-keys`. ccache tidak dipakai karena kleaf
hermetic; `--cache_dir` adalah mekanisme cache resmi kleaf. Kuota cache repo
10 GB; kalau lewat, GitHub cuma memberi peringatan.

Actions → `build-gki` → Run workflow. Default: `common-android16-6.12-2025-12`,
sublevel `58`, `lto=thin` (**eksperimen**, mengikuti pipeline Nyanmaru; ThinLTO
pernah gagal boot pada perangkat ini, jadi hasil baru belum boleh dianggap
teruji sebelum bukti live). `lto=none` tetap tersedia dan merupakan kernel
yang saat ini terbukti boot; cache hangat sekitar 3 menit. Build pertama
ThinLTO bisa lebih lama daripada none. `debug_info=none`,
`config/lightweight.fragment`.
Hasil: `Voltaz-Stable-Low-Thin-MitOff-root-r<run>-X6886-AnyKernel3.zip`
(+ `.sha256`) untuk OrangeFox/YARP, berisi kernel
`6.12.58-android16-Voltaz-Stable-Low-Thin-MitOff-4k`; raw `Image`,
`System.map`, dan `bazel.log` tersedia sebagai artifact CI (bukan installer).

Tweak yang dipertahankan dari pipeline kernel terbukti di HP: WiFi/hotspot
(`protected_symbol_exports_count=0`), `cpu_mitigations=0` (MitOff), VoidZMount
built-in, config stock selain delta eksplisit berikut.
Delta disetujui pengguna (20 Des): zram default LZ4, TCP default BBR,
`dirty_background_ratio=5`, `dirty_ratio=15`, `compaction_proactiveness=0`.

## Flash (manual, user)

Recovery OrangeFox: install asset berakhiran `-AnyKernel3.zip` (target
boot, active slot auto; kernel LZ4-legacy, cmdline tidak diubah). Format ini
belum diuji di HP. YARP belum dipastikan memiliki `magiskboot` yang dibutuhkan
AnyKernel3. ThinLTO pada build terdahulu juga gagal boot; default
ThinLTO di sini adalah eksperimen, bukan rekomendasi harian. Siapkan rollback
dan gunakan kernel LTO `none` yang terbukti jika ThinLTO tidak boot.

## Referensi rollback (manual)

```text
/home/ditz/X6886_16/boot_b_kernelsu_next.img   # 5b4b9b9b... (KSU Next, diketahui boot)
/home/ditz/X6886_16/backup-live-20261220-ci-success/boot_b.img # LTO none r16, diketahui boot
/home/ditz/X6886_16/stock-xos16/boot_b.img     # stock XOS 16
```

Via Antumbra DA (dari `/home/ditz/DAMT6789`):

```sh
./antumbra -d DA_BR_MT6789_transsion.bin download boot_b /home/ditz/X6886_16/boot_b_kernelsu_next.img
```

## Verifikasi setelah boot

```sh
adb shell 'uname -a'
adb shell 'su -c "cat /proc/version; lsmod | wc -l; grep -E \"MemTotal|MemAvailable\" /proc/meminfo"'
adb shell 'su -c "dmesg | grep -iE \"disagrees about version|Unknown symbol|version magic\" | tail -20"'
adb shell 'su -c "lsmod | grep -E voidzmount|kernelsu"'   # harus dua-duanya ada
adb shell 'su -c "cat /sys/module/voidzmount/srcversion"' # EB9C33FD8CBD76EA62128F4 utk .ko lama
```

Kalau modul vendor gagal load: catat nama modul + pesan dmesg, jangan langsung
patch `bad_version`. AnyKernel3 hanya mengganti kernel; ia tidak menginstal
ulang ramdisk/root. Kalau `su` hilang: restore backup `boot_b`.

## Aturan

- Jangan ubah `/home/ditz/X6886TWRP/vendor_boot-XOS16.3.0.1-X6886.img` (STABLE).
- Jangan lock bootloader, jangan format/wipe, jangan disable vbmeta.
- Reboot/flash hanya oleh user.
