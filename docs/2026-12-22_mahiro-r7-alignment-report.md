# Penyelarasan Mahiro r7 Normal tanpa BORE, memakai VoidZMount

**Status: implementasi pipeline, belum hasil uji boot.** Pengguna mengonfirmasi
Nyanmaru r7 Normal 6.12.58 boot; r26/r37 gagal dan penyebab boot gagal belum
terisolasi. Tidak ada jaminan boot 100% dari compile/KMI saja.

**Koreksi terbaru pengguna:** “NoMOunt buang ganti Voidzmount aja itu beda”.
NoMount tidak dipertahankan; diganti integrasi VoidZMount yang sesungguhnya.
POC dan pengaturan Mahiro lainnya tetap. Pembatalan run lama `51021932205`
(commit `58c3f3f`, masih memakai NoMount) sudah diminta sebelum build pengganti.

## Keputusan dan bukti

| Status | Bukti | Temuan → perubahan |
| --- | --- | --- |
| VERIFIED, source | [build.sh r7](https://github.com/usermahiro/GKI_KernelSU_SUSFS/blob/r7/build.sh), tag commit `ed3110ec99d7a349f9522d396814f4660ae30688` | Bazel tidak memasang `--lto=thin`; flag itu hanya pada jalur legacy. Hapus pemaksaan ThinLTO dan patch binder/ashmem khusus pipeline lama. Actual LTO diperiksa dari IKCONFIG di CI. |
| VERIFIED, source | BORE commit `999adcfeb795fcfec9ea30028a8fe2a2c60abfae` dan parent `84b147c8527197079338e8eb617343b49d91fcf9` | Gunakan parent langsung supaya BORE tidak masuk; POC dan config Mahiro tetap dipertahankan. Ini bukan klaim parent merupakan source revision r7 binary yang pasti. |
| VERIFIED, metadata | [r7 asset](https://github.com/usermahiro/GKI_KernelSU_SUSFS/releases/tag/r7), ZIP `AK3-6.12.58-Nyanmaru-20261221-1742.zip` | Ukuran 38.837.346 B, SHA-256 `c7967bfb4c25e9781fff9c4e9834ff42e6f635610cbb919d715bccee7988d94e`; unduh/verifikasi hanya di runner. Pilih entry Normal `Image`, bukan Bypass-Image. |
| CONFIRMED, pengguna | Instruksi Mahiro tanpa BORE, lalu koreksi NoMount→VoidZMount | Pertahankan default Mahiro dan KSU Next dev; ganti hanya integrasi filesystem dengan VoidZMount. Jangan hidupkan kembali tweak VM/WiFi/MitOff lama. |
| VERIFIED, source lokal | `VoidZMount/src/{Kconfig,Makefile,voidzmount.c,voidzmount.h}` identik dengan `ditzabcd/VoidZMount` pin `dab7642911272ec64a9bfe4c5d18d3b250d5ff4c`, dicek via `git show` offline | Salin verbatim, validasi SHA-256 empat file, wire Kconfig/Makefile. Tidak memodifikasi atau mengganti nama kode driver. Tolak standalone NoMount atau wiring sisa. |
| VERIFIED, source | r7 `setup_kernelsu` dan packaging | Setup dari root workspace, sibling `KernelSU-Next`; source-level branding; upstream AnyKernel3 dengan raw Image. Tambahkan guard X6886, jangan ubah urutan installer. Normal saja, pemeriksaan CRC versi modul tidak diubah. |

## Alur implementasi

`build.yml` hanya manual, input `release_type`; default `Action` tidak membuat
release. `build.sh` melakukan sync dependency ACK, checkout pin Mahiro, audit
BORE/POC, inspeksi reference ZIP di runner, setup KSU + VoidZMount, adaptasi source
via `prepare_mahiro.py`, lalu build jalur Bazel seperti r7.

`audit_r7.py` mengekstrak IKCONFIG dan membandingkan LTO, Rust/binder/ashmem,
algoritma CRC, modversions, CFI, 4K page size, init-on-alloc, KSU/POC.
Perbedaan wajib menghentikan packaging, bukan diloloskan dengan allowlist baru.
Delta NoMount→VoidZMount adalah perubahan yang disengaja dan tercatat terpisah:
hasil wajib `CONFIG_VOIDZMOUNT=y`, `CONFIG_NOMOUNT` off/absent. Driver modular,
VoidZMount hilang, atau dua driver aktif menggagalkan packaging. Semua delta
config tetap tercatat dalam `compatibility.json`.

`package.sh` menghasilkan Normal-only AnyKernel3, memeriksa CRC ZIP dan
kesamaan Image. `r7.config`, `built.config`, JSON perbandingan, manifest resolved,
SHA dependency, source adaptation diff dan log disimpan sebagai artifact,
termasuk bila compile/config gate gagal. Source fork `x6886-clean` dan helper
pipeline lama tidak dihapus; tidak dipakai oleh entrypoint baru.

## Validasi dan batas

- 19 tes offline fixtures lulus: `python3 -B tests/test_mahiro_r7.py`, termasuk
  copy driver byte-identik/idempotent, penolakan hash berubah/NoMount sisa,
  migrasi config yang disengaja dan penolakan opsi driver salah.
- Parse YAML memakai `CPAN::Meta::YAML`; `git diff --check`.
- Syntax Bash diperiksa di runner, bukan mengeksekusi Bash/build pada host.
  `actionlint`/`shellcheck` tidak tersedia lokal; tidak di-install/download.
- Exact r7 config belum diperiksa sebelum runner berjalan; jangan menyebut
  r7 pasti ThinLTO atau mengklaim akar masalah sudah terbukti.
- KSU/AnyKernel3 branch bergerak; SHA aktual disimpan, tetapi revision
  r7 asli tidak sepenuhnya diketahui. Ini batas reproduksibilitas yang nyata.
  VoidZMount memakai source lokal pinned di atas, bukan download branch bergerak.
- Hasil baru tetap menunggu review artifact dan pengujian manual pengguna.
  Tidak ada flash/reboot, perubahan recovery, atau download artifact lokal.

Rollback proven: ZIP r21 dan
`/home/ditz/X6886_16/backup-live-20261220-ci-success/`. Kernel live setelah tes
r7 pengguna belum diukur ulang; jangan menganggap otomatis masih r21.
