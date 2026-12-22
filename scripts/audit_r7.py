#!/usr/bin/env python3
"""Inspect r7 Normal and fail closed on core ABI/config drift. No device access."""
import gzip
import hashlib
import json
import pathlib
import re
import struct
import sys
import zipfile

REFERENCE_SHA = "c7967bfb4c25e9781fff9c4e9834ff42e6f635610cbb919d715bccee7988d94e"
REFERENCE_SIZE = 38837346
ABI_KEYS = (
    "LTO_NONE", "LTO_CLANG_THIN", "LTO_CLANG_FULL", "RUST", "ASHMEM_C",
    "ASHMEM_RUST", "ANDROID_BINDER_IPC_RUST", "ANDROID_BINDER_IPC_RUST_DUMMY",
    "GENDWARFKSYMS", "GENKSYMS", "EXTENDED_MODVERSIONS", "MODVERSIONS",
    "MODULES", "CFI_CLANG", "CFI_ICALL_NORMALIZE_INTEGERS", "ARM64_4K_PAGES",
    "INIT_ON_ALLOC_DEFAULT_ON", "KSU", "SCHED_POC_SELECTOR",
)
DRIVER_KEYS = ("NOMOUNT", "VOIDZMOUNT")
LTO_POLICY = {"LTO_NONE": "n", "LTO_CLANG_THIN": "y", "LTO_CLANG_FULL": "n"}
ZRAM_POLICY = {"ZRAM_DEF_COMP_LZ4": "y", "ZRAM_DEF_COMP": '"lz4"', "ZRAM_BACKEND_LZ4": "y"}


def source_defaults(root, out):
    targets = {
        'mm/vmscan.c': ('vm_swappiness',),
        'mm/swap.c': ('page_cluster',),
        'fs/dcache.c': ('sysctl_vfs_cache_pressure',),
        'mm/page-writeback.c': ('dirty_background_ratio', 'vm_dirty_ratio',
                                'dirty_expire_interval', 'dirty_writeback_interval'),
        'mm/compaction.c': ('sysctl_compaction_proactiveness',),
    }
    report = {}
    for name, symbols in targets.items():
        path = root / 'common' / name
        text = path.read_text() if path.is_file() else ''
        for symbol in symbols:
            pattern = r'^[ \t]*(?:(?:static|unsigned|int|long|__read_mostly|__ro_after_init)\s+)+' + re.escape(symbol) + r'\b[^;]*;'
            matches = re.findall(pattern, text, re.M)
            report[symbol] = {'source': name, 'declarations': matches,
                              'status': 'unmodified Mahiro source; runtime may be overridden by XOS'}
    (out / 'source-defaults.json').write_text(json.dumps(report, indent=2) + '\n')


def driver_errors(values):
    expected = {"NOMOUNT": "n", "VOIDZMOUNT": "y"}
    return {key: {"expected": value, "built": values.get("CONFIG_" + key, "n")}
            for key, value in expected.items() if values.get("CONFIG_" + key, "n") != value}


def policy_errors(values):
    return {key: {"expected": value, "built": values.get("CONFIG_" + key, "n")}
            for key, value in (LTO_POLICY | ZRAM_POLICY).items()
            if values.get("CONFIG_" + key, "n") != value}


def require_thin(path):
    values = config_values(path.read_text())
    if any(values.get('CONFIG_' + key, 'n') != value for key, value in LTO_POLICY.items()):
        raise ValueError("r7 actual config is not ThinLTO; stop before compile instead of assuming equivalence")
    print('r7 actual IKCONFIG confirms ThinLTO')


def verify_mitigations(image, map_path, out):
    symbols = {}
    for line in map_path.read_text().splitlines():
        parts = line.split()
        if len(parts) == 3:
            symbols.setdefault(parts[2], []).append(int(parts[0], 16))
    if any(len(symbols.get(key, [])) != 1 for key in ('_text', 'cpu_mitigations')):
        raise ValueError('missing or ambiguous mitigation symbol; no packaging')
    address = symbols['cpu_mitigations'][0]
    start, end = symbols.get('__bss_start', []), symbols.get('__bss_stop', [])
    if len(start) == len(end) == 1 and start[0] <= address < end[0]:
        value = 0
    else:
        data = image.read_bytes()
        offset = address - symbols['_text'][0]
        if offset < 0 or offset + 4 > len(data):
            raise ValueError('mitigation symbol outside Image; no packaging')
        value = struct.unpack_from('<I', data, offset)[0]
    (out / 'mitigations.json').write_text(json.dumps({
        'cpu_mitigations_default': value, 'requested': 'OFF',
        'runtime_verified': False, 'thermal_protection_modified': False,
    }, indent=2) + '\n')
    if value != 0:
        raise ValueError('mitigations OFF default not present in Image; no packaging')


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
    report = {key: values.get("CONFIG_" + key, "n") for key in ABI_KEYS + DRIVER_KEYS}
    (out / "r7-reference.json").write_text(json.dumps(report, indent=2) + "\n")
    print("r7 Normal actual config:", json.dumps(report, sort_keys=True))


def compare(path, image, out):
    ref = path.read_text()
    built = extract_config(image.read_bytes())
    (out / "built.config").write_text(built)
    diff = abi_diff(ref, built)
    a, b = config_values(ref), config_values(built)
    mount_errors = driver_errors(b)
    target_errors = policy_errors(b)
    all_delta = {key: {"r7": a.get(key, "n"), "built": b.get(key, "n")}
                 for key in sorted(a.keys() | b.keys()) if a.get(key, "n") != b.get(key, "n")}
    (out / "compatibility.json").write_text(json.dumps({
        "abi_differences": diff, "all_config_differences": all_delta,
        "driver_config_errors": mount_errors,
        "target_config_errors": target_errors,
        "intentional_driver_change": "NoMount removed; VoidZMount built-in",
        "intentional_defaults": "LZ4 compression; CPU mitigations OFF; VM/swappiness unchanged",
        "device_boot_tested": False,
    }, indent=2) + "\n")
    print("r7 vs build ABI/config differences:", json.dumps(diff, sort_keys=True))
    if diff or mount_errors or target_errors:
        raise ValueError("core ABI/config differs from r7 or requested target config is wrong; no packaging")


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
    elif sys.argv[1] == "require-thin":
        require_thin(*args)
    elif sys.argv[1] == "verify-mitigations":
        verify_mitigations(*args)
    elif sys.argv[1] == "source-defaults":
        source_defaults(*args)
    else:
        raise SystemExit("unknown audit mode")
