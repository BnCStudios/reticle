"""Compare inert tree projections to pinned Chrome. No conformance credit."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import sys

from playwright.sync_api import sync_playwright

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "zig-browser-compliance-v5/standards"))
from run_wpt_tree import NS, expected_tree, normalize, difference
from wide_html import split_fixture_fields

CHROME = "b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
WPT = "87fa1c988337be8a0629c8f78d7a89c8d29d8c32"
# Lock entire source files, including the fragment metadata and upstream trees.
FILES = {
    "plain-text-unsafe.dat": ("016ec8acc054e4e8d7f5c156687b0ed563f271b3ac928dad9a9f1566f6c5f8f5", [24, 25, 26, 47, 48]),
    "search-element.dat": ("625ba3dcc1b8cf8688c0ee4ebd22308554a134b916f692bf64cbb54b8b705cae", [4, 5, 6, 7, 8]),
    "template.dat": ("72667fae7be5d2020b679409e45fed7b6923a3e9394da11a02c5bd9650323264", [120, 124]),
    "tests19.dat": ("cb2f0875d14da9d96f939b7d549953f8f26e70ea14861935d07d828ab04e0e1d", [48, 49, 50, 51]),
    "tests_innerHTML_1.dat": ("acb9f835119e302d33204f437d54637a84ae26608ccb7bc961c6f7f44202a44c", [76]),
}

OBSERVE = """([source,ns,name]) => {
  const doc = new DOMParser().parseFromString(ns ? "<!doctype html>" : source, "text/html");
  let root = doc;
  if (ns) {
    root = doc.createElementNS(ns, name);
    root.innerHTML = source;
    root = root.content || root;
  }
  const rows = [];
  function walk(node, parent) {
    for (const n of node.childNodes) {
      if (n.nodeType === 1) {
        const i = rows.length;
        rows.push({kind: "element", parent, value: n.localName, namespace: n.namespaceURI,
          attributes: [...n.attributes].map(a => ({
            namespace: a.namespaceURI, local_name: a.localName, value: a.value
          }))});
        walk(n, i);
      } else if (n.nodeType === 3) {
        rows.push({kind: "text", parent, value: n.data, namespace: null, attributes: []});
      }
    }
  }
  walk(root, null);
  return rows;
}"""


def sha(data):
    return hashlib.sha256(data).hexdigest()


def originals(root):
    for name, (digest, indexes) in FILES.items():
        data = (root / "html/syntax/parsing/resources" / name).read_bytes()
        if sha(data) != digest:
            raise ValueError(f"Unexpected WPT input: {name}")
        cases = list(split_fixture_fields(data))
        for i in indexes:
            fields = cases[i - 1]
            ctx = fields.get("document-fragment", b"").decode().split()
            if len(ctx) == 1:
                ctx.insert(0, "html")
            yield (f"{name}:{i:04}", fields["data"].removesuffix(b"\n"), ctx,
                   expected_tree(fields["document"].decode().split("\n")))


def controls():
    atoms = ["", "\0", "\0\0", "a\0b", "a<\0b", "<<\0", "< \0", "<\0\0", "<\0>\0",
             "<\0x<\0b", "&\0", "&amp;\0", "&am\0p;", "&#0;", "&#0;\0", "&lt;\0",
             "&#60;\0", "\r\0\n", "\0\r\n", "&#\0;", "&amp\0;", "a<\0\0b", "a<\0>\0",
             "&lt;/A\0", "�", "&notin;\0", "\r\n<\0\r", "é\0☃"]
    prefixes = ["</", "</A", "</t", "</textare", "</foo", "</aQz", "</a0", "</1", "</a/",
                "</a/ ", "</a\n", "</a-", "</të", "</é", "</A&", "</*", "</x?", "<a", "</<",
                "</</A", "<//", "&lt;/A", "</a\0", "</a>", "a<\0", "</a\r", "</a#", "</A:",
                "</a=", "</a_", "<!", "<A", "</AAA" * 30]
    for tag in ["body", "div", "textarea", "title", "style", "script", "plaintext", "xmp",
                "textarea-in-body", "title-in-body", "title-in-fragment", "textarea-in-fragment"]:
        tails = [t + "\0X" for t in prefixes] if tag in ("title", "textarea") else []
        for i, x in enumerate(atoms + tails):
            ctx, source = ["html", tag], x
            if tag == "body":
                ctx, source = [], "<body>" + x
            elif "-in-" in tag:
                name, kind = tag.split("-in-")
                ctx = [] if kind == "body" else ["html", "div"]
                source = ("" if ctx else "<body>") + f"<{name}>{x}</{name}>"
            yield f"{tag}:{i}", source.encode(), ctx, None

    values = ["", " \t\r\n", "\0", "�", "&#65533;", "&#0;", "&#xFFFD;", "� �", "x",
              "x�", "�y", "x&#0;", "&#0;x", "\u00a0", "\u200b", "\u0301", "\u0085", "&nbsp;",
              "&amp;", "&#xD800;", "&#x110000;", "&#x1F600;", "\uFFFC", "\uFFFE", "A\uFEFF"]
    for tag in ["data", "svg", "math", "div", "body"]:
        for i, x in enumerate(values):
            if tag != "data":
                x = f"<{tag}>" + x + ("" if tag == "body" else f"</{tag}>")
            raw = "<!doctype html>" + x + "<frameset><frame></frameset>"
            yield f"frameset:{tag}:{i}", raw.encode(), [], None


def native(exe, raw, ctx, compat):
    command = "snapshot-" + ("chromium-" if compat else "") + ("fragment" if ctx else "dom")
    proc = subprocess.run([exe, command, *ctx], input=raw, capture_output=True, check=True, timeout=5)
    return normalize(json.loads(proc.stdout)["nodes"])


def measure(page, exe, cases):
    results = {}
    matches = 0
    for name, raw, ctx, upstream in cases:
        ns, tag = (NS["" if ctx[0] == "html" else ctx[0]], ctx[1]) if ctx else (None, None)
        chrome = normalize(page.evaluate(OBSERVE, [raw.decode(), ns, tag]))
        standard = native(exe, raw, ctx, False)
        compat = native(exe, raw, ctx, True)
        if name in results or compat != chrome:
            raise ValueError((name, "duplicate or mismatch", difference(chrome, compat)))
        if upstream is not None and (upstream == chrome or standard not in (upstream, chrome)):
            raise ValueError((name, "unexpected reference classification"))
        matches += int(standard == chrome)
        results[name] = [sha(raw), ctx, sha(json.dumps(chrome, sort_keys=True).encode()), standard == chrome]
    return {"cases": len(results), "compatible": len(results), "default_matches_chrome": matches,
            "receipt_sha256": sha(json.dumps(results, sort_keys=True).encode())}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("native", "chromium", "wpt"):
        parser.add_argument("--" + name, required=True, type=Path)
    args = parser.parse_args()
    if sha(args.chromium.read_bytes()) != CHROME:
        raise ValueError("Expected pinned Chrome Headless Shell 158.0.8127.107")
    with sync_playwright() as pw:
        browser = pw.chromium.launch(executable_path=str(args.chromium.resolve()), chromium_sandbox=True)
        page = browser.new_page(offline=True, service_workers="block", java_script_enabled=False)
        page.route("**/*", lambda route: route.abort())
        splits = measure(page, args.native.resolve(), originals(args.wpt))
        probes = measure(page, args.native.resolve(), controls())
        browser.close()
    if splits["cases"] != 17 or probes["cases"] != 527:
        raise ValueError("Incomplete differential")
    print(json.dumps({"wpt_revision": WPT, "chrome_sha256": CHROME, "native_sha256": sha(args.native.read_bytes()),
                      "reference_splits": splits, "authored": probes, "new_credits": 0}, indent=2))


if __name__ == "__main__":
    main()
