"""Compare the native parser's HTML element/text tree against real Chromium."""
from __future__ import annotations
import json
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory

from css_reference import Output

PAIRS = [
    ("explicit document skeleton", "<!doctype html><html><head></head><body><p>sample</p></body></html>"),
    ("HTML element name folding", "<HTML><HEAD></HEAD><BODY><SECTION><P>Hello</P></SECTION></BODY></HTML>"),
    ("quoted attribute boundary", '<html><head></head><body><p title="> <">inside</p></body></html>'),
    ("nested block and inline ordering", "<html><head></head><body><main>one<p>two<em>three</em>four</p>five</main></body></html>"),
    ("void element boundaries", "<html><head></head><body><p>one<br>two</p><input><hr></body></html>"),
    ("comment separation of text runs", "<html><head></head><body><p>one<!-- ignored -->two</p></body></html>"),
    ("UTF-8 text preservation", "<html><head></head><body><p>café 雪 🌱</p></body></html>"),
    ("implied html, head, and body", "<p>one</p>"),
    ("implied head and body inside html", "<html><p>one</p></html>"),
    ("head/body transition after title", "<title>Label</title><p>one</p>"),
    ("optional paragraph end tag", "<html><head></head><body><p>one<p>two</body></html>"),
    ("optional list item end tags", "<html><head></head><body><ul><li>one<li>two</ul></body></html>"),
    ("optional description list end tags", "<html><head></head><body><dl><dt>term<dd>definition<dt>other<dd>more</dl></body></html>"),
    ("implied table section", "<html><head></head><body><table><tr><td>cell</td></tr></table></body></html>"),
    ("table foster parenting", "<html><head></head><body><table>loose<tr><td>cell</td></tr></table></body></html>"),
    ("mismatched closing tag recovery", "<html><head></head><body><div><b>inside</div>after</body></html>"),
    ("formatting element reconstruction", "<html><head></head><body><b>one<i>two</b>three</i></body></html>"),
    ("unclosed element at end-of-file", "<html><head></head><body><section><p>unfinished"),
    ("unclosed comment at end-of-file", "<html><head></head><body><p>one</p><!--tail"),
    ("bogus declaration recovery", "<html><head></head><body><!ignored><p>after</p></body></html>"),
    ("duplicate html/body start tags", "<html><head></head><body><html><body><p>inside</p></body></html>"),
    ("named character references", "<html><head></head><body><p>&lt;tag&gt; &amp; text</p></body></html>"),
    ("numeric character references", "<html><head></head><body><p>&#65; &#x1f331; &#0;</p></body></html>"),
    ("RCDATA title character references", "<html><head><title>A &amp; B <plain></title></head><body></body></html>"),
    ("textarea initial newline handling", "<html><head></head><body><textarea>\nlead</textarea></body></html>"),
    ("style raw text retained in DOM", "<html><head><style>p{color:green}</style></head><body><p>text</p></body></html>"),
    ("template contents outside regular DOM children", "<html><head></head><body><template><p>inside</p></template><p>outside</p></body></html>"),
    ("SVG adjusted element names", "<html><head></head><body><svg><linearGradient></linearGradient></svg></body></html>"),
    ("initial newline and carriage-return normalization", "<html><head></head><body><pre>\r\none\rtwo</pre></body></html>"),
    ("ignored end tag before body contents", "<html><head></head><body></span><p>after</p></body></html>"),
]

def cases():
    return [(f"HTML{i:03d}", name, src) for i, (name, src) in enumerate(PAIRS, 1)]

SCRIPT = """
const project = doc => {
  const rows = [];
  function walk(parentNode, parent) {
    for (const child of parentNode.childNodes) {
      if (child.nodeType === Node.ELEMENT_NODE) {
        const index = rows.length;
        rows.push({kind:'element', parent, value:child.localName});
        walk(child, index);
      } else if (child.nodeType === Node.TEXT_NODE) {
        rows.push({kind:'text', parent, value:child.data});
      }
    }
  }
  walk(doc, null);
  return rows;
};
const parser = new DOMParser();
document.getElementById('css-result').textContent = JSON.stringify(
  inputs.map(([id, source]) => ({id,nodes:project(parser.parseFromString(source, 'text/html'))}))
);
"""

