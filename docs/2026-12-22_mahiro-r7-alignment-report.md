# Penyelarasan Mahiro r7 Normal tanpa BORE

**Status: implementasi pipeline, belum hasil uji boot.** Pengguna mengonfirmasi
Nyanmaru r7 Normal 6.12.58 boot; r26/r37 gagal dan penyebab boot gagal belum
terisolasi. Tidak ada jaminan boot 100% dari compile/KMI saja.

## Keputusan dan bukti

| Status | Bukti | Temuan → perubahan |
| --- | --- | --- |
| VERIFIED, source | [build.sh r7](https://github.com/usermahiro/GKI_KernelSU_SUSFS/blob/r7/build.sh), tag commit `ed3110ec99d7a349f9522d396814f4660ae30688` | Bazel tidak memasang `--lto=thin`; flag itu hanya pada jalur legacy. Hapus pemaksaan ThinLTO dan patch binder/ashmem khusus pipeline lama. Actual LTO diperiksa dari IKCONFIG di CI. |
| VERIFIED, source | BORE commit `999adcfeb795fcfec9ea30028a8fe2a2c60abfae` dan parent `84b147c8527197079338e8eb617343b49d91fcf9` | Gunakan parent langsung supaya BORE tidak masuk; POC dan config Mahiro tetap dipertahankan. Ini bukan klaim parent merupakan source revision r7 binary yang pasti. |
| VERIFIED, metadata | [r7 asset](https://github.com/usermahiro/GKI_KernelSU_SUSFS/releases/tag/r7), ZIP `AK3-6.12.58-Nyanmaru-20261221-1742.zip` | Ukuran 38.837.346 B, SHA-256 `c7967bfb4c25e9781fff9c4e9834ff42e6f635610cbb919d715bccee7988d94e`; unduh/verifikasi hanya di runner. Pilih entry Normal `Image`, bukan Bypass-Image. |
| CONFIRMED, pengguna | Instruksi “90% sama kaya mahiro … cuma … buang BORE” | Menggantikan arahan lama penghapusan POC/NoMount dan baseline ACK. Pertahankan default Mahiro, KSU Next dev + NoMount dev. Jangan suntikkan tweak VM/WiFi/MitOff atau VoidZMount lama. |
| VERIFIED, source | r7 `setup_kernelsu` dan packaging | Setup dari root workspace, sibling `KernelSU-Next`; source-level branding; upstream AnyKernel3 dengan raw Image. Tambahkan guard X6886, jangan ubah urutan installer. Normal saja, pemeriksaan CRC versi modul tidak diubah. |

## Alur implementasi

`build.yml` hanya manual, input `release_type`; default `Action` tidak membuat
release. `build.sh` melakukan sync dependency ACK, checkout pin Mahiro, audit
BORE/POC, inspeksi reference ZIP di runner, setup KSU/NoMount, adaptasi source
via `prepare_mahiro.py`, lalu build jalur Bazel seperti r7.

`audit_r7.py` mengekstrak IKCONFIG dan membandingkan LTO, Rust/binder/ashmem,
algoritma CRC, modversions, CFI, 4K page size, init-on-alloc, KSU/NoMount/POC.
Perbedaan wajib menghentikan packaging, bukan diloloskan dengan allowlist baru.
Semua delta config lain tetap tercatat dalam `compatibility.json`.

`package.sh` menghasilkan Normal-only AnyKernel3, memeriksa CRC ZIP dan
kesamaan Image. `r7.config`, `built.config`, JSON perbandingan, manifest resolved,
SHA dependency, source adaptation diff dan log disimpan sebagai artifact,
termasuk bila compile/config gate gagal. Source fork `x6886-clean` dan helper
pipeline lama tidak dihapus; tidak dipakai oleh entrypoint baru.

## Validasi dan batas

- Tes offline fixtures: `python3 -B tests/test_mahiro_r7.py`.
- Parse YAML memakai `CPAN::Meta::YAML`; `git diff --check`.
- Syntax Bash diperiksa di runner, bukan mengeksekusi Bash/build pada host.
  `actionlint`/`shellcheck` tidak tersedia lokal; tidak di-install/download.
- Exact r7 config belum diperiksa sebelum runner berjalan; jangan menyebut
  r7 pasti ThinLTO atau mengklaim akar masalah sudah terbukti.
- KSU/NoMount/AnyKernel3 branch bergerak; SHA aktual disimpan, tetapi revision
  r7 asli tidak sepenuhnya diketahui. Ini batas reproduksibilitas yang nyata.
- Hasil baru tetap menunggu review artifact dan pengujian manual pengguna.
  Tidak ada flash/reboot, perubahan recovery, atau download artifact lokal.

Rollback proven: ZIP r21 dan
`/home/ditz/X6886_16/backup-live-20261220-ci-success/`. Kernel live setelah tes
r7 pengguna belum diukur ulang; jangan menganggap otomatis masih r21.
