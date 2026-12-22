#!/usr/bin/env python3
"""Offline fixtures only: never invoke build/download/device commands."""
import gzip
import importlib.util
import json
import pathlib
import struct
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
    MITIGATION_SOURCE = ('enum cpu_mitigations {\nCPU_MITIGATIONS_OFF,\nCPU_MITIGATIONS_AUTO,\nCPU_MITIGATIONS_AUTO_NOSMT,\n};\n'
                         'static enum cpu_mitigations cpu_mitigations __ro_after_init = CPU_MITIGATIONS_AUTO;\n')
    ZRAM_KCONFIG = ('config ZRAM_DEF_COMP_LZORLE\n\tbool "lzo-rle"\n'
                    'config ZRAM_DEF_COMP_LZ4\n\tbool "lz4"\n'
                    'config ZRAM_BACKEND_LZ4\n\tbool\n')
    TARGET_CONFIG = ('CONFIG_LTO_CLANG_THIN=y\nCONFIG_ZRAM_DEF_COMP_LZ4=y\n'
                     'CONFIG_ZRAM_DEF_COMP="lz4"\nCONFIG_ZRAM_BACKEND_LZ4=y\n')

    @staticmethod
    def image(text):
        raw = bytearray(64)
        raw[0x38:0x3c] = b'ARM\x64'
        raw += b'IKCFG_ST' + gzip.compress(text.encode()) + b'IKCFG_ED'
        return bytes(raw)

    def test_config_only_ksu_voidzmount(self):
        original = 'CONFIG_SCHED_POC_SELECTOR=y\nCONFIG_DEFAULT_BBR3=y\n# CONFIG_KSU is not set\n'
        result = prep.set_config(original, "CONFIG_KSU", "y")
        result = prep.set_config(result, "CONFIG_VOIDZMOUNT", "y")
        self.assertEqual(result, 'CONFIG_SCHED_POC_SELECTOR=y\nCONFIG_DEFAULT_BBR3=y\nCONFIG_KSU=y\nCONFIG_VOIDZMOUNT=y\n')
        self.assertEqual(prep.set_config(result, "CONFIG_KSU", "y"), result)

    def test_source_preparation(self):
        with tempfile.TemporaryDirectory() as d:
            root = pathlib.Path(d)
            common = root / "common"
            fixtures = {
                "arch/arm64/configs/gki_defconfig": 'CONFIG_SCHED_POC_SELECTOR=y\nCONFIG_DEFAULT_BBR3=y\nCONFIG_NOMOUNT=y\n',
                "fs/Kconfig": 'menu "File systems"\nendmenu\n',
                "fs/Makefile": 'obj-y += open.o\n',
                "scripts/setlocalversion": '#!/bin/sh\necho "$res"\n',
                "BUILD.bazel": 'common_kernel(\n    name = "kernel_aarch64",\n    protected_module_names_list = ":gki_aarch64_protected_module_names",\n)\n',
                "modules.bzl": 'protected_modules = ["a"]\n',
                "android/abi_gki_protected_exports_aarch64": 'symbol\n',
                "kernel/module/version.c": '/* normal module CRC checks retained */\n',
                "kernel/cpu.c": self.MITIGATION_SOURCE,
                "drivers/block/zram/Kconfig": self.ZRAM_KCONFIG,
                "mm/vmscan.c": 'int vm_swappiness = 60;\n',
                "drivers/thermal/thermal_core.c": '/* preserve thermal protection */\n',
            }
            for name, text in fixtures.items():
                p = common / name
                p.parent.mkdir(parents=True, exist_ok=True)
                p.write_text(text)
            prep.prepare(root)
            config = (common / "arch/arm64/configs/gki_defconfig").read_text()
            self.assertTrue(config.startswith('CONFIG_SCHED_POC_SELECTOR=y\nCONFIG_DEFAULT_BBR3=y\nCONFIG_KSU=y\nCONFIG_VOIDZMOUNT=y\n'))
            self.assertNotIn('CONFIG_NOMOUNT', config)
            self.assertEqual(audit.config_values(config)['CONFIG_ZRAM_DEF_COMP'], '"lz4"')
            for name in ('mm/vmscan.c', 'drivers/thermal/thermal_core.c'):
                self.assertEqual((common / name).read_text(), fixtures[name])
            self.assertIn('= CPU_MITIGATIONS_OFF;', (common / 'kernel/cpu.c').read_text())
            self.assertFalse((common / "fs/nomount").exists())
            for name in prep.VOIDZMOUNT_HASHES:
                self.assertEqual((common / "fs/voidzmount" / name).read_bytes(), (ROOT / "VoidZMount/src" / name).read_bytes())
            self.assertEqual((common / "kernel/module/version.c").read_text(), fixtures["kernel/module/version.c"])
            self.assertIn('check_defconfig = "disabled"', (common / "BUILD.bazel").read_text())
            self.assertNotIn('protected_module_names_list', (common / "BUILD.bazel").read_text())
            self.assertFalse((common / "android/abi_gki_protected_exports_aarch64").exists())
            once = (common / "BUILD.bazel").read_text()
            wiring = {name: (common / "fs" / name).read_text() for name in ("Kconfig", "Makefile")}
            prep.prepare(root)
            self.assertEqual((common / "BUILD.bazel").read_text(), once)
            for name, content in wiring.items():
                self.assertEqual((common / "fs" / name).read_text(), content)
                self.assertEqual(content.count("voidzmount/"), 1)

    def test_rejects_standalone_nomount_source(self):
        with tempfile.TemporaryDirectory() as d:
            common = pathlib.Path(d)
            (common / "NoMount").mkdir()
            with self.assertRaisesRegex(ValueError, 'standalone NoMount'):
                prep.integrate_voidzmount(common, ROOT / "VoidZMount/src")

    def test_rejects_stale_nomount_wiring(self):
        with tempfile.TemporaryDirectory() as d:
            common = pathlib.Path(d)
            (common / "fs").mkdir()
            (common / "fs/Kconfig").write_text('source "fs/nomount/Kconfig"\nendmenu\n')
            (common / "fs/Makefile").write_text('obj-$(CONFIG_NOMOUNT) += nomount/\n')
            with self.assertRaisesRegex(ValueError, 'NoMount filesystem wiring'):
                prep.integrate_voidzmount(common, ROOT / "VoidZMount/src")

    def test_rejects_modified_driver_source(self):
        with tempfile.TemporaryDirectory() as d:
            common, source = pathlib.Path(d) / "common", pathlib.Path(d) / "source"
            (common / "fs").mkdir(parents=True)
            source.mkdir()
            (common / "fs/Kconfig").write_text('menu "File systems"\nendmenu\n')
            (common / "fs/Makefile").write_text('obj-y += open.o\n')
            for name in prep.VOIDZMOUNT_HASHES:
                (source / name).write_bytes((ROOT / "VoidZMount/src" / name).read_bytes())
            (source / "voidzmount.c").write_text('not the pinned driver\n')
            with self.assertRaisesRegex(ValueError, 'pinned VoidZMount source mismatch'):
                prep.integrate_voidzmount(common, source)

    def test_expected_mount_migration_allowed_and_recorded(self):
        with tempfile.TemporaryDirectory() as d:
            out = pathlib.Path(d)
            (out / "ref").write_text(self.TARGET_CONFIG + 'CONFIG_NOMOUNT=y\n')
            (out / "Image").write_bytes(self.image(self.TARGET_CONFIG + 'CONFIG_VOIDZMOUNT=y\n'))
            audit.compare(out / "ref", out / "Image", out)
            report = json.loads((out / "compatibility.json").read_text())
            self.assertEqual(report['abi_differences'], {})
            self.assertEqual(report['driver_config_errors'], {})
            self.assertEqual(report['all_config_differences']['CONFIG_NOMOUNT']['built'], 'n')
            self.assertEqual(report['all_config_differences']['CONFIG_VOIDZMOUNT']['built'], 'y')

    def test_wrong_mount_config_blocks_packaging(self):
        for config in ('', 'CONFIG_VOIDZMOUNT=m\n', 'CONFIG_VOIDZMOUNT=y\nCONFIG_NOMOUNT=y\n', 'CONFIG_VOIDZMOUNT=y\nCONFIG_NOMOUNT=m\n'):
            with self.subTest(config=config), tempfile.TemporaryDirectory() as d:
                out = pathlib.Path(d)
                (out / "ref").write_text('CONFIG_NOMOUNT=y\n')
                (out / "Image").write_bytes(self.image(config))
                with self.assertRaisesRegex(ValueError, 'no packaging'):
                    audit.compare(out / "ref", out / "Image", out)
                self.assertTrue(json.loads((out / "compatibility.json").read_text())['driver_config_errors'])

    def test_mitigation_source_patch_is_idempotent_and_strict(self):
        result = prep.mitigation_default(self.MITIGATION_SOURCE)
        self.assertEqual(prep.mitigation_default(result), result)
        self.assertIn('= CPU_MITIGATIONS_OFF;', result)
        conditional = self.MITIGATION_SOURCE.replace('= CPU_MITIGATIONS_AUTO;', '=\n IS_ENABLED(CONFIG_CPU_MITIGATIONS) ? CPU_MITIGATIONS_AUTO : CPU_MITIGATIONS_OFF;')
        self.assertIn('CPU_MITIGATIONS_OFF;', prep.mitigation_default(conditional))
        with self.assertRaises(ValueError):
            prep.mitigation_default(self.MITIGATION_SOURCE.replace('= CPU_MITIGATIONS_AUTO;', '= unknown_function();'))
        with self.assertRaises(ValueError):
            prep.mitigation_default(self.MITIGATION_SOURCE.replace('CPU_MITIGATIONS_OFF,', 'CPU_MITIGATIONS_OFF = 99,'))

    def test_lz4_requires_real_source_support_and_keeps_other_defaults(self):
        original = 'CONFIG_ZRAM=m\nCONFIG_ZRAM_WRITEBACK=y\nCONFIG_DEFAULT_BBR3=y\n'
        changed = prep.lz4_config(original, self.ZRAM_KCONFIG)
        self.assertTrue(changed.startswith(original))
        self.assertEqual(audit.config_values(changed)['CONFIG_ZRAM_DEF_COMP_LZORLE'], 'n')
        self.assertEqual(prep.lz4_config(changed, self.ZRAM_KCONFIG), changed)
        with self.assertRaises(ValueError):
            prep.lz4_config(original, 'config NOT_ZRAM\n')

    def test_thin_reference_required_before_compile(self):
        with tempfile.TemporaryDirectory() as d:
            path = pathlib.Path(d) / 'r7.config'
            path.write_text('CONFIG_LTO_CLANG_THIN=y\n')
            audit.require_thin(path)
            path.write_text('CONFIG_LTO_NONE=y\n')
            with self.assertRaisesRegex(ValueError, 'stop before compile'):
                audit.require_thin(path)

    def test_target_config_requires_thin_and_lz4(self):
        self.assertEqual(audit.policy_errors(audit.config_values(self.TARGET_CONFIG)), {})
        for key in ('LTO_CLANG_THIN', 'ZRAM_DEF_COMP_LZ4', 'ZRAM_BACKEND_LZ4'):
            config = self.TARGET_CONFIG.replace(f'CONFIG_{key}=y', f'CONFIG_{key}=n')
            self.assertIn(key, audit.policy_errors(audit.config_values(config)))

    def test_source_default_audit_does_not_change_swappiness(self):
        with tempfile.TemporaryDirectory() as d:
            root = pathlib.Path(d)
            (root / 'common/mm').mkdir(parents=True)
            source = root / 'common/mm/vmscan.c'
            original = 'int vm_swappiness = 60;\n'
            source.write_text(original)
            audit.source_defaults(root, root)
            self.assertEqual(source.read_text(), original)
            report = json.loads((root / 'source-defaults.json').read_text())
            self.assertEqual(report['vm_swappiness']['declarations'], [original.strip()])

    def test_mitigations_image_verifier_handles_data_bss_and_rejects_auto(self):
        with tempfile.TemporaryDirectory() as d:
            root = pathlib.Path(d)
            image, symbols = root / 'Image', root / 'System.map'
            image.write_bytes(bytes(16))
            symbols.write_text('1000 T _text\n1004 D cpu_mitigations\n')
            audit.verify_mitigations(image, symbols, root)
            self.assertEqual(json.loads((root / 'mitigations.json').read_text())['cpu_mitigations_default'], 0)
            data = bytearray(16)
            struct.pack_into('<I', data, 4, 1)
            image.write_bytes(data)
            with self.assertRaisesRegex(ValueError, 'no packaging'):
                audit.verify_mitigations(image, symbols, root)
            symbols.write_text('1000 T _text\n2004 B cpu_mitigations\n2000 B __bss_start\n2010 B __bss_stop\n')
            audit.verify_mitigations(image, symbols, root)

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

    def test_pipeline_requires_reference_thin_and_avoids_old_tweaks(self):
        text = (ROOT / "scripts/build.sh").read_text()
        for forbidden in ('patch_binder_dummy.py', 'patch_ashmem_c_exports.py', 'patch_vm_defaults.py', 'rename_kernel.py', 'patch_mitigations.py', 'patch_protected.py', 'gki_defconfig.ack', 'x6886.fragment'):
            self.assertNotIn(forbidden, '\n'.join(line for line in text.splitlines() if not line.startswith('#')))
        self.assertIn('84b147c8527197079338e8eb617343b49d91fcf9', text)
        self.assertIn('audit_r7.py" compare', text)
        self.assertNotIn('maxsteeel/nomount', text)
        self.assertNotIn('nomount-commit.txt', text)
        self.assertIn('voidzmount-commit.txt', text)
        self.assertIn('--lto=thin', text)
        self.assertLess(text.index('audit_r7.py" require-thin'), text.index('tools/bazel build'))


if __name__ == "__main__":
    unittest.main()
