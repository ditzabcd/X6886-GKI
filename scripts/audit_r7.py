#!/usr/bin/env python3
"""Inspect r7 Normal and fail closed on core ABI/config drift. No device access."""
import gzip
import hashlib
import json
import pathlib
import sys
import zipfile

REFERENCE_SHA = "c7967bfb4c25e9781fff9c4e9834ff42e6f635610cbb919d715bccee7988d94e"
REFERENCE_SIZE = 38837346
ABI_KEYS = (
    "LTO_NONE", "LTO_CLANG_THIN", "LTO_CLANG_FULL", "RUST", "ASHMEM_C",
    "ASHMEM_RUST", "ANDROID_BINDER_IPC_RUST", "ANDROID_BINDER_IPC_RUST_DUMMY",
    "GENDWARFKSYMS", "GENKSYMS", "EXTENDED_MODVERSIONS", "MODVERSIONS",
    "MODULES", "CFI_CLANG", "CFI_ICALL_NORMALIZE_INTEGERS", "ARM64_4K_PAGES",
    "INIT_ON_ALLOC_DEFAULT_ON", "KSU", "NOMOUNT", "SCHED_POC_SELECTOR",
)


def extract_config(image):
    if image[0x38:0x3c] != b"ARM\x64":
        raise ValueError("expected raw ARM64 Image like r7 Normal")
    start = image.index(b"IKCFG_ST") + 8
    end = image.index(b"IKCFG_ED", start)
    return gzip.decompress(image[start:end]).decode("utf-8")


def config_values(text):
    result = {}
    for line in text.splitlines():
        if line.startswith("CONFIG_") and "=" in line:
            key, value = line.split("=", 1)
            result[key] = value
        elif line.startswith("# CONFIG_") and line.endswith(" is not set"):
            result[line[2:-11]] = "n"
    return result


def abi_diff(reference, built):
    a, b = config_values(reference), config_values(built)
    return {key: {"r7": a.get("CONFIG_" + key, "n"), "built": b.get("CONFIG_" + key, "n")}
            for key in ABI_KEYS if a.get("CONFIG_" + key, "n") != b.get("CONFIG_" + key, "n")}


def reference(path, out):
    data = path.read_bytes()
    if len(data) != REFERENCE_SIZE or hashlib.sha256(data).hexdigest() != REFERENCE_SHA:
        raise ValueError("r7 release asset size/digest differs from verified metadata")
    with zipfile.ZipFile(path) as z:
        # Deliberately select Image, never Bypass-Image and never extract ZIP paths.
        config = extract_config(z.read("Image"))
    (out / "r7.config").write_text(config)
    values = config_values(config)
    report = {key: values.get("CONFIG_" + key, "n") for key in ABI_KEYS}
    (out / "r7-reference.json").write_text(json.dumps(report, indent=2) + "\n")
    print("r7 Normal actual config:", json.dumps(report, sort_keys=True))


def compare(path, image, out):
    ref = path.read_text()
    built = extract_config(image.read_bytes())
    (out / "built.config").write_text(built)
    diff = abi_diff(ref, built)
    a, b = config_values(ref), config_values(built)
    all_delta = {key: {"r7": a.get(key, "n"), "built": b.get(key, "n")}
                 for key in sorted(a.keys() | b.keys()) if a.get(key, "n") != b.get(key, "n")}
    (out / "compatibility.json").write_text(json.dumps({
        "abi_differences": diff, "all_config_differences": all_delta,
        "device_boot_tested": False,
    }, indent=2) + "\n")
    print("r7 vs build ABI/config differences:", json.dumps(diff, sort_keys=True))
    if diff:
        raise ValueError("core ABI/config differs from booting r7 Normal; no packaging")


def package(path, image):
    with zipfile.ZipFile(path) as z:
        if z.testzip() is not None:
            raise ValueError("ZIP CRC failure")
        names = z.namelist()
        if any(pathlib.PurePosixPath(n).name in ("Bypass-Image", "Image.lz4", "bypass.patch") for n in names):
            raise ValueError("only r7 Normal raw Image is allowed")
        if z.read("Image") != image.read_bytes():
            raise ValueError("packaged Image differs from audited Image")
        script = z.read("anykernel.sh").decode()
        for token in ("block=boot", "is_slot_device=auto", "do.devicecheck=1", "device.name1=Infinix-X6886", "split_boot", "unpack_ramdisk", "write_boot", "flash_boot"):
            if token not in script:
                raise ValueError(f"installer missing {token}")
    print("Normal-only AnyKernel3 ZIP verified")


if __name__ == "__main__":
    args = [pathlib.Path(p) for p in sys.argv[2:]]
    if sys.argv[1] == "reference":
        reference(*args)
    elif sys.argv[1] == "compare":
        compare(*args)
    elif sys.argv[1] == "package":
        package(*args)
    else:
        raise SystemExit("unknown audit mode")
