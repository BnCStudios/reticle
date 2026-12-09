"""Inventory pinned WPT's complete css/ tree and run safe, exact static reftest shards."""
from __future__ import annotations
import argparse
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from functools import lru_cache
import hashlib
from html.parser import HTMLParser
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path, PurePosixPath
import re
import subprocess
import sys
from tempfile import TemporaryDirectory
from threading import Thread
from urllib.parse import unquote, urlsplit
import xml.etree.ElementTree as ET

REVISION = "87fa1c988337be8a0629c8f78d7a89c8d29d8c32"
CHROMIUM = "158.0.8127.107"
WIDTH, HEIGHT = 800, 600
SAFE_TAGS = set("""html head body title meta link style div span p pre h1 h2 h3
h4 h5 h6 ul ol li b i strong em s mark br hr small big tt u sub sup code
q blockquote section article main header footer aside nav dl dt dd table
tbody thead tfoot tr td th colgroup col caption a ins del time kbd nobr var
samp figure figcaption button wbr ruby rb rt rtc rp""".split())
SAFE_ATTRS = set("""id class style title lang dir hidden disabled open role name
content charset type media href rel tabindex width height border align valign
rowspan colspan start reversed value for bgcolor color size lang""".split())
LINK_RELS = {"help", "author", "reviewer", "match", "mismatch", "bookmark"}
CSP = "default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'; sandbox"
MAX_SOURCE = 1024 * 1024
NS = "{http://www.w3.org/2000/svg}"


def git_blobs(repo):
    actual = subprocess.check_output(["git", "-C", str(repo), "rev-parse", REVISION], text=True).strip()
    if actual != REVISION:
        raise ValueError("The required pinned WPT commit was not found.")
    raw = subprocess.check_output(["git", "-C", str(repo), "ls-tree", "-rz", REVISION, "css"])
    blobs = {}
    for line in raw.split(b"\0"):
        if not line:
            continue
        meta, path = line.split(b"\t", 1)
        mode, kind, digest = meta.decode().split()
        assert path.startswith(b"css/") and kind == "blob"
        blobs[path.decode("utf-8")] = (mode, digest)
    if not blobs:
        raise ValueError("Empty WPT css/ tree.")
    return blobs


def verified_bytes(path, meta):
    mode, digest = meta
    if mode not in {"100644", "100755"}:
        raise ValueError("nonregular_git_entry")
    if path.is_symlink():
        raise ValueError("unexpected_symlink")
    content = path.read_bytes()
    header = f"blob {len(content)}\0".encode()
    if hashlib.sha1(header + content, usedforsecurity=False).hexdigest() != digest:
        raise ValueError("source_blob_hash_mismatch")
    return content


def css_references_network(s):
    return re.search(r"\\|/\*|@\s*(?:import|font-face|namespace|document)\b|(?:url|image-set|image|src|paint)\s*\(", s, re.I)


class StaticHTML(HTMLParser):
    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.rejected = None
        self.style = False

    def deny(self, reason):
        if self.rejected is None:
            self.rejected = reason

    def handle_starttag(self, tag, attrs):
        v = dict(attrs)
        if tag not in SAFE_TAGS or any(k not in SAFE_ATTRS and not k.startswith(("data-", "aria-")) for k, _ in attrs):
            self.deny("markup_outside_static_allowlist")
        if len(v) != len(attrs):
            self.deny("duplicate_attribute")
        if tag == "link" and ((v.get("rel") or "").lower() not in LINK_RELS or not v.get("href")):
            self.deny("non_metadata_link")
        if tag != "link" and "href" in v:
            self.deny("navigable_markup")
        if tag == "meta":
            if "charset" in v and (v.get("charset") or "").lower() not in {"utf-8", "utf8"}:
                self.deny("non_utf8")
            if (v.get("name") or "").lower() in {"referrer", "viewport", "color-scheme"}:
                self.deny("custom_environment_metadata")
        if "style" in v and css_references_network(v.get("style") or ""):
            self.deny("css_requires_resource_or_complex_syntax")
        if tag == "style":
            self.style = True

    def handle_endtag(self, tag):
        if tag not in SAFE_TAGS:
            self.deny("markup_outside_static_allowlist")
        if tag == "style":
            self.style = False

    def handle_data(self, data):
        if self.style and css_references_network(data):
            self.deny("css_requires_resource_or_complex_syntax")

    def handle_decl(self, decl):
        if not re.fullmatch(r"doctype\s+html", decl.strip(), re.I):
            self.deny("doctype_outside_static_allowlist")

    def handle_pi(self, data):
        self.deny("processing_instruction")


