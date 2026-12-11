from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

from checked_build_tree import GateError
from style_audit_inputs import FILES, project_style_sources
from test_checked_build_tree import blob, sealed


class StyleAuditInputTests(unittest.TestCase):
    def setUp(self):
        scratch = TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.home = Path(scratch.name)
        self.source = self.home / "source"
        self.output = self.home / "project"
        self.names = ("zig-browser-style/src/cascade.zig", *FILES)
        self.manifest = sealed([blob(name, self.create(name)) for name in self.names])

    def create(self, name):
        data = name.encode()
        path = self.source / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data)
        return data

    def project(self):
        return project_style_sources(self.manifest, self.manifest["sha"], self.source, self.output)

    def test_only_locked_input_scope_reaches_build(self):
        self.create("zig-browser-layout/loose_local_dependency.zig")
        self.create("external/unrelated")
        self.assertEqual(self.project(), len(self.names))
        actual = {p.relative_to(self.output).as_posix() for p in self.output.rglob("*") if p.is_file()}
        self.assertEqual(actual, set(self.names))

    def test_missing_cross_package_source_fails(self):
        (self.source / "zig-browser-layout/grid_tracks.zig").unlink()
        with self.assertRaisesRegex(GateError, "missing or unreadable.*grid_tracks"):
            self.project()
        self.assertFalse(self.output.exists())

    def test_checked_build_graph_helper_is_an_input(self):
        name = "zig-browser-style/tools/native_test_graph.zig"
        receipts = [blob(row, (self.source / row).read_bytes()) for row in self.names]
        receipts.append(blob(name, self.create(name)))
        self.manifest = sealed(receipts)
        self.assertEqual(self.project(), len(self.names) + 1)
        self.assertEqual((self.output / name).read_bytes(), name.encode())

    def test_uncommitted_style_module_fails(self):
        self.create("zig-browser-style/src/unpublished.zig")
        with self.assertRaisesRegex(GateError, "untracked.*unpublished"):
            self.project()
        self.assertFalse(self.output.exists())


if __name__ == "__main__":
    unittest.main()
