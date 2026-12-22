#!/usr/bin/env python3
"""Compare built kernel config with the known-good X6886 baseline."""

from __future__ import annotations

import argparse
import difflib
import re
import sys
from pathlib import Path


CONFIG_VALUE = r'(?:"(?:\\.|[^"\\])*"|[^\s]+)'

COMMON_ALLOW = (
    # Kconfig may add/remove blank section separators; they carry no setting.
    r"^$",
    r"^CONFIG_(CC_VERSION_TEXT|CC_VERSION|LD_VERSION|AS_VERSION|CLANG_VERSION|GCC_VERSION|LLD_VERSION|LOCALVERSION|LOCALVERSION_AUTO|KSU)=" + CONFIG_VALUE + r"$",
    r"^# CONFIG_KSU is not set$",
    r"^CONFIG_LTO(_NONE|_CLANG|_CLANG_THIN|_CLANG_FULL)?=" + CONFIG_VALUE + r"$",
    r"^# CONFIG_LTO(_NONE|_CLANG|_CLANG_THIN|_CLANG_FULL)? is not set$",
    r"^# Linux/arm64.*$",
    r"^CONFIG_ZRAM_DEF_COMP(_LZ4|_LZORLE)?=" + CONFIG_VALUE + r"$",
    r"^# CONFIG_ZRAM_DEF_COMP(_LZ4|_LZORLE)? is not set$",
    r"^CONFIG_DEFAULT_(BBR|CUBIC)=" + CONFIG_VALUE + r"$",
    r"^# CONFIG_DEFAULT_(BBR|CUBIC) is not set$",
    r"^CONFIG_DEFAULT_BBR3=y$",
    r"^# CONFIG_DEFAULT_BBR3 is not set$",
    r"^CONFIG_DEFAULT_TCP_CONG=" + CONFIG_VALUE + r"$",
    r"^CONFIG_ANDROID_BINDER_IPC_RUST_DUMMY=" + CONFIG_VALUE + r"$",
    r"^# CONFIG_ANDROID_BINDER_IPC_RUST_DUMMY is not set$",
    # KSU's setup adds a section to Kconfig output. These are comments or
    # disabled optional features; arbitrary CONFIG_KSU_* changes stay denied.
    r"^#$",
    r"^# KernelSU$",
    r"^# end of KernelSU$",
    r"^# CONFIG_KSU_(DEBUG|DISABLE_MANAGER|DISABLE_POLICY) is not set$",
)

THIN_ALLOW = (
    r"^CONFIG_RUST=" + CONFIG_VALUE + r"$",
    r"^# CONFIG_RUST is not set$",
    r"^CONFIG_RUST_[A-Z0-9_]+=" + CONFIG_VALUE + r"$",
    r"^# CONFIG_RUST_[A-Z0-9_]+ is not set$",
    r"^CONFIG_RUSTC_[A-Z0-9_]+=" + CONFIG_VALUE + r"$",
    r"^# CONFIG_RUSTC_[A-Z0-9_]+ is not set$",
    r"^CONFIG_ASHMEM_(RUST|C)=" + CONFIG_VALUE + r"$",
    r"^# CONFIG_ASHMEM_(RUST|C) is not set$",
    r"^CONFIG_ANDROID_BINDER_IPC_RUST=" + CONFIG_VALUE + r"$",
    r"^# CONFIG_ANDROID_BINDER_IPC_RUST is not set$",
    r"^CONFIG_BINDGEN_VERSION_TEXT=" + CONFIG_VALUE + r"$",
    r"^CONFIG_(GENKSYMS|GENDWARFKSYMS)=" + CONFIG_VALUE + r"$",
    r"^# CONFIG_(GENKSYMS|GENDWARFKSYMS) is not set$",
    r"^CONFIG_BLK_DEV_RUST_NULL=" + CONFIG_VALUE + r"$",
    r"^# CONFIG_BLK_DEV_RUST_NULL is not set$",
    r"^CONFIG_FRAME_WARN=" + CONFIG_VALUE + r"$",
)


def changed_lines(baseline: str, built: str) -> list[tuple[str, str]]:
    diff = difflib.unified_diff(
        baseline.splitlines(),
        built.splitlines(),
        fromfile="baseline",
        tofile="built",
        lineterm="",
    )
    changes = []
    for line in diff:
        if line.startswith(("--- ", "+++ ")) or not line.startswith(("+", "-")):
            continue
        changes.append((line[0], line[1:]))
    return changes


def allowed(line: str, lto: str) -> bool:
    patterns = COMMON_ALLOW + (THIN_ALLOW if lto == "thin" else ())
    return any(re.fullmatch(pattern, line) for pattern in patterns)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("baseline", type=Path)
    parser.add_argument("built", type=Path)
    parser.add_argument("--lto", choices=("none", "thin"), required=True)
    args = parser.parse_args()

    try:
        baseline = args.baseline.read_text(encoding="utf-8")
        built = args.built.read_text(encoding="utf-8")
    except OSError as exc:
        print(f"[config][FATAL] tidak dapat membaca config: {exc}", file=sys.stderr)
        return 1

    changes = changed_lines(baseline, built)
    bad = [(sign, line) for sign, line in changes if not allowed(line, args.lto)]
    if bad:
        for sign, line in bad[:40]:
            print(f"{sign}{line}")
        print(
            f"\n[config][FATAL] {len(bad)} baris config beda dari baseline "
            "-> risiko gagal boot; kembalikan ke stock",
            file=sys.stderr,
        )
        return 1

    if changes:
        print("[config][ok] config sama dengan baseline (hanya delta yang diizinkan)")
    else:
        print("[config][ok] config IDENTIK dengan baseline")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
