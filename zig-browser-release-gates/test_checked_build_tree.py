import hashlib
from pathlib import Path, PurePosixPath
from tempfile import TemporaryDirectory
import unittest

from checked_build_tree import GateError, check, git_tree_oid


def sealed(blobs):
    folders = {PurePosixPath("."): []}
    for item in blobs:
        path = PurePosixPath(item["path"])
        folders.setdefault(path.parent, []).append((path.name, item["mode"], item["sha"]))
        for parent in path.parents:
            folders.setdefault(parent, [])
    entries = list(blobs)
    root = PurePosixPath(".")
    for folder in sorted(folders, key=lambda path: -len(path.parts)):
        digest = git_tree_oid(folders[folder])
        if folder == root:
            return {"sha": digest, "truncated": False, "tree": entries}
        entries.append({"path": str(folder), "mode": "040000", "type": "tree", "sha": digest})
        folders[folder.parent].append((folder.name, "040000", digest))
    raise AssertionError("no root tree")


def blob(path, data):
    return {"path": path, "mode": "100644", "type": "blob",
            "sha": hashlib.sha1(f"blob {len(data)}\0".encode() + data).hexdigest()}


class GateTests(unittest.TestCase):
    def setUp(self):
        self.scratch = TemporaryDirectory()
        self.addCleanup(self.scratch.cleanup)
        self.home = Path(self.scratch.name)
        self.source = self.home / "src"
        (self.source / "pkg/src").mkdir(parents=True)
        self.file = self.source / "pkg/src/main.zig"
        self.file.write_bytes(b"pub fn main() void {}\n")
        self.input = blob("pkg/src/main.zig", self.file.read_bytes())
        self.tree = sealed([self.input])

    def audit(self, *, target=None, oid=None):
        return check(self.tree, self.tree["sha"] if oid is None else oid, self.source, ["pkg/src"], [], target)

    def test_complete_tree_projects_clean_source(self):
        target = self.home / "build"
        self.assertEqual(self.audit(target=target), 1)
        self.assertEqual((target / "pkg/src/main.zig").read_bytes(), self.file.read_bytes())

    def test_local_import_file_not_in_git_fails(self):
        rogue = self.source / "pkg/src/fixed_heading_link.zig"
        rogue.write_bytes(b"pub const Policy = struct {};\n")
        with self.assertRaisesRegex(GateError, "untracked: pkg/src/fixed_heading_link.zig"):
            self.audit(target=self.home / "build")
        self.assertFalse((self.home / "build").exists())

    def test_modified_blob_never_publishes_projection(self):
        self.file.write_bytes(b"pub fn main() void { }\n")
        with self.assertRaisesRegex(GateError, "differs"):
            self.audit(target=self.home / "build")
        self.assertFalse((self.home / "build").exists())

    def test_missing_file_fails(self):
        self.file.unlink()
        with self.assertRaisesRegex(GateError, "missing: pkg/src/main.zig"):
            self.audit()

    def test_truncated_wrong_and_duplicate_tree_fail(self):
        self.tree["truncated"] = True
        with self.assertRaisesRegex(GateError, "incomplete"):
            self.audit()
        self.tree["truncated"] = False
        with self.assertRaisesRegex(GateError, "tree identity"):
            self.audit(oid="b" * 40)
        self.tree["tree"] *= 2
        with self.assertRaisesRegex(GateError, "duplicate"):
            self.audit()

    def test_symlink_fails_even_with_correct_payload(self):
        copy = self.home / "copy"
        self.file.rename(copy)
        self.file.symlink_to(copy)
        with self.assertRaisesRegex(GateError, "symbolic link"):
            self.audit()

    def test_explicit_non_zig_embed_is_checked(self):
        asset = self.source / "pkg/authored.css"
        asset.write_bytes(b"p { color: blue }")
        self.tree = sealed([self.input, blob("pkg/authored.css", asset.read_bytes())])
        self.assertEqual(check(self.tree, self.tree["sha"], self.source, ["pkg/src"], ["pkg/authored.css"]), 2)
        asset.unlink()
        with self.assertRaisesRegex(GateError, "missing or unreadable"):
            check(self.tree, self.tree["sha"], self.source, ["pkg/src"], ["pkg/authored.css"])


    def test_dropped_blob_not_hidden_by_matching_sha_label(self):
        self.tree = sealed([self.input, blob("pkg/src/dropped.css", b"x")])
        self.tree["tree"] = [row for row in self.tree["tree"] if not row["path"].endswith("dropped.css")]
        with self.assertRaisesRegex(GateError, "does not match OID: pkg/src"):
            self.audit()

    def test_outside_scope_subtree_also_verified(self):
        self.tree = sealed([self.input, blob("other/keep", b"y")])
        self.tree["tree"] = [row for row in self.tree["tree"] if row["path"] != "other/keep"]
        with self.assertRaisesRegex(GateError, "does not match OID: other"):
            self.audit()

    def test_missing_subtree_marker_fails(self):
        self.tree["tree"] = [row for row in self.tree["tree"] if row["path"] != "pkg/src"]
        with self.assertRaisesRegex(GateError, "missing parent Git tree object: pkg/src"):
            self.audit()

    def test_executable_mode_matches_git(self):
        self.file.chmod(0o755)
        with self.assertRaisesRegex(GateError, "executable mode differs"):
            self.audit()
        self.tree = sealed([{**self.input, "mode": "100755"}])
        target = self.home / "build"
        self.assertEqual(self.audit(target=target), 1)
        self.assertTrue((target / "pkg/src/main.zig").stat().st_mode & 0o100)

    def test_git_canonical_mode_and_name_order(self):
        rows = [("z-é", "100644", "3" * 40), ("a", "040000", "2" * 40),
                ("a.file", "100755", "1" * 40)]
        # git hash-object -t tree --stdin on independent manually encoded input.
        self.assertEqual(git_tree_oid(rows), "f5df4acbbe7af479bcff9a5960ec94914074dc57")


if __name__ == "__main__":
    unittest.main()
