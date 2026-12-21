# Voltaz-Stable-Low (MitOff) — X6886

Build GKI `android16-6.12` (ACK) untuk Infinix X6886 (MT6789), XOS 16
`X6886-16.3.0.165SP09(OP007PF001AZ)`, slot B. Build hanya di GitHub Actions
(private repo). Tidak ada build lokal, tidak ada NDK/SDK di mesin lokal.

## Isi repo

| Path | Fungsi |
| --- | --- |
| `.github/workflows/build.yml` | workflow_dispatch: sync ACK → integrasi VoidZMount → bazel → patch terbukti → ZIP recovery dd boot_b slot B + release |
| `scripts/build.sh` | langkah build (dipanggil workflow): patch VM defaults → compile (`--verbose_failures`) → gate config → verifikasi VM defaults → rename `6.12.58-android16-Voltaz-Stable-Low-MitOff-4k` → patch WiFi (`protected_symbol_exports_count=0`) → patch `cpu_mitigations=0` |
| `scripts/patch_vm_defaults.py` | patch source default `dirty_background_ratio=5`, `dirty_ratio=15`, `compaction_proactiveness=0` + verifikasi nilainya di `Image` |
| `scripts/package.sh` | rakit `out/boot_b.img` + ZIP recovery dd (`META-INF` + `boot_b.img`), validasi, sha256 |
| `scripts/mk_boot_img.py` | rakit boot_b image: header v4 + kernel LZ4-legacy + ramdisk KSU page-aligned |
| `boot-base/header.bin`, `boot-base/ramdisk-ksu.lz4` | template header + ramdisk KernelSU dari image yang terbukti boot + root di HP |
| `packaging/update-binary`, `packaging/updater-script` | installer TWRP dd ke `boot_b` (slot `_b`), cek ukuran eksak |
| `scripts/integrate-voidzmount.sh` | salin `VoidZMount/src` ke `common/fs/voidzmount` + daftar di `fs/Makefile` & `fs/Kconfig` (setara `setup.sh --local`) |
| `VoidZMount/src/` | source driver verbatim, pin commit `dab7642` (`voidzmount.c` sha256 `c40e3d01f9dee1d863119cdce7b527d378485e35902421c00b07caae214377c5`) |
| `config/lightweight.fragment` | `CONFIG_VOIDZMOUNT=y` + delta disetujui: zram default LZ4 (`CONFIG_ZRAM_DEF_COMP_LZ4=y`, `"lz4"`), TCP default BBR (`CONFIG_DEFAULT_BBR=y`, `"bbr"`); sisanya digate `scripts/check_config.sh` vs `config/baseline-live.config` (config kernel live yang terbukti boot) |
| `anykernel/anykernel.sh` | tidak dipakai untuk flash TWRP X6886 (tidak ada `magiskboot`); dibiarkan hanya sebagai referensi |

## Kenapa begini

- KernelSU Next **dibiarkan LKM**. Kernel tidak di-build dengan `CONFIG_KSU`.
  `ksud` 3.4.2 punya `kernelsu.ko` embedded per-KMI dan menulis ulang vermagic
  saat load, jadi ganti kernel tidak perlu patch root ulang **asal KMI tetap
  `android16-6.12`**. Karena itu `MODULES`, `MODVERSIONS`, `MODULE_SIG`,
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

Cache:
- **Google Drive (rclone)** — opsional, aktif kalau secret `RCLONE_CONF_B64`
  diisi (isi = base64 dari `~/.config/rclone/rclone.conf` berisi remote
  `[gdrive]` hasil `rclone config`/`rclone authorize "drive"`). Arsip `tar.zst`
  di `gdrive:X6886-GKI-cache/`:
  - `kernel-src-<ack_ref>.tar.zst` (source ACK + patch, stabil)
  - `kleaf-cache-<ack_ref>-<lto>.tar.zst` (OUT_DIR kleaf `--cache_dir` termasuk
    `.thinlto-cache` dari `--thinlto-cache-dir`; manifest hash mencegah upload
    ulang kalau tidak berubah)
  - `bazel-disk-cache.tar.zst` (`~/.bazel_disk_cache`)
  Kalau arsip Drive belum ada / download gagal, step `actions/cache` tetap
  dipakai sebagai fallback dan run itu meng-upload cache ke Drive.
