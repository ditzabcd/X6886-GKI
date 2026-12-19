### AnyKernel3 Ramdisk Mod Script
## X6886-GKI :: hanya menimpa kernel di boot_a/b, ramdisk & vendor_boot tidak disentuh
## osm0sis @ xda-developers

properties() { '
kernel.string=Voltaz-STABLE-Low (X6886, android16-6.12)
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

# Argumen boot: mitigasi spekulatif off (panas/performa) + log kernel senyap.
# Hanya cmdline; ramdisk (KernelSU Next) tidak disentuh.
patch_cmdline mitigations mitigations=off;
patch_cmdline quiet quiet;
patch_cmdline loglevel loglevel=0;

write_boot;
