#!/usr/bin/env python3
"""Export helper ashmem C (pengganti simbol ashmem Rust) untuk LTO thin.

Saat LTO thin + DEBUG_INFO_BTF=y, CONFIG_RUST mati -> ASHMEM_RUST mati dan
ASHMEM_C aktif. Implementasi C ashmem (drivers/staging/android/ashmem.c) TIDAK
mengekspor helper yang dipakai modul vendor:

  is_ashmem_file, ashmem_area_name, ashmem_area_size, ashmem_area_vmfile

Di baseline (RUST=y) simbol itu berasal dari ashmem_rust_exports.c. Karena
keempat simbol ada di KMI list GKI, build LTO thin gagal di
`kmi_symbol_list_strict_mode` ("Symbols missing from the ksymtab"). Script ini
menambahkan implementasi C yang semantiknya sama, sehingga ABI tetap utuh.

Idempotent. Dipanggil build.sh hanya saat LTO=thin.
"""
import pathlib
import sys

MARKER = "X6886_ASHMEM_C_EXPORTS"

BLOCK = """
/* {marker}: helper yang di baseline disediakan ashmem Rust (KMI list GKI).
 * Dipertahankan identik secara semantik agar modul vendor tetap bisa load
 * saat LTO thin mematikan CONFIG_RUST/ASHMEM_RUST.
 */
bool is_ashmem_file(struct file *file)
{{
	return file && file->f_op == &ashmem_fops;
}}
EXPORT_SYMBOL_GPL(is_ashmem_file);

int ashmem_area_name(struct file *file, char *name)
{{
	struct ashmem_area *asma;

	if (!name || !is_ashmem_file(file))
		return -EINVAL;

	asma = file->private_data;
	mutex_lock(&ashmem_mutex);
	memcpy(name, asma->name, ASHMEM_FULL_NAME_LEN);
	mutex_unlock(&ashmem_mutex);
	return 0;
}}
EXPORT_SYMBOL_GPL(ashmem_area_name);

long ashmem_area_size(struct file *file)
{{
	struct ashmem_area *asma;
	long size;

	if (!is_ashmem_file(file))
		return 0;

	asma = file->private_data;
	mutex_lock(&ashmem_mutex);
	size = asma->size;
	mutex_unlock(&ashmem_mutex);
	return size;
}}
EXPORT_SYMBOL_GPL(ashmem_area_size);

struct file *ashmem_area_vmfile(struct file *file)
{{
	struct ashmem_area *asma;

	if (!is_ashmem_file(file))
		return NULL;

	asma = file->private_data;
	mutex_lock(&ashmem_mutex);
	if (asma->file)
		get_file(asma->file);
	mutex_unlock(&ashmem_mutex);
	return asma->file;
}}
EXPORT_SYMBOL_GPL(ashmem_area_vmfile);
""".format(marker=MARKER)


def main():
    if len(sys.argv) != 2:
        sys.exit("usage: patch_ashmem_c_exports.py <kernel-src>")

    path = (pathlib.Path(sys.argv[1]) / "common" / "drivers" / "staging" /
            "android" / "ashmem.c")
    if not path.is_file():
        sys.exit(f"FATAL: ashmem.c tidak ditemukan: {path}")

    text = path.read_text()
    if MARKER in text:
        print("[=] ashmem.c sudah punya export helper C")
        return

    if "EXPORT_SYMBOL_GPL(is_ashmem_file)" in text:
        print("[=] ashmem.c sudah mengekspor is_ashmem_file")
        return

    path.write_text(text.rstrip("\n") + "\n" + BLOCK)
    print("[+] ashmem.c: tambah export is_ashmem_file/ashmem_area_*")


if __name__ == "__main__":
    main()
