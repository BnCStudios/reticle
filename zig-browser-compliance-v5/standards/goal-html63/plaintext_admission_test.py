"""Validate the admission boundary without forwarding rejected markup."""
import unittest
from plaintext_inert_wpt import safe


class AdmissionTests(unittest.TestCase):
    def test_rejects_active_names_and_attributes(self):
        for s in (
            "<script></script>", "<sCrIpT/>", "<script\x00>", "<iframe>",
            "<frame>", "<meta http-equiv=refresh>", "<svg><image>",
            "<svg><use>", "<svg><foreignObject><object>", "<input>",
            "<p onclick='x'>", "<svg href=q>", "<p style='color:red'>",
            "<annotation-xml encoding=application/xhtml+xml>",
            '<annotation-xml encoding="text/html" onload="x">',
            "<p>http://example.invalid", "<p>@import anything",
        ):
            with self.subTest(src=s):
                self.assertIsNotNone(safe(s,None))

    def test_preserves_declared_raw_bytes_without_rewriting(self):
        for s,c in (("a\x00b","div"),("a\x00b","svg title"),
                    ("<!DOCTYPE html><pre>\r\n\x00body",None),
                    ('<math><annotation-xml encoding="text/html">\x00x',None),
                    ("<svg><![CDATA[\x00x]]>",None),
                    ("&#x000D;",None)):
            with self.subTest(src=s,context=c):
                self.assertIsNone(safe(s,c))

    def test_fragment_context_checks_even_for_plain_data(self):
        for s,c in (("a\x00b","script"),("a\x00b","style"),("a\x00b","iframe"),
                    ("a\x00b","svg image"),("<p>","div")):
            with self.subTest(src=s,context=c):
                self.assertIsNotNone(safe(s,c))


if __name__=="__main__":
    unittest.main()
