import unittest
from pathlib import Path
from parity import chrome_nodes, zig_nodes


class ProjectionTests(unittest.TestCase):
    def test_structure_and_whitespace(self):
        self.assertEqual(chrome_nodes('<p>Hi</p>\n'), zig_nodes(
            '{"schema":1,"nodes":[{"kind":"element","parent":null,"value":"p"},'
            '{"kind":"text","parent":0,"value":"Hi"},'
            '{"kind":"text","parent":null,"value":"\\n"}]}'))

    def test_reject_wrong_schema(self):
        with self.assertRaises(ValueError):
            zig_nodes('{"schema":2,"nodes":[]}')

    def test_reject_unbalanced_dom(self):
        with self.assertRaises(ValueError):
            chrome_nodes('<p>Hi</span>')

    def test_every_fixture_is_explicit_and_nonempty(self):
        fixtures = list(Path(__file__).with_name('fixtures').glob('*.html'))
        self.assertEqual(len(fixtures), 5)
        for source in fixtures:
            with self.subTest(source=source.name):
                nodes = chrome_nodes(source.read_text(encoding='ascii'))
                self.assertEqual(nodes[0], {'kind': 'element', 'parent': None, 'value': 'html'})
                self.assertTrue(any(n['kind'] == 'text' for n in nodes))


if __name__ == '__main__':
    unittest.main()
