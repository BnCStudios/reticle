"""Create an offline measured parity report, without transferring or running source."""
import json
from html import escape
from pathlib import Path

ROOT=Path(__file__).resolve().parent
def read(name):
    return json.loads((ROOT/name).read_bytes())

def main():
    base=read("chromium-230-before-v7.json")
    target=read("chromium-230-after-v7.json")
    if target["browser"]!=base["browser"]:
        raise ValueError("Mixed Chromium reference.")
    progress=read("chromium-230-progress-v7.json")
    first=read("chromium-html-holdout-v7.json")
    after=read("chromium-html-holdout-v7-followup.json")
    geo=read("chromium-css-geometry-v7.json")
    entities=read("chromium-entities-v7.json")
    test262=read("standards/test262_report.json")
    wpt=read("standards/wpt_chromium_report.json")
    lanes=[
        ("Original Chromium-paired cases",f'{progress["old_matches"]} → {progress["new_matches"]}/{progress["total"]}',f'{progress["regressions"]} regressions. Existing viewport CSS and JS semantics preserved.', "real paired runtime"),
        ("HTML tree projection",f'{base["lanes"]["html"]["pass"]} → {target["lanes"]["html"]["pass"]}/30',"Element names, text and parent order; not attribute or browser API parity.","real paired runtime"),
        ("HTML independent holdout",f'{first["strict"]["pass"]} → {first["candidate"]["pass"]}/40',f'First blind run. After seeing and fixing the gaps, follow-up: {after["candidate"]["pass"]}/40.',"real paired runtime"),
        ("CSS geometry and authored colors",f'{geo["counts"]["pass"]}/24',f'{geo["counts"]["fail"]} differences. Includes explicit versus ordinary block-flow configurations.',"real paired runtime"),
        ("HTML character reference contexts",f'{entities["equal"]:,}/{entities["paired_observations"]:,}',f'{entities["different"]} mismatching contexts. Standalone decoder, not whole-document conformance.',"real paired runtime"),
        ("Exact pinned Test262 subset",f'{test262["counts"]["pass"]}/7',f'{test262["counts"]["gap"]} known gap. Narrow primitive assertion adapter.',"upstream test bytes"),
        ("Exact pinned WPT case", "Chromium matched",f'{wpt["chromium"]["different_pixels"]} pixel differences in Chromium’s test / reference pair. Zig cannot render the case yet.',"real Chrome pixels · Zig blocked"),
    ]
    out='''<!doctype html><html lang=en><meta charset=utf-8><meta name="viewport" content="width=device-width">
<title>Pure Zig · Chromium parity evidence</title>
<style>
body{margin:0;background:#0e1524;color:#e8f2ff;font:16px/1.55 system-ui}
main{padding:clamp(20px,4vw,54px);max-width:1120px;margin:auto}
h1{font-size:clamp(2rem,6vw,4.3rem);line-height:1.02;letter-spacing:-.04em;max-width:17ch;margin:0}
small,.tag{color:#8ee1c5;text-transform:uppercase;font-size:.73rem;letter-spacing:.1em;font-weight:700}
p{color:#adbfdf;max-width:77ch}.grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(min(260px,100%),1fr));gap:12px}
article{padding:17px 19px;border-radius:14px;background:#16233a;border:1px solid #30476a}
h2,h3{margin:.2rem 0}h3{font-size:.97rem}.metric{display:block;margin:.3rem 0;font-size:1.66rem;letter-spacing:-.025em;font-weight:750}
article p{font-size:.92rem;margin:.4rem 0 0}aside{margin:24px 0;background:#203350;padding:14px 17px;border-left:4px solid #a3c3fc}
details{margin-top:16px;border:1px solid #30476a;border-radius:12px;padding:12px 16px}
summary{cursor:pointer;font-weight:650}li{color:#cbdbf4;font-size:.9rem;margin:3px 0}footer{margin-top:22px;color:#a5bddf}
</style>
<main><small>Pure Zig · Compatibility baseline · actual Chromium reference</small>
<h1>What matches. What doesn't. What comes next.</h1>
<p>No shared total mixes parser probes, upstream test slices and true rendered comparisons. Every count below has its own denominator.</p>
<aside><strong>Reference:</strong> Chrome for Testing '''+escape(target["browser"]["version"])+'''. No native runtime dependencies added.</aside>
<div class=grid>'''
    for title,value,note,tag in lanes:
        out+=f'<article><span class=tag>{escape(tag)}</span><span class=metric>{escape(value)}</span><h3>{escape(title)}</h3><p>{escape(note)}</p></article>'
    out+='</div><details><summary>See the original case-by-case changes</summary><ul>'
    for row in progress["cases"]:
        if row["change"]!="kept" or row["lane"]=="html":
            out+=f'<li>{escape(row["id"])} — {escape(row["feature"])} ({escape(row["change"])})</li>'
    out+='</ul></details><footer>Next: one unified attribute- and source-span-bearing document tree, broader CSS layout/paint, and browser APIs through actual paired page behavior. Scope and pinned sources are in SPEC_MATRIX.md.</footer></main></html>'
    (ROOT/"parity-v7.html").write_text(out,encoding="utf-8")

if __name__=="__main__":
    main()