def safety(content):
    if len(content) > MAX_SOURCE:
        return "source_too_large"
    try:
        decoded = content.decode("utf-8", errors="strict")
        if "\0" in decoded:
            return "nul_byte"
        parser = StaticHTML()
        parser.feed(decoded)
        parser.close()
    except (UnicodeError, ValueError, AssertionError):
        return "not_safe_utf8_html"
    return parser.rejected


def load_catalog(source, blobs):
    # Use the classifier shipped by this exact WPT revision, not suffix guesses.
    sys.path.insert(0, str(source / "tools"))
    import localpaths  # noqa: F401  (WPT vendored import paths)
    from manifest.sourcefile import SourceFile

    files = Counter()
    variants = Counter()
    errors = Counter()
    catalog = {}
    pairs = []
    for path, meta in sorted(blobs.items()):
        try:
            body = verified_bytes(source / path, meta)
        except FileNotFoundError:
            files["unavailable"] += 1
            errors["file_missing"] += 1
            continue
        except ValueError as error:
            files["unavailable"] += 1
            errors[str(error)] += 1
            continue
        try:
            kind, rows = SourceFile(str(source), path, "/", hash=meta[1], contents=body).manifest_items()
            records = []
            if kind != "support":
                for r in rows:
                    records.append({
                        "url": r.url,
                        "refs": list(r.references) if kind == "reftest" else [],
                        "extras": r.to_json()[-1] if kind == "reftest" else {},
                    })
        except (ValueError, TypeError, UnicodeError, AttributeError, LookupError, AssertionError, ET.ParseError) as err:
            files["unclassified"] += 1
            errors[type(err).__name__] += 1
            continue
        files[kind] += 1
        variants[kind] += len(records)
        catalog[path] = kind
        if kind == "reftest":
            pairs.extend({"path":path, "blob":meta[1], **record} for record in records)
    return catalog, files, variants, errors, pairs


def source_path(url):
    url = str(url)
    p = urlsplit(url)
    path = unquote(p.path).lstrip("/")
    if not url.startswith("/") or p.scheme or p.netloc or p.query or p.fragment or "?" in url or "#" in url:
        return None
    if not path.startswith("css/") or any(p in {".", ".."} for p in PurePosixPath(path).parts):
        return None
    return path


def eligibility(source, blobs, catalog, pairs):
    reject = Counter()
    eligible = []

    @lru_cache(maxsize=8192)
    def vetted(path):
        return safety(verified_bytes(source / path, blobs[path]))

    for row in pairs:
        path = row["path"]
        if len(row["refs"]) != 1 or row["extras"]:
            reason = "multiple_references_or_custom_metadata"
        elif source_path(row["url"]) != path:
            reason = "test_url_variant"
        else:
            ref_url, relation = row["refs"][0]
            ref = source_path(ref_url)
            if ref not in catalog or ref == path or relation not in {"==", "!="}:
                reason = "unsupported_reference_location_or_operator"
            elif catalog[ref] != "support":
                reason = "reference_is_not_leaf_support_file"
            elif any(not file.lower().endswith((".html", ".htm")) or re.search(
                r"(?:^|[/.])(?:headers|sub|https|serviceworker|tentative)(?:[./]|$)", file, re.I
            ) for file in (path, ref)):
                reason = "unsupported_syntax_or_harness_mode"
            elif path + ".headers" in blobs or ref + ".headers" in blobs:
                reason = "fixture_requires_custom_headers"
            else:
                reason = vetted(path) or vetted(ref)
                if reason is None:
                    eligible.append({
                        "test":path, "test_blob":row["blob"], "url":row["url"],
                        "reference":ref, "reference_blob":blobs[ref][1], "operator":relation,
                    })
                    continue
        reject[reason] += 1
    return eligible, reject


def serve():
    pages = {}
    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *_):
            pass

        def do_GET(self):
            body = pages.get(self.path)
            if body is None:
                self.send_error(404)
                return
            self.send_response(200)
            self.send_header("Content-Type","text/html; charset=UTF-8")
            self.send_header("Content-Security-Policy", CSP)
            self.send_header("X-Content-Type-Options", "nosniff")
            self.send_header("Cache-Control", "no-store")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
    server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    worker = Thread(target=server.serve_forever, daemon=True)
    worker.start()
    return server, worker, pages


def pixels(path):
    from PIL import Image
    with Image.open(path) as img:
        img = img.convert("RGB")
        if img.size != (WIDTH, HEIGHT):
            raise ValueError("wrong_viewport")
        return img.tobytes(), img.getextrema()


