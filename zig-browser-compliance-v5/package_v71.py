"""Create an allowlisted deterministic checkpoint and a verified Git delta."""
import hashlib
import json
from pathlib import Path, PurePosixPath
import re
import stat
import sys
import zipfile

BASE_SHA = "8680bde7767c21a1eb26dd58f704f434371975818eb26d86e1f565cd4c2da41a"
BASE_TREE = "d6ac5c70c5e6af1db3920ea4a7e91bef1628a8e8"
DOC = "zig-browser-test-profile-v8/CHECKPOINT_V71.md"
PATH = re.compile(r"[A-Za-z0-9_.+@ /-]+")
BAD_NAME = re.compile(r"(^|/)(?:\.git(?:/|$)|\.env(?:\.|$)|\.aws(?:/|$)|\.npmrc(?:$)|[^/]+\.(?:pem|p12|pfx|key)$)")
SECRET = {
    "private key": re.compile(rb"-----BEGIN (?:[A-Z0-9]+ )*PRIVATE KEY-----"),
    "GitHub token": re.compile(rb"\b(?:gh[pousr]_[A-Za-z0-9]{36,}|github_pat_[A-Za-z0-9_]{40,})\b"),
    "OpenAI-style key": re.compile(rb"\bsk-(?:proj-|svcacct-)[A-Za-z0-9_-]{40,}"),
    "AWS access key": re.compile(rb"\b(?:AKIA|ASIA)[0-9A-Z]{16}\b"),
    "Slack token": re.compile(rb"\bxox[baprs]-[0-9a-zA-Z-]{24,}\b"),
}
def sha(raw):
    return hashlib.sha256(raw).hexdigest()
def git_hash(typ, raw):
    return hashlib.sha1(f"{typ} {len(raw)}\0".encode() + raw).hexdigest()
def check_path(name):
    assert PATH.fullmatch(name) and name == str(PurePosixPath(name)), name
    assert not name.startswith("/") and all(x not in ("", ".", "..") for x in name.split("/")), name
    assert not BAD_NAME.search(name) and name not in ("CHECKPOINT.json/",), name
    assert not name.startswith(".github/workflows/") and "__pycache__" not in name, name
def mode(name):
    return 0o755 if name.endswith(".sh") else 0o644
def tree(root):
    body = []
    for name, child in root.items():
        if isinstance(child, dict):
            body.append((name + "/", f"40000 {name}\0".encode() + bytes.fromhex(tree(child))))
        else:
            body.append((name, f"{child[0]} {name}\0".encode() + bytes.fromhex(child[1])))
    return git_hash("tree", b"".join(b for _, b in sorted(body, key=lambda r:r[0].encode())))
def git_manifest(contents):
    root = {}
    entries = {}
    for name, data in sorted(contents.items()):
        p = root
        for parent in name.split("/")[:-1]:
            p = p.setdefault(parent, {})
        entry = {"path": name, "sha": git_hash("blob", data), "mode": f"100{mode(name):o}", "size": len(data)}
        p[name.split("/")[-1]] = (entry['mode'], entry['sha'])
        entries[name] = entry
    return tree(root), entries
def archive(destination, contents):
    with zipfile.ZipFile(destination, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=9) as z:
        for name, raw in sorted(contents.items()):
            info = zipfile.ZipInfo(name, (2026, 12, 8, 0, 0, 0))
            info.create_system = 3
            info.external_attr = (stat.S_IFREG | mode(name)) << 16
            z.writestr(info, raw, compress_type=zipfile.ZIP_DEFLATED, compresslevel=9)
    with zipfile.ZipFile(destination) as z:
        assert z.testzip() is None and set(z.namelist()) == set(contents)
        assert all(z.read(name) == raw for name, raw in contents.items())
def from_dir(base, name):
    check_path(name)
    path = base / name
    assert path.is_file() and not path.is_symlink() and path.resolve().is_relative_to(base), name
    return path.read_bytes()
def main(args):
    baseline, integrated, allowfile, outdir = (Path(x).resolve() for x in args)
    outdir.mkdir(exist_ok=True)
    if baseline.is_file():
        assert sha(baseline.read_bytes()) == BASE_SHA
        with zipfile.ZipFile(baseline) as z:
            original = z.read("CHECKPOINT.json")
            prior = json.loads(original)
            base = {n: z.read(n) for n in prior["files"]}
            assert set(z.namelist()) == set(base) | {"CHECKPOINT.json"}
    else:
        original = from_dir(baseline, "CHECKPOINT.json")
        prior = json.loads(original)
        base = {n: from_dir(baseline, n) for n in prior["files"]}
    assert prior["checkpoint"] == 70 and all(sha(b) == prior["files"][n] for n,b in base.items())
    base["CHECKPOINT.json"] = original
    base_tree, base_manifest = git_manifest(base)
    assert base_tree == BASE_TREE
    baseline_zip = outdir / "zig-browser-checkpoint-70.zip"
    if not baseline.is_file():
        archive(baseline_zip, base)
        assert sha(baseline_zip.read_bytes()) == BASE_SHA
    names = allowfile.read_text().splitlines()
    assert set(names) >= {DOC, "zig-browser-compliance-v5/package_v71.py"}
    assert len(names) == len(set(names)) and not {"CHECKPOINT.json", "README.md"} & set(names)
    files = {**base, **{name: from_dir(integrated, name) for name in names}}
    files["README.md"] = files[DOC].replace(b"](../zig-browser-", b"](zig-browser-").replace(b"](../visuals/", b"](visuals/")
    files.pop("CHECKPOINT.json")
    files["CHECKPOINT.json"] = (json.dumps({
        "format": 1, "checkpoint": 71, "base_sha256": BASE_SHA,
        "files": {name: sha(raw) for name, raw in sorted(files.items())}, "evidence_index": DOC}, indent=2)+"\n").encode()
    for name in [*names, "README.md", "CHECKPOINT.json"]:
        raw = files[name]
        scan = raw
        if name.endswith(".gz"):
            import gzip
            scan = gzip.decompress(raw)
        for desc, pattern in SECRET.items():
            assert not pattern.search(scan), (name, desc)
    expected_tree, manifest = git_manifest(files)
    delta = [entry for path, entry in manifest.items() if entry != base_manifest.get(path)]
    assert not set(base) - set(files)
    dest = outdir / "zig-browser-checkpoint-71.zip"
    archive(dest, files)
    git_delta = {"base": base_tree, "tree": expected_tree, "sha256": sha(dest.read_bytes()), "entries": delta}
    (outdir / "delta.json").write_text(json.dumps(git_delta, indent=2)+"\n")
    print(json.dumps({k:v for k,v in git_delta.items() if k != "entries"} | {"entries": len(delta)}))
if __name__ == "__main__":
    main(sys.argv[1:])
