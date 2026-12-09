"""Compare unchanged HTML/XHTML WPT reftests with one pinned Ahem resource graph."""
from collections import Counter
import importlib.util
import re
from tempfile import TemporaryDirectory
from pathlib import Path
import sys
from urllib.parse import urlsplit

HERE = Path(__file__).resolve().parent
ROOT = next(p for p in HERE.parents if (p / "zig-browser-compliance-v5").is_dir())
PINS = ROOT / "zig-browser-compliance-v5/standards/goal-css54"
spec = importlib.util.spec_from_file_location("pair", PINS / "linked-style-ahem-proof.py")
h = importlib.util.module_from_spec(spec)
spec.loader.exec_module(h)
m, w = h.m, h.wpt
w.css_references_network = m.helper.safe_css_comments
m.SEALED = PINS / "release-css-progress.json"


class ClosedHTML(w.StaticHTML):
    def __init__(self):
        super().__init__()
        self.stock = False

    def handle_starttag(self, tag, attrs):
        values = dict(attrs)
        if tag == "link" and (values.get("rel") or "").lower() == "stylesheet":
            if (self.stock or len(attrs) != len(values) or values.get("href") != h.AHEM_CSS
                    or values.get("type") not in (None, "text/css")
                    or values.get("media") not in (None, "all", "screen")
                    or not values.keys() <= {"rel", "href", "type", "media"}):
                self.deny("nonclosed_html_stylesheet")
            else:
                self.stock = True
            return
        super().handle_starttag(tag, attrs)


def inspect_html(raw):
    if len(raw) > w.MAX_SOURCE or b"\0" in raw:
        raise h.Refusal("source_limits")
    parser = ClosedHTML()
    parser.feed(raw.decode("utf-8", "strict"))
    parser.close()
    if parser.rejected:
        raise h.Refusal(parser.rejected)
    return parser.stock


def inspect(path, raw):
    if h.XHT.search(path):
        h.inspect_xhtml(raw)
        stock = h.FAMILY_LINK in raw or b"href='/fonts/ahem.css'" in raw
        return "application/xhtml+xml", stock
    if h.HT.search(path):
        return "text/html", inspect_html(raw)
    raise h.Refusal("not_html_or_xhtml")


def source(row, side, blobs):
    path = row[side]
    raw = w.verified_bytes(m.SOURCE / path, blobs[path])
    mime, stock = inspect(path, raw)
    assert mime == row[side + "_mime"] and stock == row[side + "_ahem"]
    assert blobs[path][1] == row[side + "_blob"] and m.sha(raw) == row[side + "_sha256"]
    return raw


def enrollment(families, per_family, link_free_only=False):
    sys.path.insert(0, str(m.SOURCE / "tools"))
    import localpaths
    from manifest.sourcefile import SourceFile
    blobs = w.git_blobs(m.GIT)
    inv = m.helper.pin(m.INVENTORY, blobs)
    types = {r["path"]: r["type"] for r in inv["files"]}
    found, groups, counts = [], Counter(), Counter()
    admitted = Counter()
    for path, kind in sorted(types.items()):
        if kind != "reftest" or not any(path.startswith(prefix) for prefix in families):
            continue
        group = "/".join(path.split("/")[:3])
        groups[group] += 1
        try:
            if h.SPECIAL.search(path) or path + ".headers" in blobs:
                raise h.Refusal("nonstandard_test_endpoint")
            test = w.verified_bytes(m.SOURCE / path, blobs[path])
            test_mime, test_stock = inspect(path, test)
            item_type, items = SourceFile(str(m.SOURCE), path, "/", hash=blobs[path][1], contents=test).manifest_items()
            items = list(items)
            if item_type != "reftest" or len(items) != 1 or items[0].url != "/" + path or items[0].to_json()[-1]:
                raise h.Refusal("nonordinary_original_variant")
            refs = list(items[0].references)
            if len(refs) != 1 or refs[0][1] not in {"==", "!="}:
                raise h.Refusal("not_one_original_reference")
            href, op = refs[0]
            parts = urlsplit(href)
            if parts.scheme or parts.netloc or parts.query or parts.fragment:
                raise h.Refusal("nonlocal_original_reference")
            ref = w.source_path(href)
            if types.get(ref) != "support" or ref == path or h.SPECIAL.search(ref) or ref + ".headers" in blobs:
                raise h.Refusal("not_closed_reference_endpoint")
            reference = w.verified_bytes(m.SOURCE / ref, blobs[ref])
            reference_mime, reference_stock = inspect(ref, reference)
            if (test_stock or reference_stock) == link_free_only:
                continue
            counts["admissible"] += 1
            if admitted[group] >= per_family:
                counts["admissible_not_sampled"] += 1
                continue
            admitted[group] += 1
            found.append(dict(url=items[0].url, group=group, test=path, reference=ref, operator=op,
                              original_relative_href=href,
                              test_blob=blobs[path][1], reference_blob=blobs[ref][1],
                              test_sha256=m.sha(test), reference_sha256=m.sha(reference),
                              test_mime=test_mime, reference_mime=reference_mime,
                              test_ahem=test_stock, reference_ahem=reference_stock))
        except (h.Refusal, UnicodeDecodeError, ValueError) as err:
            counts[str(err).splitlines()[0]] += 1
    return blobs, found, counts, groups


def recovered_native(exe, row, blobs, preflight):
    with TemporaryDirectory(prefix="v55-html-ahem-") as tmp:
        pictures = []
        for side in ("test", "reference"):
            opt = "--static-xhtml" if row[side + "_mime"] == "application/xhtml+xml" else "--recover-static-html"
            args = (*h.PROFILE, opt, *h.AHEM_FLAGS)
            raw = source(row, side, blobs)
            pictures.append(m.snapshot(exe, raw, args) if preflight
                            else w.zig_pixels(exe, m.RASTER, raw, Path(tmp), side, native_args=args))
        if preflight:
            return dict(zip(("test", "reference"), pictures, strict=True))
        errors = {side: im for side, im in zip(("test", "reference"), pictures, strict=True) if isinstance(im, dict)}
        if errors:
            return {"status": "native_refused", "details": errors}
        glyphs = {side: bool(re.search(r'href="#n[tu]3-', (Path(tmp) / f"{side}.svg").read_text()))
                  for side in ("test", "reference")}
        return {**w.pair_status(*pictures, row["operator"]),
                "uses_pinned_ahem_outlines": glyphs, "recovered_html_profile": True}


if __name__ == "__main__":
    h.original = source
    h.enrollment = enrollment
    if "--recover-html" in sys.argv:
        sys.argv.remove("--recover-html")
        h.native = recovered_native
        write_original_json = w.write_json
        def write_with_profile(output, result):
            if result.get("native_profiles"):
                result["native_profiles"]["text/html"] = [*result["native_profiles"]["text/html"], "--recover-static-html"]
            write_original_json(output, result)
        w.write_json = write_with_profile
    h.main()
