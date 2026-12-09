"""Inventory every pinned WPT HTML parser .dat fixture; compare the inert projection."""
import argparse
from collections import Counter
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess

from run_wpt_tree import (
    DENY, PIN, OutsideProjection, chromium_identity, chromium_reference,
    expected_tree, native_reference, difference,
)

HERE = Path(__file__).resolve().parent
REVISION = "87fa1c988337be8a0629c8f78d7a89c8d29d8c32"
PREFIX = "html/syntax/parsing/resources/"
NAMED_UNSAFE = re.compile(r"(?:unsafe|^scripted_)", re.I)
ACTIVE = re.compile(r"<\s*(?:applet|bgsound|portal|fencedframe|input|url)\b"
                    r"|(?:\b(?:background|manifest|ping|codebase|archive|profile|srcdoc|xlink:href)\s*=)"
                    r"|@import|(?:data|vbscript|file)\s*:", re.I)
START_TAG = re.compile(r"<([A-Za-z][^\t\n\f\r />]*)", re.ASCII)
# These tags cannot load external resources on their own. There are no active
# media, script, image, external URL, frame, object or template tags here.
INERT_STARTS = set("""
a abbr acronym address area article aside b basefont big blink blockquote body br
button caption center cite code col colgroup data datalist dd del details dfn dialog
dir div dl dt em fieldset figcaption figure font footer form h1 h2 h3 h4 h5 h6 head
header hgroup hr html i image inert ins kbd label legend li listing main map mark
marquee menu menuitem meter nav nobr noembed noframes ol optgroup option output p
param picture-placeholder plaintext pre progress q rb rp rt rtc ruby s samp search
section select small span strike strong sub summary sup table tbody td textarea tfoot
th thead time title tr tt u ul var wbr xmp
template frameset svg g path rect circle ellipse line polyline polygon foreignobject desc
clippath lineargradient radialgradient stop defs mask marker symbol
math mi mn mo ms mtext annotation-xml annotation semantics mglyph malignmark mrow mfrac
msqrt msub msup msubsup mtable mtr mtd
""".split()) - {"image"}  # "image" is a tree-builder alias for img.
STRUCTURE = re.compile(br"(?m)^#(description|data|errors|new-errors|document-fragment|script-on|script-off|document)\n")


def digest(data):
    return hashlib.sha256(data).hexdigest()


def object_id(body):
    return hashlib.sha1(b"blob " + str(len(body)).encode() + b"\0" + body).hexdigest()


def load_inventory(source):
    tree = subprocess.run(["git", "-C", str(source), "ls-tree", "-r", "-z", REVISION, "--", PREFIX],
                          capture_output=True, check=True, timeout=10).stdout
    inventory = []
    for rec in tree.split(b"\0"):
        if not rec:
            continue
        meta, name = rec.split(b"\t", 1)
        mode, kind, oid = meta.decode().split()
        name = name.decode("utf-8")
        if not name.endswith(".dat"):
            continue
        if mode != "100644" or kind != "blob" or not name.startswith(PREFIX):
            raise ValueError("Unrecognized upstream file entry")
        inventory.append((name, oid))
    if not inventory or len(inventory) != len(dict(inventory)):
        raise ValueError("Missing or duplicate upstream inventory")
    return sorted(inventory)


def read_blob(source, source_files, cache, path, oid):
    if source_files is not None:
        exact = (source_files / path).resolve()
        if not exact.is_relative_to(source_files):
            raise ValueError("Upstream fixture leaves the supplied checkout")
        if exact.is_file():
            return exact.read_bytes()
    if cache is not None and (cache / oid).is_file():
        return (cache / oid).read_bytes()
    result = subprocess.run(["git", "-C", str(source), "cat-file", "blob", oid],
                            env={**os.environ, "GIT_NO_LAZY_FETCH":"1"},
                            capture_output=True, timeout=10)
    return result.stdout if result.returncode == 0 else None


