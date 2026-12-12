import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "scripts" / "a71boot-pack.py"


class PackTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.dir = Path(self.tmp.name)
        self.image = self.dir / "Image"
        self.dtb = self.dir / "board.dtb"
        self.initramfs = self.dir / "initramfs.cpio.gz"
        self.image.write_bytes(b"KERNEL" * 1000)
        self.dtb.write_bytes(b"DTB" * 100)
        self.initramfs.write_bytes(b"RAMDISK" * 50)

    def tearDown(self):
        self.tmp.cleanup()

    def call(self, *args):
        return subprocess.run(
            [sys.executable, str(SCRIPT), *map(str, args)],
            text=True,
            capture_output=True,
        )

    def pack(self, output, *extra):
        return self.call(
            "--output", output,
            "--image", self.image,
            "--dtb", self.dtb,
            "--initramfs", self.initramfs,
            "--cmdline", "console=tty0",
            *extra,
        )

    def test_pack_verify_and_determinism(self):
        a = self.dir / "a.img"
        b = self.dir / "b.img"
        self.assertEqual(self.pack(a).returncode, 0)
        self.assertEqual(self.pack(b).returncode, 0)
        self.assertEqual(a.read_bytes(), b.read_bytes())
        self.assertEqual(a.stat().st_size % 4096, 0)
        verify = self.call("--verify", a)
        self.assertEqual(verify.returncode, 0, verify.stderr)
        self.assertIn("entries=4", verify.stdout)
        self.assertIn("Image", verify.stdout)
        self.assertIn("cmdline", verify.stdout)

    def test_payload_corruption(self):
        a = self.dir / "a.img"
        self.assertEqual(self.pack(a).returncode, 0)
        data = bytearray(a.read_bytes())
        data[4096] ^= 0xFF
        a.write_bytes(data)
        self.assertEqual(self.call("--verify", a).returncode, 2)

    def test_header_corruption(self):
        a = self.dir / "a.img"
        self.assertEqual(self.pack(a).returncode, 0)
        data = bytearray(a.read_bytes())
        data[24] ^= 0xFF
        a.write_bytes(data)
        self.assertEqual(self.call("--verify", a).returncode, 2)

    def test_duplicate_name(self):
        a = self.dir / "a.img"
        result = self.pack(a, "--extra", f"Image={self.dtb}")
        self.assertEqual(result.returncode, 2)

    def test_invalid_name(self):
        a = self.dir / "a.img"
        result = self.pack(a, "--extra", f"../evil={self.dtb}")
        self.assertEqual(result.returncode, 2)

    def test_symlink_refused(self):
        link = self.dir / "link"
        link.symlink_to(self.image)
        result = self.call(
            "--output", self.dir / "a.img",
            "--image", link,
            "--cmdline", "x",
        )
        self.assertEqual(result.returncode, 2)


if __name__ == "__main__":
    unittest.main(verbosity=2)
