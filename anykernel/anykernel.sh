### AnyKernel3 Ramdisk Mod Script
## X6886-GKI :: hanya menimpa kernel di boot_a/b, ramdisk & vendor_boot tidak disentuh
## osm0sis @ xda-developers

properties() { '
kernel.string=Voltaz-Stable-Low (X6886, android16-6.12)
do.devicecheck=1
do.modules=0
do.systemless=0
do.cleanup=1
do.cleanup.keep=.backup
do.override=1
do.force_separate_img=0
device.name1=Infinix-X6886
device.name2=X6886
device.name3=mt6789
device.name4=
device.name5=
'; }

boot_attributes() {
set_perm_recursive 0 0 755 644 $RAMDISK/*;
set_perm_recursive 0 0 750 750 $RAMDISK/init* $RAMDISK/sbin;
}

BLOCK=boot;
IS_SLOT_DEVICE=1;
SLOT_SELECT=auto;
RAMDISK_COMPRESSION=auto;
PATCH_VBMETA_FLAG=auto;

. tools/ak3-core.sh;

dump_boot;

# Kernel WAJIB LZ4-legacy (Image.lz4, magic 02 21 4c 18) seperti stock boot_b.
# Image mentah 41 MB gagal di-dekompres LK -> bootloop (terbukti 19-20 Des).
#
# CMDLINE DIBIARKAN DEFAULT. Percobaan 19 Des: patch_cmdline
# (`mitigations=off quiet loglevel=0`) membuat device bootloop setelah ZIP AK3
# di-flash. Image tanpa patch cmdline boot normal (boot_b_voltaz_wifi_named.img).
# Jangan tambahkan patch_cmdline lagi.

write_boot;
