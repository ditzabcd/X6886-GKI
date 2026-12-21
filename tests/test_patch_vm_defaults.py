import pathlib
import struct
import sys
import tempfile
import unittest

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1]))
from scripts import patch_vm_defaults


class PatchVmDefaultsTest(unittest.TestCase):
    def test_implicit_zero_compaction_default_is_supported(self):
        with tempfile.TemporaryDirectory() as tmp:
            common = pathlib.Path(tmp) / "common"
            (common / "mm").mkdir(parents=True)
            (common / "mm/page-writeback.c").write_text(
                "static int dirty_background_ratio = 10;\n"
                "static int vm_dirty_ratio = 20;\n"
            )
            (common / "mm/compaction.c").write_text(
                "static unsigned int __read_mostly "
                "sysctl_compaction_proactiveness;\n"
            )
            (common / "mm/vmscan.c").write_text("int vm_swappiness = 60;\n")

            patch_vm_defaults.patch_source(pathlib.Path(tmp))
            compaction = (common / "mm/compaction.c").read_text()
            self.assertIn("sysctl_compaction_proactiveness = 0;", compaction)
            self.assertIn("dirty_background_ratio = 5;", (common / "mm/page-writeback.c").read_text())
            self.assertIn("vm_dirty_ratio = 15;", (common / "mm/page-writeback.c").read_text())
            self.assertIn("vm_swappiness = 45;", (common / "mm/vmscan.c").read_text())

            patch_vm_defaults.patch_source(pathlib.Path(tmp))
            self.assertEqual(compaction, (common / "mm/compaction.c").read_text())

    def test_verify_accepts_zero_initialized_bss_symbol(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = pathlib.Path(tmp)
            image = bytearray(64)
            struct.pack_into("<I", image, 0, 5)
            struct.pack_into("<I", image, 4, 15)
            struct.pack_into("<I", image, 8, 45)
            image_path = root / "Image"
            image_path.write_bytes(image)
            map_path = root / "System.map"
            map_path.write_text(
                "0000000000001000 T _text\n"
                "0000000000001000 D dirty_background_ratio\n"
                "0000000000001004 D vm_dirty_ratio\n"
                "0000000000002010 B sysctl_compaction_proactiveness\n"
                "0000000000001008 D vm_swappiness\n"
                "0000000000002000 B __bss_start\n"
                "0000000000002020 B __bss_stop\n"
            )
            patch_vm_defaults.verify_image(image_path, map_path)


if __name__ == "__main__":
    unittest.main()
