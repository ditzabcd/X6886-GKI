# Voltaz-Stable-Low — X6886

Build memakai `common` stock dari manifest ACK
`common-android16-6.12-2025-12`, untuk Infinix X6886 (MT6789), XOS 16
`X6886-16.3.0.165SP09(OP007PF001AZ)`, slot B. Build hanya di GitHub Actions.
Tidak ada build lokal, NDK, atau SDK di mesin lokal. Source custom Mahiro tidak
dipakai; BORE, POC Selector, Reflex Governor, serta driver Oplus/OnePlus tidak
masuk dan diaudit sebelum compile. Kernel name tepat
`6.12.58-android16-Voltaz-Stable-Low-4k`.

## Isi repo

| Path | Fungsi |
| --- | --- |
| `.github/workflows/build.yml` | workflow_dispatch: sync stock ACK manifest common → source audit → KernelSU Next/VoidZMount → bazel → X6886 gates → artifact; optional separate release job |
| `scripts/build.sh` | gunakan common stock dari manifest ACK → audit source → setup KernelSU Next → patch VM defaults → integrasi VoidZMount → compile → config/KMI gates → rename → WiFi + mitigations off |
| `scripts/check_config.sh` + `scripts/compare_configs.py` | periksa config di dalam Image terhadap baseline live dengan allowlist terbatas; perubahan config lain tetap menggagalkan build |
| `scripts/audit-stock-source.sh` | tolak source yang memuat BORE/POC/Reflex atau driver/reference Oplus/OnePlus |
| `scripts/setup-kernelsu.sh` | setup KernelSU Next gaya Nyanmaru, linkage patch, Kbuild guard warning-only |
| `scripts/patch_vm_defaults.py` | patch source default `dirty_background_ratio=5`, `dirty_ratio=15`, `compaction_proactiveness=0` + verifikasi nilainya di `Image`; unit test dijalankan di preflight |
| `scripts/package.sh` | kompres kernel LZ4-legacy, rakit AnyKernel3 ZIP untuk OrangeFox, validasi, sha256 |
| `scripts/integrate-voidzmount.sh` | salin `VoidZMount/src` ke `common/fs/voidzmount` + daftar di `fs/Makefile` & `fs/Kconfig` (setara `setup.sh --local`) |
| `VoidZMount/src/` | source driver verbatim, pin commit `dab7642` (`voidzmount.c` sha256 `c40e3d01f9dee1d863119cdce7b527d378485e35902421c00b07caae214377c5`) |
| `config/lightweight.fragment` | `CONFIG_VOIDZMOUNT=y` + delta disetujui: zram default LZ4 (`CONFIG_ZRAM_DEF_COMP_LZ4=y`, `"lz4"`), TCP default BBR (`CONFIG_DEFAULT_BBR=y`, `"bbr"`); sisanya digate `scripts/check_config.sh` vs `config/baseline-live.config` (config kernel live yang terbukti boot) |
| `anykernel/anykernel.sh` | device script AnyKernel3: target `boot`, active slot auto, tanpa perubahan cmdline |

## Kenapa begini

- KernelSU Next is built into the kernel (`CONFIG_KSU=y`) using the Nyanmaru
  setup method. AnyKernel3 still replaces only the kernel and preserves the
  current boot ramdisk, which already contains the X6886 KernelSU Next LKM.
  ThinLTO compilation and KMI passed once, but config validation failed before
  packaging; the integrated build has not passed all gates or been tested
  on-device. Do not flash until a complete CI artifact and boot/root behavior
  are reviewed. Keep the known-good `boot_b` rollback ready.
- `MODULES`, `MODVERSIONS`, `MODULE_SIG`, `KPROBES`, `KALLSYMS_ALL`, `DEBUG_FS`,
  and `TRACING` are not disabled. KMI/config checks remain active; the
  Nyanmaru `kconfig_check=none` and protected-export bypass are not copied.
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
`//common:kernel_aarch64/Image` memakai `--config=fast --config=stamp`, Image dari
`bazel-bin/common/kernel_aarch64/Image`.

Alur CI mengikuti pola Nyanmaru: free-disk-space, cache Bazel
(`~/.cache/bazel` dengan `restore-keys` per ACK/LTO), build, lalu upload
AnyKernel3 ZIP sebagai artifact. `ccache` tidak dipasang untuk jalur Bazel/Kleaf:
Mahiro memakainya pada build legacy `make`, sedangkan jalur Bazel memakai disk
cache yang sudah dikonfigurasi di workflow ini. Cache source dan kleaf output
besar sengaja tidak disimpan;
sync source dilakukan tiap run agar waktu transfer arsip besar tidak memakan
waktu. Jadi run pertama/cold bisa lebih lama. Default sekarang LTO `thin`,
selaras dengan konfigurasi build eksperimen; ThinLTO pada ACK stock
X6886 sebelumnya gagal boot, jadi build baru tetap eksperimen sampai diuji.
Pilihan `none` tetap tersedia. Patch CPU mitigation tetap OFF, tetapi kernel
name tidak memuat suffix `MitOff` atau `Thin`.

Actions → `build-gki` → Run workflow. Pilih `Action` untuk artifact saja,
`Pre-Release` untuk menerbitkan pre-release, atau `Release` untuk release
normal. Default manifest:
`common-android16-6.12-2025-12`, sublevel `58`, stock common source from manifest,
`lto=thin` (default), `debug_info=none`,
`config/lightweight.fragment`. Hasil artifact:
`Voltaz-Stable-Low-thin-root-r<run>-X6886-AnyKernel3.zip` (+ `.sha256`), berisi kernel
`6.12.58-android16-Voltaz-Stable-Low-4k`; raw `Image`,
`System.map`, dan `bazel.log` tersedia untuk inspeksi CI. Release dibuat di job
terpisah hanya jika `Pre-Release` atau `Release` dipilih, menggunakan tag yang
mencatat run dan attempt.

Tweak yang dipertahankan dari pipeline kernel terbukti di HP: WiFi/hotspot
(`protected_symbol_exports_count=0`), `cpu_mitigations=0` (MitOff), VoidZMount
built-in, config stock selain delta eksplisit berikut.
Delta disetujui pengguna (20 Des): zram default LZ4, TCP default BBR,
`dirty_background_ratio=5`, `dirty_ratio=15`, `compaction_proactiveness=0`.

## Flash (manual, user)

Recovery OrangeFox: install asset berakhiran `-AnyKernel3.zip` (target
boot, active slot auto; kernel LZ4-legacy, cmdline tidak diubah). Format ini
belum diuji di HP. OrangeFox has `magiskboot`; YARP compatibility remains
unconfirmed. This stock-ACK/KernelSU-integrated ThinLTO build is also untested;
the existing r21 LTO-none kernel remains the known-good rollback.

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
