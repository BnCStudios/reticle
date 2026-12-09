import base64
import hashlib
import tempfile
import unittest
from pathlib import Path
from package_demo import MARKER, package


class PortableDemo(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        self.built = Path(self.directory.name)
        self.write("index.html", f"<!doctype html><html><head></head><body>{MARKER}</body></html>")
        self.write("app.mjs", "export const answer = 42;\n")
        (self.built / "interaction.wasm").write_bytes(b"\x00asm\x01\x00\x00\x00")

    def write(self, name, value):
        (self.built / name).write_text(value, encoding="utf-8")

    def test_not_reliant_on_any_external_file(self):
        portable = package(self.built)
        module = "export const answer = 42;\n"
        digest = base64.b64encode(hashlib.sha256(module.encode()).digest()).decode()
        self.assertIn(module, portable)
        self.assertNotIn(MARKER, portable)
        self.assertIn("connect-src 'none'", portable)
        self.assertIn(f"'sha256-{digest}'", portable)
        self.assertIn("AGFzbQEAAAA=", portable)

    def test_reject_script_escape(self):
        self.write("app.mjs", "const value = '</SCRIPT >';")
        with self.assertRaisesRegex(ValueError, "unsafe"):
            package(self.built)

    def test_reject_missing_marker_or_bad_wasm(self):
        (self.built / "interaction.wasm").write_bytes(b"bad")
        with self.assertRaisesRegex(ValueError, "WebAssembly"):
            package(self.built)
        self.write("index.html", "<head></head>")
        with self.assertRaisesRegex(ValueError, "marker"):
            package(self.built)


if __name__ == "__main__":
    unittest.main()
