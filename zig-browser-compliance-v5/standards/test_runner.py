"""Adversarial evidence-accounting controls; no arbitrary JavaScript is executed."""
from pathlib import Path
import shutil
import sys
import tempfile
import unittest
from unittest.mock import patch
import run_test262

class Enrollment(unittest.TestCase):
    def test_signed_zero_nan_and_wrong_type(self):
        run_test262.verify_harness(str(run_test262.ROOT/"zig-out/bin/zig-test262-subset"))

    def test_wrong_hash_fail_closed_before_harness(self):
        with tempfile.TemporaryDirectory() as temp:
            directory = Path(temp)
            shutil.copytree(run_test262.ROOT/"fixture/test262", directory/"fixture/test262")
            path = directory/"fixture/test262/line-separator.js"
            path.write_bytes(path.read_bytes()+b"\n")
            with patch.object(run_test262, "ROOT", directory), patch.object(run_test262, "invoke") as invoke:
                with patch.object(sys, "argv", ["run_test262.py"]):
                    with self.assertRaisesRegex(ValueError, "pinned hash/size"):
                        run_test262.main()
                invoke.assert_not_called()

if __name__ == "__main__":
    unittest.main()
