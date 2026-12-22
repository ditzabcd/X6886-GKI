#!/usr/bin/env python3
"""Small, testable source adaptations from Mahiro's r7 Normal build script."""
import pathlib
import re
import sys


def set_config(text, key, value):
    pattern = rf"^(?:{re.escape(key)}=.*|# {re.escape(key)} is not set)$"
    line = f"{key}={value}"
    if re.search(pattern, text, re.M):
        return re.sub(pattern, lambda _: line, text, flags=re.M)
    return text.rstrip("\n") + "\n" + line + "\n"


def prepare(root):
    common = root / "common"
    p = common / "arch/arm64/configs/gki_defconfig"
    text = p.read_text()
    for key in ("CONFIG_KSU", "CONFIG_NOMOUNT"):
        text = set_config(text, key, "y")
    p.write_text(text)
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
