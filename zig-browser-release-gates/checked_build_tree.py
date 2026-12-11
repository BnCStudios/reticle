"""Check and optionally project build inputs against an independently fetched Git tree."""
import argparse
import hashlib
import json
import os
import re
import stat
import tempfile
from pathlib import Path, PurePosixPath

OID = re.compile(r"[0-9a-f]{40}")
REGULAR_MODES = {"100644", "100755"}
GIT_TYPES = {
    "040000": "tree",
    "100644": "blob",
    "100755": "blob",
    "120000": "blob",
    "160000": "commit",
}


class GateError(ValueError):
    pass


def relative(raw):
    if not isinstance(raw, str) or not raw or "\\" in raw or "\0" in raw:
        raise GateError("invalid tree path")
    if raw.startswith("/") or any(p in ("", ".", "..") for p in raw.split("/")):
        raise GateError(f"invalid tree path: {raw}")
    return PurePosixPath(raw)


def git_tree_oid(entries):
    """Git object identity from immediate (name, mode, oid) entries."""
    encoded = []
    for name, mode, oid in entries:
        name = name.encode("utf-8")
        git_mode = b"40000" if mode == "040000" else mode.encode("ascii")
        encoded.append((name + (b"/" if mode == "040000" else b""),
                        git_mode + b" " + name + b"\0" + bytes.fromhex(oid)))
    body = b"".join(item for _, item in sorted(encoded))
    return hashlib.sha1(f"tree {len(body)}\0".encode() + body).hexdigest()


def verify_recursive_tree(entries, expected_oid):
    children = {PurePosixPath("."): []}
    seen = {}
    for entry in entries:
        if not isinstance(entry, dict):
            raise GateError("invalid Git tree entry")
        path = relative(entry.get("path"))
        if path in seen:
            raise GateError(f"duplicate Git tree path: {path}")
        mode, kind, digest = entry.get("mode"), entry.get("type"), entry.get("sha")
        if (not isinstance(mode, str) or GIT_TYPES.get(mode) != kind or kind is None or
                not isinstance(digest, str) or not OID.fullmatch(digest)):
            raise GateError(f"invalid Git tree object: {path}")
        seen[path] = entry
        if kind == "tree":
            children.setdefault(path, [])
    for path, entry in seen.items():
        if path.parent not in children:
            raise GateError(f"missing parent Git tree object: {path.parent}")
        children[path.parent].append((path.name, entry["mode"], entry["sha"]))
    try:
        for path, siblings in children.items():
            claimed = expected_oid if path == PurePosixPath(".") else seen[path]["sha"]
            if git_tree_oid(siblings) != claimed:
                raise GateError(f"Git tree content does not match OID: {path}")
    except UnicodeError as error:
        raise GateError("Git tree path is not representable in UTF-8") from error
    return seen


def tree_entries(tree, expected_oid, directories, files):
    if not OID.fullmatch(expected_oid) or tree.get("sha") != expected_oid:
        raise GateError("unexpected Git tree identity")
    if tree.get("truncated") is not False:
        raise GateError("Git tree listing is incomplete")
    if not isinstance(tree.get("tree"), list):
        raise GateError("invalid Git tree listing")
    scope_dirs = tuple(relative(p) for p in directories)
    scope_files = set(relative(p) for p in files)
    if not scope_dirs and not scope_files:
        raise GateError("empty build input scope")
    selected = {}
    for path, entry in verify_recursive_tree(tree["tree"], expected_oid).items():
        if path not in scope_files and not any(root in path.parents for root in scope_dirs):
            continue
        if entry.get("type") == "tree" and path not in scope_files:
            continue
        digest = entry.get("sha")
        mode = entry.get("mode")
        if entry.get("type") != "blob" or mode not in REGULAR_MODES or not isinstance(digest, str) or not OID.fullmatch(digest):
            raise GateError(f"non-regular Git tree input: {path}")
        selected[path] = (digest, mode)
    if scope_files - set(selected):
        raise GateError(f"absent from Git tree: {', '.join(map(str, sorted(scope_files - set(selected))))}")
    for root in scope_dirs:
        if not any(root in path.parents for path in selected):
            raise GateError(f"empty Git tree input directory: {root}")
    return selected, scope_dirs, scope_files


