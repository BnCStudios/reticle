import hashlib
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

import wide_css


class Safety(unittest.TestCase):
    def test_inline_static_markup_and_metadata_reftest(self):
        self.assertIsNone(wide_css.safety(b'<!doctype html><link href="../ref.html" rel="match"><style>p {color: green}</style><p>Example</p>'))

    def test_excludes_events_and_script(self):
        for html in (b'<div onclick="f()">x</div>', b'<script>alert(1)</script>', b'<meta http-equiv=refresh content="0;url=/">', b'<svg></svg>'):
            with self.subTest(html=html):
                self.assertIsNotNone(wide_css.safety(html))

    def test_rejects_resource_loading(self):
        for html in (b'<img src="other.png">', b'<link rel="stylesheet" href="page.css">', b'<style>@import "a.css"</style>', b'<div style="background:url(other.png)">', b'<div style="background:image-set(&quot;x.png&quot; 1x)">'):
            with self.subTest(html=html):
                self.assertIsNotNone(wide_css.safety(html))

    def test_reference_path_and_query(self):
        self.assertEqual(wide_css.source_path("/css/css-cascade/%C3%A9.html"), "css/css-cascade/é.html")
        for x in ('/css/../test.html', '/css/test.html?a=1', '/css/test.html#x', '//host/css/test.html', '/html/test.html'):
            self.assertIsNone(wide_css.source_path(x))

    def test_git_blob_sha(self):
        data = b"exact bytes\n"
        with TemporaryDirectory() as td:
            path = Path(td) / "fixture.html"
            path.write_bytes(data)
            blob = hashlib.sha1(f"blob {len(data)}\x00".encode()+data, usedforsecurity=False).hexdigest()
            self.assertEqual(wide_css.verified_bytes(path, ("100644",blob)), data)
            with self.assertRaises(ValueError):
                wide_css.verified_bytes(path, ("100644","0"*40))

    def test_exact_ref_relationships_and_uniform_guard(self):
        varied = ((0,255), (10,10), (4,4))
        uniform = ((0,0), (2,2), (4,4))
        first = (b"\x00\x0a\x04\xff\x0a\x04", varied)
        second = (b"\x00\x0a\x04\xee\x0a\x04", varied)
        self.assertEqual(wide_css.pair_status(first,first,"==")["status"],"pass")
        self.assertEqual(wide_css.pair_status(first,first,"!=")["status"],"mismatch")
        self.assertEqual(wide_css.pair_status(first,second,"!=")["status"],"pass")
        self.assertEqual(wide_css.pair_status((first[0],uniform),first,"==")["status"],"inconclusive_uniform_raster")


if __name__ == "__main__":
    unittest.main()
