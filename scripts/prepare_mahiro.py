#!/usr/bin/env python3
"""Small, testable source adaptations from Mahiro's r7 Normal build script."""
import pathlib
import hashlib
import re
import sys


VOIDZMOUNT_HASHES = {
    "Kconfig": "61ad2062a1db6b2684ff0ba59ba388b7c4aebb3effb600fc5615ad1d970e8ec3",
    "Makefile": "053302af355b1390b77bfdb858b8c7b9cf9630dc036fd51c13f43ffb6093e674",
    "voidzmount.c": "c40e3d01f9dee1d863119cdce7b527d378485e35902421c00b07caae214377c5",
    "voidzmount.h": "9a8676ba07b92d775946c18e343faf2b6b9adaeb68c058a7e58feb3848dfd704",
}


def integrate_voidzmount(common, source):
    """Copy the pinned driver unchanged; reject unexpected standalone NoMount."""
    fs = common / "fs"
    for path in (common / "NoMount", fs / "nomount"):
        if path.exists() or path.is_symlink():
            raise ValueError("unexpected standalone NoMount source; refusing mixed drivers")
    kconfig = (fs / "Kconfig").read_text()
    makefile = (fs / "Makefile").read_text()
    if re.search(r'CONFIG_NOMOUNT|fs/nomount/|\bnomount/', kconfig + "\n" + makefile, re.I):
        raise ValueError("unexpected NoMount filesystem wiring")
    files = {name: (source / name).read_bytes() for name in VOIDZMOUNT_HASHES}
    for name, content in files.items():
        if hashlib.sha256(content).hexdigest() != VOIDZMOUNT_HASHES[name]:
            raise ValueError(f"pinned VoidZMount source mismatch: {name}")
    target = fs / "voidzmount"
    if target.is_symlink():
        raise ValueError("unexpected VoidZMount symlink")
    target.mkdir(exist_ok=True)
    for name, content in files.items():
        dest = target / name
        if dest.is_symlink():
            raise ValueError(f"unexpected VoidZMount file symlink: {name}")
        if not dest.exists() or dest.read_bytes() != content:
            dest.write_bytes(content)
    include = 'source "fs/voidzmount/Kconfig"'
    if include not in kconfig:
        endmenu = list(re.finditer(r'^endmenu\s*$', kconfig, re.M))
        if not endmenu:
            raise ValueError("missing filesystem Kconfig endmenu")
        pos = endmenu[-1].start()
        (fs / "Kconfig").write_text(kconfig[:pos] + include + "\n" + kconfig[pos:])
    rule = 'obj-$(CONFIG_VOIDZMOUNT) += voidzmount/'
    if rule not in makefile:
        (fs / "Makefile").write_text(makefile.rstrip("\n") + "\n" + rule + "\n")


def set_config(text, key, value):
    pattern = rf"^(?:{re.escape(key)}=.*|# {re.escape(key)} is not set)$"
    line = f"{key}={value}"
    if re.search(pattern, text, re.M):
        return re.sub(pattern, lambda _: line, text, flags=re.M)
    return text.rstrip("\n") + "\n" + line + "\n"


def mitigation_default(text):
    """Use the source enum, never a guessed machine-code offset or cmdline edit."""
    if not re.search(r'enum\s+cpu_mitigations\s*\{\s*CPU_MITIGATIONS_OFF\s*(?:=\s*0\s*)?,', text):
        raise ValueError("unexpected CPU mitigation enum; inspect source before changing")
    pattern = r'(\bstatic\s+enum\s+cpu_mitigations\s+cpu_mitigations\s+__ro_after_init\s*=\s*)([^;]+)(;)'
    matches = list(re.finditer(pattern, text))
    if len(matches) != 1:
        raise ValueError("expected one cpu_mitigations default declaration")
    match = matches[0]
    current = re.sub(r'\s+', '', match.group(2))
    allowed = re.fullmatch(r'CPU_MITIGATIONS_(?:OFF|AUTO|AUTO_NOSMT)|IS_ENABLED\(CONFIG_(?:CPU_MITIGATIONS|SPECULATION_MITIGATIONS)\)\?CPU_MITIGATIONS_AUTO:CPU_MITIGATIONS_OFF', current)
    if not allowed:
        raise ValueError("unknown cpu_mitigations initializer; inspect source before changing")
    return text[:match.start()] + match.group(1) + 'CPU_MITIGATIONS_OFF;' + text[match.end():]


