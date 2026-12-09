import base64
import hashlib
import re
import tempfile
import unittest
from pathlib import Path
from package_demo import MARKER, WASM_ID, WASM_NAME, package


class PortableDemo(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.built = Path(directory.name)
        self.template = f"<!doctype html><html><head></head><body>{MARKER}</body></html>"
        self.module = "export const answer = 42;\n"
        self.wasm = b"\x00asm\x01\x00\x00\x00"
        for filename, data in (("index.html", self.template.encode()),
                               ("app.mjs", self.module.encode()), (WASM_NAME, self.wasm)):
            (self.built / filename).write_bytes(data)

    def test_contains_exact_wasm_bytes(self):
        portable = package(self.built)
        match = re.search(rf'<script id="{WASM_ID}" type="application/octet-stream">(.*?)</script>', portable)
        self.assertIsNotNone(match)
        self.assertEqual(base64.b64decode(match[1], validate=True), self.wasm)
        self.assertNotIn(MARKER, portable)
        self.assertNotIn('src="./app.mjs"', portable)

    def test_verified_script_and_fail_closed_network_policy(self):
        portable = package(self.built)
        digest = base64.b64encode(hashlib.sha256(self.module.encode()).digest()).decode()
        self.assertIn(self.module, portable)
        self.assertIn("connect-src 'none'", portable)
        self.assertIn("form-action 'none'", portable)
        self.assertIn(f"'sha256-{digest}'", portable)
        self.assertLess(portable.index("Content-Security-Policy"), portable.index(WASM_ID))

    def test_reject_script_escape(self):
        (self.built / "app.mjs").write_text("const value = '</SCRIPT >';")
        with self.assertRaisesRegex(ValueError, "unsafe"):
            package(self.built)

    def test_reject_missing_marker_or_bad_wasm(self):
        (self.built / WASM_NAME).write_bytes(b"bad")
        with self.assertRaisesRegex(ValueError, "WebAssembly"):
            package(self.built)
        (self.built / "index.html").write_text("<head></head>")
        with self.assertRaisesRegex(ValueError, "marker"):
            package(self.built)

    def test_reject_duplicate_asset_id(self):
        (self.built / "index.html").write_text(self.template.replace(MARKER, f'<b id="{WASM_ID}">x</b>{MARKER}'))
        with self.assertRaisesRegex(ValueError, "reserved"):
            package(self.built)


if __name__ == "__main__":
    unittest.main()
