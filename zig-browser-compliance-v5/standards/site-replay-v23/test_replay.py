from pathlib import Path
import json
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch
import xml.etree.ElementTree as ET

import replay


GENUINE = Path(__file__).resolve().parents[1] / "zig-browser-styled-runtime-v3/demo/human-view.svg"
FAKE_CLI = """
import json,sys
if sys.stdin.buffer.read() != b"same input bytes":
    raise SystemExit(9)
if sys.argv[1:] == ["snapshot", "--viewport", "1280", "800"]:
    print(json.dumps({"viewport":{"width":1280,"height":800},"actions":[],"svg":
        '<svg xmlns="http://www.w3.org/2000/svg" width="1280" height="800">'
        '<rect x="0" y="0" width="1280" height="800" fill="#ffffff"/>'
        '<rect x="15" y="25" width="30" height="40" fill="#112233"/></svg>'}))
else:
    print("unusable stdout")
    print("zig-styled-browser: FixtureFailure", file=sys.stderr)
    raise SystemExit(1)
"""


class ReplayTests(unittest.TestCase):
    def test_pinned_originals_verify_via_cli(self):
        run = subprocess.run([sys.executable, "-B", replay.__file__, "--verify-only"],
                             check=True, capture_output=True, timeout=10)
        verified = json.loads(run.stdout)
        self.assertEqual(verified["verified_original_html"], 10)
        self.assertEqual(verified["verified_chromium_references"], 10)

    def test_corrupt_original_bytes_are_never_replayed(self):
        real_read_bytes = Path.read_bytes
        def changed(path):
            data = real_read_bytes(path)
            return data + b" " if path.name == "mozilla.html" else data
        with patch.object(Path, "read_bytes", changed):
            with self.assertRaisesRegex(ValueError, "OriginalHtmlMismatch"):
                replay.load_original(replay.ORIGINAL)

    def test_genuine_saved_burin_output_conforms_to_validator(self):
        if not GENUINE.is_file():
            self.skipTest("genuine older saved artifact is not installed")
        data = GENUINE.read_text()
        root = ET.fromstring(data)
        dims = tuple(int(root.get(key)) for key in ("width", "height"))
        self.assertGreater(replay.verify_svg(data, dims), 10)

    def test_svg_disallows_external_references_and_markup(self):
        envelope = '<svg xmlns="http://www.w3.org/2000/svg" width="20" height="20">{}</svg>'
        for unsafe in (
            '<image href="https://example.invalid/a.jpg" />',
            '<use href="https://example.invalid/a.svg#a" />',
            '<rect fill="url(https://example.invalid/a.svg)" />',
            '<rect style="fill:red" />',
            '<script/>',
            '<!DOCTYPE unsafe>',
        ):
            with self.subTest(unsafe=unsafe), self.assertRaises(ValueError):
                replay.verify_svg(envelope.format(unsafe), (20, 20))

    @unittest.skipUnless(shutil.which("inkscape"), "Inkscape is needed for smoke")
    def test_cli_contract_raster_success_only_in_desktop_and_no_failure_card(self):
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp)
            exe = folder / "smoke-cli"
            exe.write_text("#!" + sys.executable + "\n" + FAKE_CLI)
            exe.chmod(0o700)
            picture = folder / "out.png"
            renderer = Path(shutil.which("inkscape")).resolve()
            accepted = replay.attempt(exe, renderer, b"same input bytes", picture, "desktop", 10)
            self.assertEqual(accepted["status"], "rendered", accepted)
            self.assertEqual(replay.png_size(picture.read_bytes()), (1280, 800))
            denied_path = folder / "must-not-exist.png"
            rejected = replay.attempt(exe, renderer, b"same input bytes", denied_path, "scripted", 10)
            self.assertEqual(rejected, {"status": "rejected", "reason": "FixtureFailure", "exit": 1})
            self.assertFalse(denied_path.exists())


if __name__ == "__main__":
    unittest.main(verbosity=2)