def pair_status(test, reference, op):
    tp, te = test
    rp, re = reference
    if all(lo == hi for lo, hi in te) or all(lo == hi for lo, hi in re):
        return {"status":"inconclusive_uniform_raster"}
    different = sum(tp[i:i+3] != rp[i:i+3] for i in range(0,len(tp),3))
    return {"status":"pass" if (different == 0) == (op == "==") else "mismatch",
            "different_pixels":different,
            "test_rgb_sha256":hashlib.sha256(tp).hexdigest(),
            "reference_rgb_sha256":hashlib.sha256(rp).hexdigest()}


def chrome_pixels(chrome, url, temp, label):
    pic = temp / (label + ".png")
    subprocess.run([
        str(chrome), "--headless", "--disable-background-networking", "--disable-sync",
        "--no-first-run", "--no-default-browser-check", "--force-device-scale-factor=1",
        f"--window-size={WIDTH},{HEIGHT}", f"--screenshot={pic}",
        "--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE 127.0.0.1", f"--user-data-dir={temp/(label+'-profile')}", url,
    ], capture_output=True, check=True, timeout=20)
    return pixels(pic)


def zig_pixels(zig, raster, content, temp, label, *, native_args=()):
    p = subprocess.run([str(zig), "snapshot", "--viewport", str(WIDTH), str(HEIGHT), *native_args],
                       input=content, capture_output=True, timeout=8)
    if p.returncode:
        tag = re.search(r"zig-styled-browser:\s+([A-Za-z0-9_]+)",p.stderr.decode(errors="replace"))
        return {"status":"unsupported" if p.returncode == 1 and tag and not p.stdout else "error",
                "stage":"zig_snapshot", "error": tag[1] if tag else "unknown", "exit":p.returncode}
    svg = json.loads(p.stdout)["svg"]
    if len(svg) > 4_000_000 or re.search(r"<!|url\(\s*[\"']?[^#]", svg, re.I):
        raise ValueError("rejected_native_svg")
    root = ET.fromstring(svg)
    allowed = {"svg","rect","defs","g","clipPath","path","use","linearGradient",
               "radialGradient","stop","line","text","filter","feGaussianBlur","mask","pattern","polygon"}
    if root.tag != NS + "svg" or root.attrib.get("viewBox") != f"0 0 {WIDTH} {HEIGHT}":
        raise ValueError("invalid_native_svg")
    for element in root.iter():
        if not element.tag.startswith(NS) or element.tag[len(NS):] not in allowed:
            raise ValueError("unsafe_native_svg_tag")
        for attr, val in element.attrib.items():
            key = attr.rsplit("}",1)[-1].lower()
            if key.startswith("on") or key in {"base","style"} or (key=="href" and not val.startswith("#")):
                raise ValueError("unsafe_native_svg_attr")
    source = temp / (label + ".svg")
    pic = temp / (label + "-native.png")
    source.write_text(svg, encoding="utf-8")
    subprocess.run([str(raster), str(source), "--batch-process", "--export-area-page",
                    "--export-type=png", f"--export-filename={pic}", f"--export-width={WIDTH}",
                    f"--export-height={HEIGHT}"], capture_output=True, check=True, timeout=20)
    return pixels(pic)


def run_pair(case, source, blobs, chrome, zig, raster, server, pages, *, native_args=()):
    row = dict(case)
    phase = ("test", "reference")
    key = [f"/{case[field+'_blob']}-{field}.html" for field in phase]
    bodies = [verified_bytes(source / case[field], blobs[case[field]]) for field in phase]
    if any(safety(body) for body in bodies):
        raise ValueError("Safety classification changed before execution")
    with TemporaryDirectory(prefix="wide-wpt-css-") as workspace:
        temp = Path(workspace)
        for url, body in zip(key, bodies, strict=True):
            pages[url] = body
        prefix = f"http://127.0.0.1:{server.server_port}"
        try:
            shots = [chrome_pixels(chrome, prefix + u, temp, label) for u, label in zip(key, phase, strict=True)]
            row["chromium"] = pair_status(*shots, case["operator"])
        except (OSError, ValueError, subprocess.SubprocessError) as error:
            row["chromium"] = {"status":"error", "error":type(error).__name__}
        try:
            shots = [zig_pixels(zig, raster, content, temp, label, native_args=native_args) for content, label in zip(bodies, phase, strict=True)]
            if any(isinstance(s,dict) for s in shots):
                row["zig"] = {"status":"error" if any(isinstance(s,dict) and s["status"]=="error" for s in shots) else "unsupported",
                              "details":{field:s for field,s in zip(phase,shots,strict=True) if isinstance(s,dict)}}
            else:
                row["zig"] = pair_status(*shots, case["operator"])
        except (OSError, ValueError, KeyError, ET.ParseError, subprocess.SubprocessError) as error:
            row["zig"] = {"status":"error", "error":type(error).__name__}
    if row["chromium"]["status"] == row["zig"]["status"] == "pass":
        row["paired"] = "both_match_upstream_relationship"
    elif row["chromium"]["status"] == "pass" and row["zig"]["status"] == "mismatch":
        row["paired"] = "native_mismatch"
    else:
        row["paired"] = "unscored"
    return row