def resolved_input(source, path):
    current = source
    for part in path.parts:
        current = current / part
        if current.is_symlink():
            raise GateError(f"symbolic link in build inputs: {path}")
    return current


def walk_inputs(source, directories, files):
    actual = set(files)
    for directory in directories:
        at = resolved_input(source, directory)
        if not at.is_dir():
            raise GateError(f"missing build input directory: {directory}")
        def on_error(error):
            raise GateError(f"cannot read build input directory: {directory}") from error
        for root, dirs, names in os.walk(at, onerror=on_error, followlinks=False):
            for name in sorted(dirs + names):
                path = PurePosixPath((Path(root) / name).relative_to(source).as_posix())
                resolved_input(source, path)
                if name in names:
                    actual.add(path)
    return actual


def copy_checked(source, path, wanted, mode, projection):
    full = resolved_input(source, path)
    try:
        fd = os.open(full, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    except OSError as error:
        raise GateError(f"missing or unreadable build input: {path}") from error
    with os.fdopen(fd, "rb") as stream:
        st = os.fstat(stream.fileno())
        if not stat.S_ISREG(st.st_mode):
            raise GateError(f"non-regular build input: {path}")
        if bool(st.st_mode & stat.S_IXUSR) != (mode == "100755"):
            raise GateError(f"executable mode differs from proposed Git tree: {path}")
        digest = hashlib.sha1(f"blob {st.st_size}\0".encode())
        out = None
        try:
            if projection is not None:
                target = projection / path
                target.parent.mkdir(parents=True, exist_ok=True)
                out = target.open("xb")
            left = st.st_size
            while left:
                chunk = stream.read(min(left, 65536))
                if not chunk:
                    raise GateError(f"file size changed during input check: {path}")
                left -= len(chunk)
                digest.update(chunk)
                if out is not None:
                    out.write(chunk)
            if stream.read(1) or digest.hexdigest() != wanted:
                raise GateError(f"file differs from proposed Git tree: {path}")
        finally:
            if out is not None:
                out.close()
        if out is not None:
            target.chmod(0o755 if mode == "100755" else 0o644)


def check(tree, expected_oid, source, directories, files, output=None):
    selected, scope_dirs, scope_files = tree_entries(tree, expected_oid, directories, files)
    source = source.resolve(strict=True)
    actual = walk_inputs(source, scope_dirs, scope_files)
    extra = actual - selected.keys()
    missing = selected.keys() - actual
    if extra or missing:
        details = [*(f"untracked: {p}" for p in sorted(extra)),
                   *(f"missing: {p}" for p in sorted(missing))]
        raise GateError("; ".join(details))
    if output is None:
        for path, (digest, mode) in sorted(selected.items()):
            copy_checked(source, path, digest, mode, None)
    else:
        output = output.parent.resolve(strict=True) / output.name
        if output.exists() or output.is_symlink() or output.is_relative_to(source):
            raise GateError("projection must be a new path outside the source tree")
        with tempfile.TemporaryDirectory(dir=output.parent) as tmp:
            staged = Path(tmp) / "projection"
            staged.mkdir()
            for path, (digest, mode) in sorted(selected.items()):
                copy_checked(source, path, digest, mode, staged)
            if output.exists() or output.is_symlink():
                raise GateError("projection destination no longer empty")
            staged.rename(output)
    return len(selected)


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--tree", type=Path, required=True)
    p.add_argument("--tree-sha", required=True)
    p.add_argument("--source", type=Path, required=True)
    p.add_argument("--directory", action="append", default=[])
    p.add_argument("--file", action="append", default=[])
    p.add_argument("--project", type=Path)
    a = p.parse_args()
    try:
        tree = json.loads(a.tree.read_bytes())
        if not isinstance(tree, dict):
            raise GateError("invalid Git tree object")
        count = check(tree, a.tree_sha, a.source, a.directory, a.file, a.project)
    except (OSError, ValueError) as error:
        p.exit(1, f"build input gate: {error}\n")
    print(f"Checked {count} build input blobs on Git tree {a.tree_sha}.")


if __name__ == "__main__":
    main()
