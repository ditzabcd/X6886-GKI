# Voltaz-Stable-VNL

Build GKI `android16-6.12` (ACK) untuk Infinix X6886 (MT6789), XOS 16
`X6886-16.3.0.165SP09(OP007PF001AZ)`, slot B. Build hanya di GitHub Actions
(private repo). Tidak ada build lokal, tidak ada NDK/SDK di mesin lokal.

## Isi repo

| Path | Fungsi |
| --- | --- |
| `.github/workflows/build.yml` | workflow_dispatch: sync ACK → integrasi VoidZMount → bazel → AnyKernel3 zip + release |
| `scripts/build.sh` | langkah build (dipanggil workflow) |
| `scripts/integrate-voidzmount.sh` | salin `VoidZMount/src` ke `common/fs/voidzmount` + daftar di `fs/Makefile` & `fs/Kconfig` (setara `setup.sh --local`) |
| `VoidZMount/src/` | source driver verbatim, pin commit `dab7642` (`voidzmount.c` sha256 `c40e3d01f9dee1d863119cdce7b527d378485e35902421c00b07caae214377c5`) |
| `config/lightweight.fragment` | v1: `CONFIG_VOIDZMOUNT=y` + mati `SLUB_DEBUG`; `DEBUG_INFO*` mati lewat flag `--debug_info=none`. Dipasang via `pre_defconfig_fragments` (`common/arch/arm64/configs/x6886.fragment`), `gki_defconfig` tidak disentuh |
| `config/aggressive.fragment` | v2 (setelah v1 terbukti boot): tambah mati `DYNAMIC_DEBUG`, `DEBUG_LIST`, tracing stack |
| `anykernel/anykernel.sh` | AnyKernel3: `BLOCK=boot`, `SLOT_SELECT=auto`, devicecheck `Infinix-X6886`, tidak menyentuh ramdisk/vendor_boot |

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

Cache: `actions/cache` menyimpan `kernel-src` (repo sync ~12 menit dilewati) dan
`~/.bazel_disk_cache` (`--disk_cache`, hit parsial antar run via `restore-keys`).
Kuota cache repo 10 GB; kalau lewat, GitHub cuma memberi peringatan.

Actions → `build-gki` → Run workflow. Default: `common-android16-6.12-2025-12`,
sublevel `58`, `lto=thin`, `debug_info=none`, `config/lightweight.fragment`.
Hasil: `Voltaz-Stable-VNL-6.12.58-android16-6.12.zip` (+ `.sha256`, `Image`,
`System.map`).

## Flash (manual, user)

Recovery TWRP: install zip `Voltaz-Stable-VNL-*.zip` (AnyKernel3 menulis kernel ke slot
aktif). Atau fastboot dari host:

```sh
fastboot flash boot_b <Image>
```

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