def page_text():
    payload = json.dumps([(key, source) for key, _, source in cases()], ensure_ascii=True).replace("<", "\\u003c")
    return ("<!doctype html><meta charset=utf-8><body><pre id=css-result></pre><script>const inputs="
            + payload + ";\n" + SCRIPT + "</script>")

def validate_tree(nodes):
    if not isinstance(nodes, list) or len(nodes) > 4096:
        raise ValueError("Invalid HTML tree size")
    for i, row in enumerate(nodes):
        if not isinstance(row, dict) or set(row) != {"kind", "parent", "value"}:
            raise ValueError("Invalid HTML tree row")
        if row["kind"] not in ("element", "text") or not isinstance(row["value"], str):
            raise ValueError("Invalid HTML tree value")
        parent = row["parent"]
        if parent is not None and (type(parent) is not int or not (0 <= parent < i) or nodes[parent]["kind"] != "element"):
            raise ValueError("Invalid HTML parent index")
    return nodes

def parse_reference(raw):
    rows = json.loads(raw)
    ids = [key for key, _, _ in cases()]
    if (not isinstance(rows, list) or len(rows) != len(ids) or
        any(not isinstance(row, dict) or set(row) != {"id", "nodes"} or row["id"] != key
            for key, row in zip(ids, rows))):
        raise ValueError("Incomplete or malformed Chromium HTML report")
    return {row["id"]: validate_tree(row["nodes"]) for row in rows}

def reference(exe):
    with TemporaryDirectory(prefix="chromium-zig-html-") as tmp:
        root = Path(tmp)
        page = root / "trusted-fixtures.html"
        page.write_text(page_text(), encoding="utf-8")
        proc = subprocess.run(
            [str(exe), "--headless", "--dump-dom", "--disable-background-networking",
             "--no-first-run", "--no-default-browser-check", "--disable-sync",
             f"--user-data-dir={root/'profile'}", page.as_uri()],
            capture_output=True, encoding="utf-8", timeout=50, check=True,
        )
    parser = Output()
    parser.feed(proc.stdout)
    return parse_reference(parser.data)

def native_snapshot(native, source):
    process = subprocess.run([str(native), "snapshot"], input=source.encode("utf-8"),
                             capture_output=True, timeout=4, check=True)
    if process.stderr or len(process.stdout) > 1024 * 1024:
        raise ValueError("Unexpected native HTML response")
    result = json.loads(process.stdout)
    if not isinstance(result, dict) or type(result.get("schema")) is not int or result.get("schema") != 1:
        raise ValueError("Invalid native HTML schema")
    if set(result) == {"schema", "parse_error"} and isinstance(result["parse_error"], str):
        return {"parse_error": result["parse_error"]}
    if set(result) == {"schema", "nodes"}:
        return validate_tree(result["nodes"])
    raise ValueError("Unexpected native tree projection fields")

INFRA_ERRORS = (OSError, ValueError, TypeError, KeyError, subprocess.SubprocessError)

def compare(exe: Path, native: Path):
    base = [{"id": key, "feature": feature, "lane": "html"} for key, feature, _ in cases()]
    try:
        expected = reference(exe)
    except INFRA_ERRORS as err:
        return [dict(row, status="not_run", reason=f"Chromium HTML workload unavailable: {str(err)[:300]}")
                for row in base]
    rows = []
    for row, (_, _, source) in zip(base, cases(), strict=True):
        try:
            actual = native_snapshot(native, source)
            counterpart = expected[row["id"]]
            rows.append(dict(row, status="pass" if actual == counterpart else "fail",
                             chromium=counterpart, zig=actual))
        except INFRA_ERRORS as err:
            rows.append(dict(row, status="not_run", chromium=expected[row["id"]],
                             reason=f"Native HTML workload unavailable: {str(err)[:300]}"))
    return rows
