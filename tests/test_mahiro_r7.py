#!/usr/bin/env python3
"""Offline fixtures only: never invoke build/download/device commands."""
import gzip
import importlib.util
import json
import pathlib
import tempfile
import unittest
import zipfile

ROOT = pathlib.Path(__file__).resolve().parents[1]


def load(name):
    spec = importlib.util.spec_from_file_location(name, ROOT / "scripts" / (name + ".py"))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


prep = load("prepare_mahiro")
audit = load("audit_r7")


class MahiroR7Tests(unittest.TestCase):
    @staticmethod
    def image(text):
        raw = bytearray(64)
        raw[0x38:0x3c] = b'ARM\x64'
        raw += b'IKCFG_ST' + gzip.compress(text.encode()) + b'IKCFG_ED'
        return bytes(raw)

    def test_config_only_ksu_nomount(self):
        original = 'CONFIG_SCHED_POC_SELECTOR=y\nCONFIG_DEFAULT_BBR3=y\n# CONFIG_KSU is not set\n'
        result = prep.set_config(original, "CONFIG_KSU", "y")
        result = prep.set_config(result, "CONFIG_NOMOUNT", "y")
        self.assertEqual(result, 'CONFIG_SCHED_POC_SELECTOR=y\nCONFIG_DEFAULT_BBR3=y\nCONFIG_KSU=y\nCONFIG_NOMOUNT=y\n')
        self.assertEqual(prep.set_config(result, "CONFIG_KSU", "y"), result)

    def test_source_preparation(self):
        with tempfile.TemporaryDirectory() as d:
            root = pathlib.Path(d)
            common = root / "common"
            fixtures = {
                "arch/arm64/configs/gki_defconfig": 'CONFIG_SCHED_POC_SELECTOR=y\nCONFIG_DEFAULT_BBR3=y\n',
                "scripts/setlocalversion": '#!/bin/sh\necho "$res"\n',
                "BUILD.bazel": 'common_kernel(\n    name = "kernel_aarch64",\n    protected_module_names_list = ":gki_aarch64_protected_module_names",\n)\n',
                "modules.bzl": 'protected_modules = ["a"]\n',
                "android/abi_gki_protected_exports_aarch64": 'symbol\n',
                "kernel/module/version.c": '/* normal module CRC checks retained */\n',
            }
            for name, text in fixtures.items():
                p = common / name
                p.parent.mkdir(parents=True, exist_ok=True)
                p.write_text(text)
            prep.prepare(root)
            config = (common / "arch/arm64/configs/gki_defconfig").read_text()
            self.assertEqual(config, fixtures["arch/arm64/configs/gki_defconfig"] + 'CONFIG_KSU=y\nCONFIG_NOMOUNT=y\n')
            self.assertEqual((common / "kernel/module/version.c").read_text(), fixtures["kernel/module/version.c"])
            self.assertIn('check_defconfig = "disabled"', (common / "BUILD.bazel").read_text())
            self.assertNotIn('protected_module_names_list', (common / "BUILD.bazel").read_text())
            self.assertFalse((common / "android/abi_gki_protected_exports_aarch64").exists())
            once = (common / "BUILD.bazel").read_text()
            prep.prepare(root)
            self.assertEqual((common / "BUILD.bazel").read_text(), once)

    def test_config_extraction(self):
        text = 'CONFIG_LTO_NONE=y\n# CONFIG_RUST is not set\n'
        raw = bytearray(64)
        raw[0x38:0x3c] = b'ARM\x64'
        raw += b'IKCFG_ST' + gzip.compress(text.encode()) + b'IKCFG_ED'
        self.assertEqual(audit.extract_config(raw), text)
        self.assertEqual(audit.config_values(text)["CONFIG_RUST"], "n")

    def test_invalid_image_fails(self):
        with self.assertRaises(ValueError):
            audit.extract_config(b'not a kernel')

    def test_missing_config_fails(self):
        raw = bytearray(64)
        raw[0x38:0x3c] = b'ARM\x64'
        with self.assertRaises(ValueError):
            audit.extract_config(raw)

    def test_reference_digest_mismatch_fails(self):
        with tempfile.TemporaryDirectory() as d:
            path = pathlib.Path(d) / 'bad.zip'
            path.write_bytes(b'not the release artifact')
            with self.assertRaisesRegex(ValueError, 'size/digest'):
                audit.reference(path, pathlib.Path(d))

    def test_compare_records_drift_before_failing(self):
        with tempfile.TemporaryDirectory() as d:
            out = pathlib.Path(d)
            (out / 'ref').write_text('CONFIG_LTO_NONE=y\n')
            (out / 'Image').write_bytes(self.image('CONFIG_LTO_CLANG_THIN=y\n'))
            with self.assertRaisesRegex(ValueError, 'no packaging'):
                audit.compare(out / 'ref', out / 'Image', out)
            report = json.loads((out / 'compatibility.json').read_text())
            self.assertIn('LTO_NONE', report['abi_differences'])
            self.assertFalse(report['device_boot_tested'])

    def test_package_normal_and_rejects_extra_kernel(self):
        with tempfile.TemporaryDirectory() as d:
            out = pathlib.Path(d)
            image = out / 'Image'
            image.write_bytes(self.image('CONFIG_KSU=y\n'))
            script = 'block=boot\nis_slot_device=auto\ndo.devicecheck=1\ndevice.name1=Infinix-X6886\nsplit_boot\nunpack_ramdisk\nwrite_boot\nflash_boot\n'
            zip_path = out / 'test.zip'
            with zipfile.ZipFile(zip_path, 'w') as z:
                z.writestr('Image', image.read_bytes())
                z.writestr('anykernel.sh', script)
            audit.package(zip_path, image)
            with zipfile.ZipFile(zip_path, 'a') as z:
                z.writestr('Bypass-Image', b'bad')
            with self.assertRaisesRegex(ValueError, 'only r7 Normal'):
                audit.package(zip_path, image)

    def test_package_rejects_replaced_image(self):
        with tempfile.TemporaryDirectory() as d:
            out = pathlib.Path(d)
            (out / 'Image').write_bytes(self.image('CONFIG_KSU=y\n'))
            with zipfile.ZipFile(out / 'bad.zip', 'w') as z:
                z.writestr('Image', b'different')
            with self.assertRaisesRegex(ValueError, 'differs'):
                audit.package(out / 'bad.zip', out / 'Image')

    def test_thin_vs_none_rejected(self):
        diff = audit.abi_diff('CONFIG_LTO_NONE=y\n', 'CONFIG_LTO_CLANG_THIN=y\n')
        self.assertEqual(set(diff), {"LTO_NONE", "LTO_CLANG_THIN"})

    def test_crc_and_rust_drift_rejected(self):
        for key in ("GENDWARFKSYMS", "EXTENDED_MODVERSIONS", "RUST", "ASHMEM_RUST", "MODVERSIONS", "CFI_CLANG"):
            self.assertIn(key, audit.abi_diff(f'CONFIG_{key}=y\n', ''))

    def test_nonabi_delta_reportable(self):
        self.assertEqual(audit.abi_diff('CONFIG_SCHED_BORE=y\n', '# CONFIG_SCHED_BORE is not set\n'), {})

    def test_installer_keeps_upstream_sequence(self):
        text = 'do.devicecheck=0\ndevice.name1=\ndevice.name2=\nsplit_boot\nunpack_ramdisk\nwrite_boot\nflash_boot\n'
        expected = text.replace('do.devicecheck=0', 'do.devicecheck=1').replace('device.name1=\n', 'device.name1=Infinix-X6886\n').replace('device.name2=\n', 'device.name2=X6886\n')
        self.assertEqual(prep.installer(text), expected)
        with self.assertRaises(ValueError):
            prep.installer(text + 'Bypass-Image\n')

    def test_pipeline_no_forced_thin_or_old_tweaks(self):
        text = (ROOT / "scripts/build.sh").read_text()
        for forbidden in ('--lto=', 'patch_binder_dummy.py', 'patch_ashmem_c_exports.py', 'patch_vm_defaults.py', 'rename_kernel.py', 'patch_mitigations.py', 'patch_protected.py', 'gki_defconfig.ack', 'x6886.fragment'):
            self.assertNotIn(forbidden, '\n'.join(line for line in text.splitlines() if not line.startswith('#')))
        self.assertIn('84b147c8527197079338e8eb617343b49d91fcf9', text)
        self.assertIn('audit_r7.py" compare', text)


if __name__ == "__main__":
    unittest.main()
