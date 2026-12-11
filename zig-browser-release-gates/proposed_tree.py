"""Calculate an exact file-only Git tree proposal without writing Git objects."""
import argparse
import hashlib
import json
import os
from pathlib import Path, PurePosixPath
import stat

from checked_build_tree import GateError, OID, REGULAR_MODES, git_tree_oid
from checked_build_tree import relative, resolved_input, verify_recursive_tree

ROOT = PurePosixPath(".")


def candidate_blob(source, path):
    f = resolved_input(source, path)
    # The proposal includes staged source, not devices, symlinks, or generated caches.
    fd = os.open(f, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    with os.fdopen(fd, "rb") as stream:
        st = os.fstat(stream.fileno())
        if not stat.S_ISREG(st.st_mode):
            raise GateError(f"candidate is not a regular file: {path}")
        digest = hashlib.sha1(f"blob {st.st_size}\0".encode())
        seen = 0
        while data := stream.read(65536):
            digest.update(data)
            seen += len(data)
            if seen > st.st_size:
                break
    if seen != st.st_size:
        raise GateError(f"candidate changed size: {path}")
    return {"path": path.as_posix(), "mode": "100755" if st.st_mode & stat.S_IXUSR else "100644",
            "type": "blob", "sha": digest.hexdigest()}


def propose(tree, expected_base, source, raw_files):
    if (not isinstance(tree, dict) or not OID.fullmatch(expected_base) or tree.get("sha") != expected_base or
            tree.get("truncated") is not False or not isinstance(tree.get("tree"), list)):
        raise GateError("expected a complete, authenticated base tree")
    entries = {p: dict(row) for p, row in verify_recursive_tree(tree["tree"], expected_base).items()}
    files = tuple(relative(s) for s in raw_files)
    if not files or len(files) != len(set(files)):
        raise GateError("expected distinct proposal file paths")
    touched_dirs = set()
    for path in files:
        old = entries.get(path)
        if old is not None and old.get("mode") not in REGULAR_MODES:
            raise GateError(f"cannot replace a non-regular Git object: {path}")
        for parent in path.parents:
            if parent != ROOT:
                row = entries.get(parent)
                if row is not None and row["type"] != "tree":
                    raise GateError(f"candidate parent is not a tree: {parent}")
                if row is None:
                    entries[parent] = {"path": parent.as_posix(), "mode": "040000", "type": "tree"}
            touched_dirs.add(parent)
        leaf = candidate_blob(source, path)
        if old is not None and all(old[k] == leaf[k] for k in ("sha", "mode")):
            raise GateError(f"candidate did not change: {path}")
        entries[path] = leaf

    children = {p: [] for p in touched_dirs}
    for p, row in entries.items():
        if p.parent in children:
            children[p.parent].append((p.name, row))
    for p in sorted(touched_dirs, key=lambda path: -len(path.parts)):
        oid = git_tree_oid((name, row["mode"], row["sha"]) for name, row in children[p])
        if p == ROOT:
            result = {"sha": oid, "truncated": False, "tree": list(entries.values())}
            verify_recursive_tree(result["tree"], oid)
            return result
        entries[p]["sha"] = oid
    raise AssertionError("proposal must include the root")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--base", required=True, type=Path)
    parser.add_argument("--base-sha", required=True)
    parser.add_argument("--source", required=True, type=Path)
    parser.add_argument("--file", action="append", required=True)
    parser.add_argument("--output", required=True, type=Path)
    a = parser.parse_args()
    try:
        t = json.loads(a.base.read_bytes())
        r = propose(t, a.base_sha, a.source, a.file)
        with a.output.open("x") as f:
            json.dump(r, f)
    except (OSError, ValueError) as error:
        parser.exit(1, f"proposed tree: {error}\n")
    print(r["sha"])


if __name__ == "__main__":
    main()
