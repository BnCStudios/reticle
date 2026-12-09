"""Guard upstream record framing and browser eligibility rules."""
import unittest

from wide_html import case_fields, object_id, PREFIX, split_fixture_fields, upstream_projection


def fixture(source, extra=b"", tree=b'| <html>\n'):
    return b"#data\n" + source + b"\n#errors\n" + extra + b"#document\n" + tree


class WideHtmlTest(unittest.TestCase):
    def test_literal_carriage_return_is_not_record_framing(self):
        raw = fixture(b"<p>a\r\nb\r\f")
        self.assertEqual(list(split_fixture_fields(raw))[0]["data"], b"<p>a\r\nb\r\f\n")
        self.assertEqual(case_fields(PREFIX+"record.dat",raw)[0]["source"], "<p>a\r\nb\r\f")

    def test_scripting_and_fragment_flags_survive_primary_exclusion(self):
        raw = fixture(b"<p>ok", b"#document-fragment\np\n#script-on\n")
        row, = case_fields(PREFIX+"record.dat",raw)
        self.assertTrue(row["fragment"])
        self.assertEqual(row["scripting"],"on")
        self.assertEqual(row["status"],"excluded_fragment")
        self.assertNotIn("source",row)
        row, = case_fields(PREFIX+"scripted_sample.dat",raw)
        self.assertTrue(row["fragment"])
        self.assertEqual(row["scripting"],"on")
        self.assertEqual(row["status"],"excluded_unsafe_file")

    def test_active_or_resource_markup_never_reaches_either_binary(self):
        for src in (b"<script></script>",b"<img src=test>",b"<button onclick='noop()'>x</button>",
                    b"<svg><image></image></svg>", b"<svg><use></use></svg>"):
            with self.subTest(src=src):
                r, = case_fields(PREFIX+"record.dat",fixture(src))
                self.assertTrue(r["status"].startswith("excluded_"))
                self.assertNotIn("source",r)

    def test_offset_ignores_serialized_multiline_comment(self):
        projected = upstream_projection(['| <html>', '|   <body>', '|     <!-- sample',
                                          'one line later -->', '|     "text"'])
        self.assertEqual([r["value"] for r in projected],["html","body","text"])

    def test_projected_body_not_interpreted_as_source_rewrite(self):
        rows = case_fields(PREFIX+"record.dat",fixture(b"<p>one")+b"\n"+fixture(b"<p>two\n"))
        self.assertEqual([r["id"] for r in rows],["record.dat:0001","record.dat:0002"])
        self.assertEqual([r["source"] for r in rows],["<p>one","<p>two\n"])

    def test_git_blob_oid_with_exact_trailing_bytes(self):
        self.assertEqual(object_id(b""),"e69de29bb2d1d6434b8b29ae775ad8c2e48c5391")
        self.assertNotEqual(object_id(b"payload\n"),object_id(b"payload"))


if __name__=="__main__":
    unittest.main()