def split_fixture_fields(body):
    # WPT uses LF as framing, not splitlines(): literal CR/FF/line separators
    # can be parser input. Only trim the framing LF at end of #data.
    matches = list(STRUCTURE.finditer(body))
    current = {}
    for i, m in enumerate(matches):
        key = m[1].decode()
        if (key in ("description", "data") and "data" in current):
            yield current
            current = {}
        if key in current:
            raise ValueError(f"Duplicate WPT section {key}")
        current[key] = body[m.end() : matches[i+1].start() if i+1 < len(matches) else len(body)]
    if current:
        yield current


def upstream_projection(lines):
    """Discard whole multiline comments before the legacy tree reader."""
    in_comment = False
    in_text = False
    filtered = []
    for line in lines:
        if in_comment:
            in_comment = not line.endswith(" -->")
            continue
        if in_text:
            filtered.append(line)
            in_text = not line.endswith('"')
            continue
        if line.startswith("| "):
            node = line[2:].lstrip(" ")
            if node.startswith("<!-- "):
                in_comment = not node.endswith(" -->")
                continue
            if node.startswith('"'):
                in_text = len(node) == 1 or not node.endswith('"')
        filtered.append(line)
    if in_comment:
        raise ValueError("Unterminated serialized comment")
    return expected_tree(filtered)


def case_fields(path, body):
    filename = path.removeprefix(PREFIX)
    all_fields = list(split_fixture_fields(body))
    if len(all_fields) != len(re.findall(br"(?m)^#data\n", body)):
        raise ValueError("Fixture framing disagrees with the number of data sections")
    result = []
    for i,f in enumerate(all_fields,1):
        ident = f"{filename}:{i:04d}"
        raw = f.get("data", b"").removesuffix(b"\n")
        item = {"id":ident,"sha256":digest(raw),
                "fragment": "document-fragment" in f,
                "scripting": "on" if "script-on" in f else "off" if "script-off" in f else "both"}
        # Keep explicitly unsafe and scripted data inventory only. Do not
        # forward it to either executable or write it to the evidence report.
        if NAMED_UNSAFE.search(filename):
            item.update(status="excluded_unsafe_file")
        elif not {"data","document","errors"} <= f.keys():
            item.update(status="excluded_fixture_format")
        elif "document-fragment" in f:
            item.update(status="excluded_fragment")
        elif "script-on" in f:
            item.update(status="excluded_script_mode")
        else:
            try:
                text = raw.decode("utf-8")
                tags = {m[1].lower() for m in START_TAG.finditer(text)}
                # Restrict this first broad run to benign inert document
                # markup; never pass an upstream handler or active URL to Chromium.
                if DENY.search(text) or ACTIVE.search(text):
                    item.update(status="excluded_active_or_resource_markup")
                elif not tags <= INERT_STARTS:
                    item.update(status="excluded_unapproved_tag")
                else:
                    item["expected"] = upstream_projection(f["document"].decode("utf-8").split("\n"))
                    item["source"] = text
            except OutsideProjection:
                item.update(status="excluded_tree_projection")
            except (UnicodeDecodeError, ValueError):
                item.update(status="excluded_fixture_format")
        result.append(item)
    return result


def compare_batch(exe, zig, rows, results):
    if not rows:
        return
    try:
        observed = chromium_reference(exe, rows)
    except (OSError, ValueError, TypeError, KeyError, subprocess.SubprocessError):
        if len(rows) > 1:
            split = len(rows)//2
            compare_batch(exe, zig, rows[:split], results)
            compare_batch(exe, zig, rows[split:], results)
        else:
            results[rows[0]["id"]] = {"status":"not_run_chromium"}
        return
    for row in rows:
        expected = row["expected"]
        actual = observed[row["id"]]
        try:
            native = native_reference(zig,row["source"])
        except (OSError, KeyError, ValueError, TypeError, subprocess.SubprocessError):
            results[row["id"]] = {"status":"not_run_zig","chromium_matches_upstream":actual == expected}
            continue
        results[row["id"]] = {"status":"compared","chromium_matches_upstream":actual == expected,
                              "zig_matches_upstream":native == expected,
                              "zig_matches_chromium":native == actual,
                              "zig_upstream_first_difference":difference(expected,native),
                              "zig_chromium_first_difference":difference(actual,native),
                              "chromium_upstream_first_difference":difference(expected,actual)}


