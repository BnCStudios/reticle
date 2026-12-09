import unittest
from chromium_html_attributes import inventory, project_native, span

class AttributeProjection(unittest.TestCase):
    def test_corpus_has_20_distinct_documents(self):
        cases=inventory()
        self.assertEqual(len(cases),20)
        self.assertEqual(len({c[2] for c in cases}),20)

    def test_byte_spans_do_not_silently_become_character_offsets(self):
        src="<p data-x='é'>test</p>".encode()
        self.assertEqual(span({"start":11,"end":13},src),"é")
        with self.assertRaises(UnicodeDecodeError):
            span({"start":11,"end":12},src)
        with self.assertRaises(ValueError):
            span({"start":0,"end":len(src)+1},src)

    def test_attribute_projection_validates_provenance(self):
        src='<p ID=x>p</p>'
        info={"schema":2,"nodes":[{"kind":"element","parent":None,"value":"p",
              "namespace":"http://www.w3.org/1999/xhtml","origin":"authored",
              "start_tag":{"start":0,"end":8},"attributes":[
                 {"name":"id","local_name":"id","namespace":None,"value":"x",
                  "name_span":{"start":3,"end":5},"value_span":{"start":6,"end":7}}]}]}
        snapshot,counts=project_native(info,src)
        self.assertEqual(snapshot[0]["attributes"][0]["name"],"id")
        self.assertEqual(counts["attribute_spans"],1)
        info["nodes"][0]["start_tag"]=None
        with self.assertRaises(ValueError): project_native(info,src)

if __name__=="__main__":
    unittest.main()
