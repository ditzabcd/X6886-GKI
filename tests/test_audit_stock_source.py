import pathlib
import subprocess
import tempfile
import unittest


ROOT = pathlib.Path(__file__).resolve().parents[1]
AUDIT = ROOT / "scripts/audit-stock-source.sh"


class StockSourceAuditTest(unittest.TestCase):
    def run_audit(self, files):
        with tempfile.TemporaryDirectory() as tmp:
            common = pathlib.Path(tmp) / "common"
            baseline = {
                "kernel/sched/Makefile": "obj-y += fair.o\n",
                "drivers/cpufreq/Kconfig": "menu \"CPU Frequency scaling\"\nendmenu\n",
                "drivers/Kconfig": "menu \"Device Drivers\"\nendmenu\n",
                "fs/Makefile": "obj-$(CONFIG_VOIDZMOUNT) += voidzmount/\n",
                "fs/Kconfig": 'source "fs/voidzmount/Kconfig"\n',
                "fs/voidzmount/Kconfig": "config VOIDZMOUNT\n\ttristate \"VoidZMount\"\n",
                "fs/voidzmount/Makefile": "obj-$(CONFIG_VOIDZMOUNT) += voidzmount.o\n",
                "fs/voidzmount/voidzmount.c": "/* pinned driver source */\n",
                "fs/voidzmount/voidzmount.h": "/* pinned driver header */\n",
            }
            files = {**baseline, **files}
            for relative, content in files.items():
                target = common / relative
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_text(content)
            return subprocess.run(
                ["bash", str(AUDIT), tmp], capture_output=True, text=True
            )

    def test_stock_roccat_koneplus_and_ti_smartreflex_are_allowed(self):
        result = self.run_audit(
            {
                "kernel/sched/Makefile": "obj-y += fair.o\n",
                "drivers/hid/hid-roccat-koneplus.c": "/* Roccat mouse */\n",
                "drivers/soc/ti/smartreflex.c": "/* TI SmartReflex */\n",
            }
        )
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_oplus_driver_is_rejected(self):
        result = self.run_audit(
            {"drivers/soc/oplus/power.c": "CONFIG_OPLUS_POWER\n"}
        )
        self.assertNotEqual(result.returncode, 0)

    def test_reflex_governor_symbol_is_rejected(self):
        result = self.run_audit(
            {"drivers/cpufreq/reflex.c": "CONFIG_CPU_FREQ_GOV_REFLEX\n"}
        )
        self.assertNotEqual(result.returncode, 0)

    def test_poc_selector_is_rejected(self):
        result = self.run_audit(
            {"kernel/sched/poc_selector.c": "/* POC selector */\n"}
        )
        self.assertNotEqual(result.returncode, 0)

    def test_bore_reference_is_rejected(self):
        result = self.run_audit(
            {"kernel/sched/Makefile": "obj-y += bore.o\n"}
        )
        self.assertNotEqual(result.returncode, 0)

    def test_workflow_audit_text_does_not_count_as_kernel_source(self):
        result = self.run_audit(
            {".github/workflows/prepare.yml": "test ! -e kernel/sched/poc_selector.c\n"}
        )
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_nomount_reference_is_rejected(self):
        result = self.run_audit(
            {"fs/Makefile": "obj-$(CONFIG_NOMOUNT) += nomount/\n"}
        )
        self.assertNotEqual(result.returncode, 0)

    def test_upstream_bpftool_nomount_and_fs_nodoc_are_allowed(self):
        result = self.run_audit(
            {
                "tools/bpf/bpftool/main.c": '{ "nomount", no_argument },\n',
                "Documentation/filesystems/porting.rst": "FS_NOMOUNT is gone.\n",
            }
        )
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_standalone_nomount_filesystem_is_rejected(self):
        result = self.run_audit(
            {"fs/nomount/Makefile": "obj-y += nomount.o\n"}
        )
        self.assertNotEqual(result.returncode, 0)

    def test_missing_voidzmount_is_rejected(self):
        with tempfile.TemporaryDirectory() as tmp:
            common = pathlib.Path(tmp) / "common"
            (common / "kernel/sched").mkdir(parents=True)
            (common / "drivers").mkdir(parents=True)
            (common / "fs").mkdir(parents=True)
            result = subprocess.run(
                ["bash", str(AUDIT), tmp], capture_output=True, text=True
            )
        self.assertNotEqual(result.returncode, 0)


if __name__ == "__main__":
    unittest.main()