def run(source, source_files, cache, zig, chromium, output):
    inventory = load_inventory(source)
    files = []
    rows = []
    for path,oid in inventory:
        f={"path":path,"git_blob":oid}
        body = read_blob(source,source_files,cache,path,oid)
        if body is None:
            f.update(status="unavailable", fixtures=None)
        elif object_id(body) != oid:
            f.update(status="failed_integrity", fixtures=None)
        else:
            try:
                cases = case_fields(path,body)
                f.update(status="inventory_verified",sha256=digest(body),fixtures=len(cases))
                rows.extend(cases)
            except ValueError:
                f.update(status="unreadable_fixture_format",sha256=digest(body),fixtures=None)
        files.append(f)
    if len({r["id"] for r in rows}) != len(rows):
        raise ValueError("Duplicate fixture identities")
    exe, version, sha = chromium_identity(chromium,PIN)
    results = {}
    eligible = [r for r in rows if "source" in r]
    for i in range(0,len(eligible),100):
        compare_batch(exe,zig,eligible[i:i+100],results)
    cases=[]
    for row in rows:
        ident=row["id"]
        case={k:row[k] for k in ("id","sha256","fragment","scripting")}
        case.update({"status":row["status"]} if "status" in row else results[ident])
        cases.append(case)
    dispositions = dict(sorted(Counter(r["status"] for r in cases).items()))
    by_file = {}
    for case in cases:
        by_file.setdefault(case["id"].rsplit(":",1)[0], []).append(case)
    for f in files:
        file_rows = by_file.get(f["path"].removeprefix(PREFIX),[])
        f["disposition"] = dict(sorted(Counter(r["status"] for r in file_rows).items()))
    counts = {"upstream_dat_files":len(files),
              "pinned_files_with_verified_inventory":sum(f["status"]=="inventory_verified" for f in files),
              "files_unavailable":sum(f["status"]=="unavailable" for f in files),
              "files_integrity_or_format_failures":sum(f["status"] not in ("inventory_verified","unavailable") for f in files),
              "upstream_records_in_verified_files":len(cases), "eligible":len(eligible),
              "totals_by_disposition":dispositions,
              "fragment_records":sum(r["fragment"] for r in cases),
              "explicit_script_on_records":sum(r["scripting"] == "on" for r in cases),
              "explicit_script_off_records":sum(r["scripting"] == "off" for r in cases),
              "both_scripting_modes_records":sum(r["scripting"] == "both" for r in cases),
              **{key:sum(r.get(key) is True and r["status"] == "compared" for r in cases) for key in
                 ("chromium_matches_upstream","zig_matches_upstream","zig_matches_chromium")}}
    full = {"schema":1,
            "scope":"All *.dat paths at the pinned WPT HTML parsing tree; each available record classified. Compared records score inert document-mode element/text, parent, namespace and attributes only.",
            "not_measured":["HTML fragment parsing","active scripting","HTML parse errors","comment and doctype nodes","template contents","HTML APIs and non-tree-construction WPT"],
            "source_revision":REVISION,"chromium":{"version":version,"launcher_sha256":sha},
            "counts":counts,"files":files,"cases":cases}
    output.write_text(json.dumps(full,ensure_ascii=True,indent=2)+"\n",encoding="utf-8")
    print(json.dumps(counts,indent=2))
    if counts["files_unavailable"] or counts["files_integrity_or_format_failures"] or len(eligible) != dispositions.get("compared",0):
        return 2
    return int(any(r["status"]!="compared" or not all(r.get(k) is True for k in ("zig_matches_upstream","zig_matches_chromium")) for r in cases))


def main():
    p=argparse.ArgumentParser(description=__doc__)
    for name in ("source","zig","chromium","output"):
        p.add_argument("--"+name,type=Path,required=True)
    p.add_argument("--source-files",type=Path,help="Optional extracted archive for pinned Git blobs")
    p.add_argument("--blob-cache",type=Path)
    a=p.parse_args()
    return run(a.source,a.source_files.resolve(strict=True) if a.source_files else None,a.blob_cache,a.zig.resolve(strict=True),a.chromium,a.output)

if __name__=="__main__":
    raise SystemExit(main())
