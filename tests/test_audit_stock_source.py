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


if __name__ == "__main__":
    unittest.main()
