"""Snapshot admission must explain the same refusal on any stderr sink."""
import subprocess
import sys
from tempfile import TemporaryFile
import unittest

EXE = sys.argv.pop(1)
ARGS = [
    EXE, "snapshot", "--certify-static", "--fixed-first-frame",
    "--standards-body-flow", "--viewport", "100", "80",
]


def snapshot(html, redirected=False):
    opts = {"input": html, "stdout": subprocess.PIPE, "check": False}
    if not redirected:
        result = subprocess.run(ARGS, stderr=subprocess.PIPE, **opts)
        return result.returncode, result.stdout, result.stderr
    with TemporaryFile() as error_file:
        result = subprocess.run(ARGS, stderr=error_file, **opts)
        error_file.seek(0)
        return result.returncode, result.stdout, error_file.read()


class DiagnosticStream(unittest.TestCase):
    def test_refusals_under_two_stderr_sinks(self):
        fixtures = (
            (b"<!doctype html><style>div{transform-style:preserve-3d}</style><div></div>",
             [b"CSS admission refused: normalized rule 1, byte 0: UnsupportedProperty",
              b"CSS admission progress: 0 rules admitted (0 exact compact), 0 proven absent; 0 of 0 projected custom declarations retained",
              b"zig-styled-browser: UncertifiedStylesheet"]),
            (b"<!doctype html><style>@nonsense { div { color:red } }</style><div></div>",
             [b"CSS admission did not certify the frame: UnsupportedAtRule",
              b"zig-styled-browser: UnsupportedAtRule"]),
            (b"<div></div>",
             [b"CSS admission refused: normalized rule 0, byte 0: StandardsDoctypeRequired",
              b"zig-styled-browser: UncertifiedStylesheet"]),
        )
        for html, expected in fixtures:
            with self.subTest(html=html):
                for redirected in (False, True):
                    code, output, diagnostic = snapshot(html, redirected)
                    self.assertEqual(code, 1)
                    self.assertEqual(output, b"")
                    self.assertEqual(diagnostic.splitlines(), expected)

    def test_success_remains_silent_and_identical(self):
        html = b"<!doctype html><style>body{margin:0}div{background:red;width:20px;height:12px}</style><div></div>"
        output = snapshot(html)
        self.assertEqual(output, snapshot(html, redirected=True))
        self.assertEqual(output[0], 0)
        self.assertIn(b'"svg":', output[1])
        self.assertEqual(output[2], b"")


if __name__ == "__main__":
    unittest.main()
