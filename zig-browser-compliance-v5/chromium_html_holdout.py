"""Fixed, independently authored HTML holdout against the same real Chromium DOM.

The scoped projection contains element local names, text and parent order only.
No external fixtures, scripts supplied by callers, or sandbox-disabling flags.
"""
from __future__ import annotations

from collections import Counter
from hashlib import file_digest, sha256
from pathlib import Path
from tempfile import TemporaryDirectory
import argparse
import json
import re
import subprocess

from css_reference import Output
from html_chromium import validate_tree

VERSION = "158.0.8127.107"

FIXTURES = [
    ("document", "Empty input", ""),
    ("document", "Doctype and title without body", "<!doctype html><title>Hours</title>"),
    ("document", "Literal text before the first block", "Front desk<main><h1>Hours</h1></main>"),
    ("document", "Metadata followed by body without end tags", "<meta charset=utf-8><title>Field notes</title><article>Notes"),
    ("document", "Explicit body and omitted head", "<html lang=en><body><nav>Map</nav></body></html>"),
    ("document", "Text after the explicit body", "<html><head></head><body><section>Inside</section></body>Outside</html>"),
    ("document", "Explicit empty document", "<!doctype html><html><head></head><body></body></html>"),
    ("document", "Ordered document siblings with nested anchor", "<html><head></head><body><header>Library</header><article><p><a>Guide</a> for visitors</p></article><footer>Hours</footer></body></html>"),
    ("recovery", "Paragraph followed by section", "<p>Opening<section>Chapter</section>Closing"),
    ("recovery", "Nested unordered list and optional item end tags", "<ul><li>Fruit<ul><li>Apple<li>Pear</ul><li>Bread</ul>"),
    ("recovery", "Headings closed by another heading", "<h2>First<h3>Second</h3><p>Next"),
    ("recovery", "Nested misordered inline nodes", "<p><strong>Bold<em>Both</strong>Italic</em>Plain</p>"),
    ("recovery", "Missing paragraph start with trailing close", "<section>Lead</p><span>Trail</span></section>"),
    ("recovery", "Unmatched end tag around balanced elements", "<div><em>First</em></aside>Second</div>"),
    ("recovery", "Self-closing syntax on an HTML non-void tag", "<article/><p>Read</p>"),
    ("recovery", "Void closing tag handled in body context", "<p>Before</br>After</p>"),
    ("table/forms", "Consecutive rows and cells without end tags", "<table><tr><th>Day<th>Hours<tr><td>Mon<td>9-5</table>"),
    ("table/forms", "Colgroup implied for col children", "<table><col><col><tr><td>A</td><td>B</td></tr></table>"),
    ("table/forms", "Caption, explicit rowgroup and footer", "<table><caption>Market</caption><tbody><tr><td>Fruit</td></tr></tbody><tfoot><tr><td>Total</td></tr></tfoot></table>"),
    ("table/forms", "Foster parent an element before table", "<section><table><p>Legend</p><tr><td>Cell</td></tr></table></section>"),
    ("table/forms", "Text adjacent to table rowgroup", "<div>Before<table>Loose<tbody><tr><td>Cell</td></tr></tbody></table>After</div>"),
    ("table/forms", "Options implicitly close within select", "<select><option>January<option>February<option>March</select>"),
    ("table/forms", "Nested form start is ignored", "<form><p>Address<form><label>Street<input></label></form><button>Save</button></form>"),
    ("table/forms", "Option group boundaries", "<select><optgroup label=North><option>Maple<optgroup label=South><option>Pine</select>"),
    ("text/tokenizer", "Named entities chosen by longest match", "<p>&notin; &notit; &copy; &amp;</p>"),
    ("text/tokenizer", "Two-codepoint and uncommon named entities", "<p>&NotEqualTilde; &CounterClockwiseContourIntegral; &fjlig;</p>"),
    ("text/tokenizer", "Numeric range replacement and Windows-1252 remapping", "<p>&#128; &#xD800; &#x110000; &#x80; &#160;</p>"),
    ("text/tokenizer", "Missing numeric-reference semicolon", "<p>Code &#65 text and &#x42!</p>"),
    ("text/tokenizer", "Unknown reference and bare ampersand", "<p>North & South &bogus; &amp; West</p>"),
    ("text/tokenizer", "Ordinary CRLF and CR text normalization", "<article>one\r\ntwo\rthree\nfour</article>"),
    ("text/tokenizer", "Declaration resumes body tokens", "<main>a<?note item?><p>b</p><!-- okay -->c</main>"),
    ("text/tokenizer", "Incomplete trailing start tag", "<p>A</p><address class='open"),
    ("special content", "Title RCDATA and named reference in an omitted head", "<title>Q &quot;A&quot; <note></title><aside>From title</aside>"),
    ("special content", "RCDATA treats apparent start tag as text", "<textarea>first &lt;x&gt; <b>literal</b> &copy;</textarea><p>Read</p>"),
    ("special content", "Raw style leaves reference text unchanged", "<style>p::before{content:'&amp; <b>'}</style><p>Read</p>"),
    ("special content", "Raw script data and surrounding siblings", "<main>Before<script type='application/json'>{\"name\":\"A&B\",\"text\":\"<item>\"}</script>After</main>"),
    ("special content", "Leading newline in listing mode", "<listing>\nfirst\nsecond</listing><p>After</p>"),
    ("special content", "Template contains nested template and table", "<section>Before<template><table><tr><td>Cell</td></tr></table><template>Inner</template></template>After</section>"),
    ("special content", "SVG adjusted names and HTML integration point", "<svg viewBox='0 0 1 1'><foreignObject><section>Note</section></foreignObject><clipPath></clipPath></svg>"),
    ("special content", "Foreign SVG CDATA followed by normal markup", "<svg><desc><![CDATA[a<b & c]]></desc></svg><p>After</p>"),
]