def lz4_config(text, kconfig):
    choices = set(re.findall(r'^config (ZRAM_DEF_COMP_[A-Z0-9]+)\s*$', kconfig, re.M))
    if 'ZRAM_DEF_COMP_LZ4' not in choices or not re.search(r'^config ZRAM_BACKEND_LZ4\s*$', kconfig, re.M):
        raise ValueError("source does not declare the expected ZRAM LZ4 configuration")
    for key in sorted(choices):
        text = set_config(text, 'CONFIG_' + key, 'y' if key == 'ZRAM_DEF_COMP_LZ4' else 'n')
    text = set_config(text, 'CONFIG_ZRAM_BACKEND_LZ4', 'y')
    return set_config(text, 'CONFIG_ZRAM_DEF_COMP', '"lz4"')


def prepare(root):
    common = root / "common"
    integrate_voidzmount(common, pathlib.Path(__file__).resolve().parents[1] / "VoidZMount/src")
    p = common / "arch/arm64/configs/gki_defconfig"
    text = p.read_text()
    # NoMount is not installed; remove any stale defconfig request for it.
    text = re.sub(r'^(?:CONFIG_NOMOUNT=.*|# CONFIG_NOMOUNT is not set)\n?', '', text, flags=re.M)
    for key in ("CONFIG_KSU", "CONFIG_VOIDZMOUNT"):
        text = set_config(text, key, "y")
    text = lz4_config(text, (common / 'drivers/block/zram/Kconfig').read_text())
    p.write_text(text)
    p = common / 'kernel/cpu.c'
    p.write_text(mitigation_default(p.read_text()))
    # r7 changes the final output of setlocalversion, before compilation.
    p = common / "scripts/setlocalversion"
    lines = p.read_text().splitlines()
    if not lines or not lines[-1].startswith("echo "):
        raise ValueError("unexpected setlocalversion final line")
    lines[-1] = 'echo "6.12.58-android16-Voltaz-Stable-Low"'
    p.write_text("\n".join(lines) + "\n")

    # Match r7 protected-export handling (symbol export policy, not module CRC
    # or cryptographic signature verification). Never patch module/version.c.
    for p in (common / "android").glob("abi_gki_protected_exports_*"):
        p.unlink()
    p = common / "BUILD.bazel"
    text = p.read_text()
    text = re.sub(r'^\s*"protected_exports_list"\s*:\s*"android/abi_gki_protected_exports_aarch64",\s*$', '', text, flags=re.M)
    text = re.sub(r'^\s*protected_module_names_list\s*=\s*":gki_(?:aarch64|x86_64)_protected_module_names",\s*$', '', text, flags=re.M)
    text = re.sub(r'^.*check_defconfig\s*=.*\n', '', text, flags=re.M)
    anchor = '    name = "kernel_aarch64",\n'
    if text.count(anchor) != 1:
        raise ValueError("expected one kernel_aarch64 target")
    text = text.replace(anchor, anchor + '    check_defconfig = "disabled",\n', 1)
    p.write_text(text)
    p = common / "modules.bzl"
    p.write_text(re.sub(r'^protected_modules = \[.*\]$', 'protected_modules = []', p.read_text(), flags=re.M))
    p = common / "build.config.gki"
    if p.exists():
        p.write_text(p.read_text().replace("check_defconfig", ""))


def installer(text):
    if text.count("do.devicecheck=0") != 1 or "split_boot" not in text or "flash_boot" not in text:
        raise ValueError("unexpected upstream AnyKernel3 installer")
    if "Bypass-Image" in text or "bypass.patch" in text:
        raise ValueError("expected Normal-only installer")
    text = text.replace("do.devicecheck=0", "do.devicecheck=1", 1)
    text = text.replace("device.name1=\n", "device.name1=Infinix-X6886\n", 1)
    text = text.replace("device.name2=\n", "device.name2=X6886\n", 1)
    return text


if __name__ == "__main__":
    if len(sys.argv) == 3 and sys.argv[1] == "--installer":
        path = pathlib.Path(sys.argv[2])
        path.write_text(installer(path.read_text()))
    elif len(sys.argv) == 2:
        prepare(pathlib.Path(sys.argv[1]))
    else:
        raise SystemExit("usage: prepare_mahiro.py ROOT | --installer anykernel.sh")
