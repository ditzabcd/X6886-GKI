import pathlib
import subprocess
import tempfile
import unittest


ROOT = pathlib.Path(__file__).resolve().parents[1]
COMPARE = ROOT / "scripts/compare_configs.py"


class CompareConfigsTest(unittest.TestCase):
    def compare(self, baseline, built, lto="none"):
        with tempfile.TemporaryDirectory() as tmp:
            base = pathlib.Path(tmp) / "baseline.config"
            new = pathlib.Path(tmp) / "built.config"
            base.write_text(baseline)
            new.write_text(built)
            return subprocess.run(
                ["python3", str(COMPARE), str(base), str(new), "--lto", lto],
                capture_output=True,
                text=True,
            )

    def test_kernelsu_section_and_disabled_defaults_are_allowed(self):
        baseline = "CONFIG_MODULES=y\n# CONFIG_KSU is not set\n"
        built = (
            "CONFIG_MODULES=y\n"
            'CONFIG_CC_VERSION_TEXT="Clang 20.0.0"\n'
            "#\n"
            "# KernelSU\n"
            "#\n"
            "CONFIG_KSU=y\n"
            "# CONFIG_KSU_DEBUG is not set\n"
            "# CONFIG_KSU_DISABLE_MANAGER is not set\n"
            "# CONFIG_KSU_DISABLE_POLICY is not set\n"
            "# end of KernelSU\n"
        )
        result = self.compare(baseline, built)
        self.assertEqual(result.returncode, 0, result.stderr + result.stdout)

    def test_blank_section_separator_is_allowed(self):
        result = self.compare("CONFIG_MODULES=y\n", "CONFIG_MODULES=y\n\n")
        self.assertEqual(result.returncode, 0, result.stderr + result.stdout)

    def test_unreviewed_kernelsu_option_is_rejected(self):
        result = self.compare("CONFIG_MODULES=y\n", "CONFIG_MODULES=y\nCONFIG_KSU_DEBUG=y\n")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("CONFIG_KSU_DEBUG=y", result.stdout)

    def test_malformed_allowed_key_is_rejected(self):
        result = self.compare("CONFIG_MODULES=y\n", "CONFIG_MODULES=y\nCONFIG_CC_VERSION_TEXT=x extra\n")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("CONFIG_CC_VERSION_TEXT=x extra", result.stdout)

    def test_unrelated_config_change_is_rejected(self):
        result = self.compare("CONFIG_MODULES=y\n", "# CONFIG_MODULES is not set\n")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("# CONFIG_MODULES is not set", result.stdout)

    def test_thin_specific_delta_is_only_allowed_for_thin(self):
        baseline = "CONFIG_RUST=y\n"
        built = "# CONFIG_RUST is not set\n"
        self.assertEqual(self.compare(baseline, built, "thin").returncode, 0)
        self.assertNotEqual(self.compare(baseline, built, "none").returncode, 0)

    def test_bbr3_default_is_explicitly_replaced_by_bbr(self):
        baseline = "CONFIG_DEFAULT_BBR3=y\n"
        built = "# CONFIG_DEFAULT_BBR3 is not set\nCONFIG_DEFAULT_BBR=y\n"
        result = self.compare(baseline, built)
        self.assertEqual(result.returncode, 0, result.stderr + result.stdout)

    def test_mahiro_defconfig_extra_namespace_change_is_rejected(self):
        baseline = "# CONFIG_SYSVIPC is not set\n"
        built = "CONFIG_SYSVIPC=y\n"
        result = self.compare(baseline, built, "thin")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("CONFIG_SYSVIPC=y", result.stdout)


if __name__ == "__main__":
    unittest.main()