def cases():
    return [(f"HTML-H{i:03d}", *case) for i, case in enumerate(FIXTURES, 1)]


SCRIPT = """
const project = doc => {
  const rows = [];
  function walk(node, parent) {
    for (const child of node.childNodes) {
      if (child.nodeType === Node.ELEMENT_NODE) {
        const idx = rows.length;
        rows.push({kind:'element', parent, value:child.localName});
        walk(child, idx);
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
  inputs.map(([id, source]) => ({id, nodes:project(parser.parseFromString(source, 'text/html'))}))
);
"""


def page_text():
    payload = json.dumps([(key, source) for key, _, _, source in cases()], ensure_ascii=True).replace("<", "\\u003c")
    return ("<!doctype html><meta charset=utf-8>"
            "<meta http-equiv=Content-Security-Policy content=\"default-src 'none'; script-src 'unsafe-inline'\">"
            "<body><pre id=css-result></pre><script>const inputs=" + payload + ";\n" + SCRIPT + "</script>")


def digest(exe):
    with exe.open("rb") as handle:
        return file_digest(handle, "sha256").hexdigest()


def data_version(exe):
    version = subprocess.run([str(exe), "--version"], capture_output=True,
                             encoding="utf-8", timeout=8, check=True).stdout.strip()
    if not re.fullmatch(r"(?:Chromium|Google Chrome(?: for Testing)?|Chrome Headless Shell|HeadlessChrome) "
                        + re.escape(VERSION) + r"(?: [^\r\n]+)?", version):
        raise ValueError(f"Expected real Chromium version {VERSION}, found {version!r}")
    return version


def parse_reference(raw):
    items = json.loads(raw)
    keys = [key for key, _, _, _ in cases()]
    if (not isinstance(items, list) or len(items) != len(keys)
            or any(not isinstance(row, dict) or set(row) != {"id", "nodes"} or row["id"] != key
                   for key, row in zip(keys, items, strict=True))):
        raise ValueError("Incomplete or misordered Chromium holdout report")
    return {row["id"]: validate_tree(row["nodes"]) for row in items}


def reference(exe):
    with TemporaryDirectory(prefix="zig-html-holdout-chromium-") as tmp:
        root = Path(tmp)
        page = root / "fixed-fixtures.html"
        page.write_text(page_text(), encoding="utf-8")
        proc = subprocess.run(
            [str(exe), "--headless", "--dump-dom", "--disable-background-networking", "--no-first-run",
             "--no-default-browser-check", "--disable-sync", f"--user-data-dir={root/'profile'}", page.as_uri()],
            capture_output=True, encoding="utf-8", timeout=40, check=True,
        )
    if len(proc.stdout) > 2_000_000:
        raise ValueError("Chromium output exceeded the holdout bound")
    parser = Output()
    parser.feed(proc.stdout)
    return parse_reference(parser.data)