def write_json(path, report):
    path.parent.mkdir(parents=True, exist_ok=True)
    staging = path.with_name(path.name + ".tmp")
    staging.write_text(json.dumps(report, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    staging.replace(path)


def main():
    p = argparse.ArgumentParser(description=__doc__)
    for name in ("git-tree","source","output"):
        p.add_argument("--"+name, type=Path, required=True)
    for name in ("chromium","zig","svg-rasterizer","inventory-output"):
        p.add_argument("--"+name, type=Path)
    p.add_argument("--shard-count", type=int, default=32)
    p.add_argument("--shard-index", type=int, default=0)
    p.add_argument("--jobs", type=int, default=4)
    a = p.parse_args()
    if not 1 <= a.jobs <= 8 or not 0 <= a.shard_index < a.shard_count:
        p.error("Invalid parallelism or shard index.")
    engines = (a.chromium, a.zig, a.svg_rasterizer)
    if any(engines) and not all(engines):
        p.error("Supply all three engines, or none for inventory only.")
    source = a.source.resolve(strict=True)
    blobs = git_blobs(a.git_tree.resolve(strict=True))
    catalog, files, variants, errors, pairs = load_catalog(source, blobs)
    eligible, excluded = eligibility(source,blobs,catalog,pairs)
    selected = [x for x in eligible if int(hashlib.sha256(x["url"].encode()).hexdigest(),16) % a.shard_count == a.shard_index] if all(engines) else []
    counts = {
        "tracked_files":len(blobs), "classified_files":len(catalog), "file_types":dict(files),
        "run_variants":dict(variants), "classification_errors":dict(errors), "reftest_variants":len(pairs),
        "eligible":len(eligible), "selected":len(selected), "unrun_eligible":len(eligible)-len(selected),
        "exclusions":dict(excluded),
    }
    if sum(files.values()) != len(blobs) or len(eligible)+sum(excluded.values()) != len(pairs):
        raise ValueError("Inventory failed reconciliation.")
    report = {"schema":1,"revision":REVISION,
              "scope":"Full pinned Git css/ source inventory + upstream SourceFile manifest variants. Deterministic subset of exact script-free leaf reftests over CSP-sandboxed loopback; not official wptrunner or cross-engine pixel equality.",
              "viewport":{"width":WIDTH,"height":HEIGHT,"device_scale":1},
              "shard":{"count":a.shard_count,"index":a.shard_index,"selection":"SHA256 canonical WPT URL mod count"},
              "counts":counts,"results":[]}
    print(json.dumps(counts, sort_keys=True), flush=True)
    if a.inventory_output:
        write_json(a.inventory_output,{"revision":REVISION,"scope":report["scope"],"counts":counts,
                                        "files":[{"path":name,"type":catalog.get(name,"unclassified_or_unavailable"),
                                                  "blob":meta[1]} for name,meta in sorted(blobs.items())],
                                        "eligible":eligible})
    if selected:
        sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
        from chromium_gate import chromium_identity
        chrome, version, sha = chromium_identity(a.chromium, CHROMIUM)
        zig, raster = a.zig.resolve(strict=True), a.svg_rasterizer.resolve(strict=True)
        report["chromium"] = {"version":version,"sha256":sha}
        server, worker, pages = serve()
        try:
            with ThreadPoolExecutor(max_workers=a.jobs) as pool:
                report["results"] = list(pool.map(lambda r: run_pair(r,source,blobs,chrome,zig,raster,server,pages),selected))
        finally:
            server.shutdown()
            server.server_close()
            worker.join()
    for engine in ("chromium","zig"):
        counts[engine] = dict(Counter(x[engine]["status"] for x in report["results"]))
    counts["paired"] = dict(Counter(x["paired"] for x in report["results"]))
    write_json(a.output, report)
    print(json.dumps(counts, sort_keys=True), flush=True)
    return 0

if __name__ == "__main__":
    raise SystemExit(main())
