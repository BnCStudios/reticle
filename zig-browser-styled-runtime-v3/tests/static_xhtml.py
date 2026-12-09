"""Exercise the actual snapshot route, including rejection with no partial frame."""
import json
from pathlib import Path
import subprocess
import sys
import unittest

BIN = Path(sys.argv.pop(1)).resolve(strict=True)
PROFILE = ["snapshot", "--viewport", "800", "600", "--certify-static", "--standards-body-flow", "--static-xhtml"]
NS = "http://www.w3.org/1999/xhtml"

def doc(contents, style=""):
    return (f'<?xml version="1.0" encoding="UTF-8"?><html xmlns="{NS}">'
            f'<head><style><![CDATA[body{{margin:0}}{style}]]></style></head><body>{contents}</body></html>').encode()

def run(source, flags=PROFILE):
    return subprocess.run([BIN,*flags], input=source, capture_output=True, timeout=15)

class XhtmlSnapshotTest(unittest.TestCase):
    def refused(self, result, error, exit_code=1):
        self.assertEqual(result.returncode, exit_code)
        self.assertEqual(result.stdout, b"")
        self.assertIn(error.encode(), result.stderr)

    def test_case_and_xml_closed_empty_elements(self):
        a = run(doc('<div data-key="a&amp;b"/><div/>',
                    'div{width:40px;height:20px;background:green} DIV{height:50px}'
                    '[DATA-KEY]{width:300px}[data-key="a&b"]{width:88px}'))
        self.assertEqual(a.returncode, 0, a.stderr)
        b = run(doc('<div/><div/>', 'div{width:40px;height:20px;background:green}div:first-child{width:88px}'))
        self.assertEqual(b.returncode, 0, b.stderr)
        self.assertEqual(json.loads(a.stdout)["svg"], json.loads(b.stdout)["svg"])
        self.assertIn(b'width="88.0"', json.loads(a.stdout)["svg"].encode())

    def test_explicit_profile_and_strict_failures(self):
        self.refused(run(doc("<script/>")), "UnsupportedXhtmlElement")
        self.refused(run(doc('<img src="a"/>')), "UnsupportedXhtmlElement")
        self.refused(run(doc('<div onload="x"/>')), "UnsupportedXhtmlExternalResource")
        self.refused(run(doc('<div></body>')), "XmlMalformed")
        self.refused(run(doc('<div/>'), PROFILE+['--recover-static-html']), "usage: zig-styled-browser", 2)
        self.refused(run(doc('<div/>'), ['snapshot','--static-xhtml']), "usage: zig-styled-browser", 2)

if __name__ == "__main__":
    unittest.main()
