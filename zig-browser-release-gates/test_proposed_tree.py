from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

from checked_build_tree import GateError
from proposed_tree import propose
from test_checked_build_tree import blob, sealed


class ProposedTreeTests(unittest.TestCase):
    def setUp(self):
        temp = TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.source = Path(temp.name)
        self.original = [blob("pkg/sub/a.zig", b"before"), blob("other/immutable", b"keep")]
        self.tree = sealed(self.original)

    def write(self, path, data):
        p = self.source / path
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_bytes(data)
        return p

    def test_reseal_two_branches_only(self):
        self.write("pkg/sub/a.zig", b"after")
        self.write("pkg/new/b.zig", b"new")
        actual = propose(self.tree, self.tree["sha"], self.source, ["pkg/sub/a.zig", "pkg/new/b.zig"])
        expected = sealed([self.original[1], blob("pkg/sub/a.zig", b"after"), blob("pkg/new/b.zig", b"new")])
        self.assertEqual(actual["sha"], expected["sha"])
        self.assertEqual({r["path"]: r for r in actual["tree"]}, {r["path"]: r for r in expected["tree"]})

    def test_executable_bit_is_part_of_identity(self):
        p = self.write("pkg/sub/a.zig", b"before")
        p.chmod(0o755)
        result = propose(self.tree, self.tree["sha"], self.source, ["pkg/sub/a.zig"])
        self.assertEqual(result["sha"], sealed([{**self.original[0], "mode": "100755"}, self.original[1]])["sha"])

    def test_link_is_not_an_accepted_candidate(self):
        target = self.write("real", b"after")
        p = self.write("pkg/sub/a.zig", b"")
        p.unlink()
        p.symlink_to(target)
        with self.assertRaisesRegex(GateError, "symbolic link"):
            propose(self.tree, self.tree["sha"], self.source, ["pkg/sub/a.zig"])

    def test_unchanged_byte_and_mode_not_admitted(self):
        self.write("pkg/sub/a.zig", b"before")
        with self.assertRaisesRegex(GateError, "did not change"):
            propose(self.tree, self.tree["sha"], self.source, ["pkg/sub/a.zig"])

    def test_ordinary_blob_is_not_a_candidate_directory(self):
        with self.assertRaisesRegex(GateError, "candidate parent is not a tree"):
            propose(self.tree, self.tree["sha"], self.source, ["pkg/sub/a.zig/extra.zig"])

    def test_malformed_manifest_rejected_cleanly(self):
        with self.assertRaisesRegex(GateError, "complete, authenticated base tree"):
            propose([], self.tree["sha"], self.source, ["pkg/sub/a.zig"])

    def test_authenticated_base_cannot_hide_other_subtree(self):
        self.tree["tree"] = [r for r in self.tree["tree"] if r["path"] != "other/immutable"]
        with self.assertRaisesRegex(GateError, "does not match OID"):
            propose(self.tree, self.tree["sha"], self.source, ["pkg/sub/a.zig"])


if __name__ == "__main__":
    unittest.main()