- Setup secret Drive (sekali):
  ```sh
  rclone config   # buat remote `gdrive` (storage drive, login ditzpiva@gmail.com)
  base64 -w0 ~/.config/rclone/rclone.conf > rclone.conf.b64
  gh secret set RCLONE_CONF_B64 -R ditzabcd/X6886-GKI < rclone.conf.b64
  ```
- **`actions/cache`** (fallback saat secret Drive kosong): `kernel-src`,
  `~/.bazel_disk_cache`, dan `kleaf-cache`.
- `kleaf-cache` menyimpan `$OUT_DIR` di luar `kernel-src` lewat `--cache_dir`
  kleaf (`--config=fast`/local). `scripts/integrate-voidzmount.sh` dan copy
  fragment hanya menulis file kalau isinya berubah (`cmp -s`), jadi mtime
  source tidak berubah dan Kbuild tidak memicu ulang link ThinLTO penuh.
- Link ThinLTO memakai `KBUILD_LDFLAGS += --thinlto-cache-dir=$(abs_objtree)/.thinlto-cache`
  (dipatch `scripts/patch_thinlto_cache.py`), sehingga cache link ada di dalam
  `OUT_DIR` dan ikut tersimpan di `kleaf-cache`.
- ccache tidak dipakai karena kleaf hermetic; `--cache_dir` adalah mekanisme
  cache resmi kleaf.

Actions → `build-gki` → Run workflow. Default: `common-android16-6.12-2025-12`,
sublevel `58`, `lto=thin` (Rust dimatikan oleh `lto_thin_defconfig`; dummy
`rust_binder.ko` + export C ashmem mempertahankan KMI strict), `debug_info=none`,
`config/lightweight.fragment`. `lto=none` tetap tersedia sebagai fallback.
Hasil: `Voltaz-Stable-Low-Thin-MitOff-root-r<run>-X6886-slotB.zip` (+ `.sha256`,
custom flashable recovery: dd `boot_b.img` ke `boot_b` slot B, berisi kernel
`6.12.58-android16-Voltaz-Stable-Low-Thin-MitOff-4k` + ramdisk KernelSU root),
`boot_b.img` (+ `.sha256`), `Image` (+ `.sha256`), `System.map`, `bazel.log`.

Tweak yang disamakan dengan yang terbukti di HP: nama
`6.12.58-android16-Voltaz-Stable-Low-MitOff-4k`, WiFi/hotspot
(`protected_symbol_exports_count=0`), `cpu_mitigations=0` (MitOff), ramdisk
KernelSU page-aligned (`0x12ea000`), VoidZMount built-in, config stock.
Delta disetujui pengguna (20 Des): zram default LZ4, TCP default BBR,
`dirty_background_ratio=5`, `dirty_ratio=15`, `compaction_proactiveness=0`.

## Flash (manual, user)

Recovery TWRP: install `Voltaz-Stable-Low-MitOff-root-r<run>-X6886-slotB.zip`
(dd `boot_b.img` ke `boot_b`, hanya slot `_b`, cek ukuran eksak). Jangan pakai
AnyKernel3 (recovery X6886 tidak punya `magiskboot`; paket AK3 dihapus, cukup
ZIP dd). Rollback: ZIP
`Voltaz-Stable-Low-X6886-slotB.zip` atau restore backup via Antumbra DA.

## Rollback

```
/home/ditz/X6886_16/boot_b_kernelsu_next.img   # 5b4b9b9b... (KSU Next, diketahui boot)
/home/ditz/X6886_16/stock-xos16/boot_b.img     # stock XOS 16
```

Via Antumbra DA (dari `/home/ditz/DAMT6789`):

```sh
./antumbra -d DA_BR_MT6789_transsion.bin download boot_b /home/ditz/X6886_16/boot_b_kernelsu_next.img
./antumbra -d DA_BR_MT6789_transsion.bin reboot normal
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
patch `bad_version`. Kalau `su` hilang: flash rollback `boot_b`.

## Aturan

- Jangan ubah `/home/ditz/X6886TWRP/vendor_boot-XOS16.3.0.1-X6886.img` (STABLE).
- Jangan lock bootloader, jangan format/wipe, jangan disable vbmeta.
- Reboot/flash hanya oleh user.