def native_snapshot(exe, command, source):
    process = subprocess.run([str(exe), command], input=source.encode("utf-8"),
                             capture_output=True, timeout=4, check=True)
    if process.stderr or len(process.stdout) > 1_048_576:
        raise ValueError("Unexpected native response")
    result = json.loads(process.stdout)
    if not isinstance(result, dict) or type(result.get("schema")) is not int or result["schema"] != 1:
        raise ValueError("Invalid native schema")
    if set(result) == {"schema", "parse_error"} and isinstance(result["parse_error"], str):
        return {"parse_error": result["parse_error"]}
    if set(result) == {"schema", "nodes"}:
        return validate_tree(result["nodes"])
    raise ValueError("Unexpected native output")


def first_difference(want, got):
    if isinstance(got, dict):
        return got
    for i, (expected, observed) in enumerate(zip(want, got)):
        if expected != observed:
            return {"row": i, "chromium": expected, "zig": observed}
    if len(want) != len(got):
        return {"chromium_rows": len(want), "zig_rows": len(got)}
    return None


def run_native(rows, exe, command):
    counts = Counter()
    for row in rows:
        try:
            got = native_snapshot(exe, command, row["source"])
            diff = first_difference(row["chromium"], got)
            status = "pass" if diff is None else "fail"
            result = {"status": status, "nodes": got}
            if diff is not None:
                result["first_difference"] = diff
        except (OSError, ValueError, subprocess.SubprocessError) as exc:
            status = "not_run"
            result = {"status": status, "reason": f"{type(exc).__name__}: {str(exc)[:200]}"}
        counts[status] += 1
        row["native"][command] = result
    return {k: counts[k] for k in ("pass", "fail", "not_run")}


def compare(exe, baseline, candidate=None, base_command="snapshot", candidate_command="snapshot"):
    browser_id = data_version(exe)
    observed = reference(exe)
    rows = [{"id": key, "group": group, "feature": feature, "source": source,
             "source_sha256": sha256(source.encode()).hexdigest(), "chromium": observed[key], "native": {}}
            for key, group, feature, source in cases()]
    machine = {"version": browser_id, "binary_sha256": digest(exe)}
    # Separate internal labels where the two executables share one command.
    baseline_summary = run_native(rows, baseline, base_command)
    for row in rows:
        row["native"]["strict"] = row["native"].pop(base_command)
    report = {"schema": 1, "scope": "element localName, literal text, and preorder parent indices only",
              "browser": machine, "strict_binary_sha256": digest(baseline),
              "strict": baseline_summary, "cases": rows}
    if candidate is not None:
        report["candidate"] = run_native(rows, candidate, candidate_command)
        for row in rows:
            row["native"]["candidate"] = row["native"].pop(candidate_command)
        report["candidate_binary_sha256"] = digest(candidate)
        report["recovered"] = [r["id"] for r in rows if r["native"]["strict"]["status"] == "fail"
                               and r["native"]["candidate"]["status"] == "pass"]
        report["regressed"] = [r["id"] for r in rows if r["native"]["strict"]["status"] == "pass"
                                and r["native"]["candidate"]["status"] != "pass"]
    return report


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--chromium", type=Path, required=True)
    p.add_argument("--baseline", type=Path, required=True)
    p.add_argument("--candidate", type=Path)
    p.add_argument("--baseline-command", choices=["snapshot", "snapshot-strict"], default="snapshot")
    p.add_argument("--candidate-command", choices=["snapshot", "snapshot-browser"], default="snapshot")
    p.add_argument("--output", type=Path, required=True)
    a = p.parse_args()
    report = compare(a.chromium.resolve(), a.baseline.resolve(), a.candidate.resolve() if a.candidate else None,
                     a.baseline_command, a.candidate_command)
    a.output.write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print({k: report[k] for k in ("strict", "candidate", "recovered", "regressed") if k in report})
    return int(bool(report.get("regressed") or report["strict"]["not_run"]
                    or report.get("candidate", {}).get("not_run")))


if __name__ == "__main__":
    raise SystemExit(main())
