"""Make a portable HTML evidence dashboard from the validated 500-case JSON."""
import argparse
from collections import Counter
from html import escape
import json
from pathlib import Path
from run import LANES, STATUSES, summarize, validate

LABELS = {
    "js_reference":"Independent JavaScript runtime",
    "css_reference":"Independent CSS selector reference",
    "browser_reference":"Independent full browser",
    "zig_contract":"Native Zig contract",
    "zig_integration":"Native page integration",
    None:"No evidence",
}
PRETTY={"pass":"Passed","fail":"Failed","gap":"Known gap","unsupported":"Unsupported","not_run":"Not run"}

def render(doc):
    if doc.get("schema") != 1 or doc.get("suite") != "zig-browser-compliance-500":
        raise ValueError("Unexpected evidence schema")
    rows = doc["cases"]
    if len(rows) != 500 or len({r["id"] for r in rows}) != 500:
        raise ValueError("Expected exactly 500 unique cases")
    totals=summarize(rows)
    if totals != doc["summary"]:
        raise ValueError("Report count does not match the case evidence")
    for lane in LANES:
        lane_rows=[r for r in rows if r["track"]==lane.name]
        substitute=[dict(r,evidence=r["evidence"] or sorted(lane.evidence)[0]) for r in lane_rows
                    if r["evidence"] is not None or r["status"]=="not_run"]
        validate(lane,substitute)
    items=[]
    for state, n in totals["status"].items():
        items.append(f'<div class="metric {state}"><b>{n}</b><span>{PRETTY[state]}</span></div>')
    tracks=[]
    for lane in LANES:
        cases = [r for r in rows if r["track"]==lane.name]
        counts=Counter(r["status"] for r in cases)
        body=[]
        for r in sorted(cases,key=lambda x:(x["status"]=="pass",x["id"])):
            state=r["status"]
            body.append(f'<tr><th scope="row">{escape(r["id"])}</th><td>{escape(r["feature"])}</td>'
                        f'<td><span class="badge {state}">{PRETTY[state]}</span></td>'
                        f'<td>{escape(LABELS[r["evidence"]])}</td><td>{escape(r["detail"])}</td></tr>')
        bars=''.join(f'<i class="{s}" style="width:{counts[s]}%" aria-hidden="true"></i>' for s in STATUSES)
        stats=', '.join(f'{counts[s]} {PRETTY[s].lower()}' for s in STATUSES if counts[s])
        tracks.append(f'<details><summary><b>{escape(lane.name)}</b><span>{escape(stats)}</span><div class="bar">{bars}</div></summary>'
                      f'<div class="table"><table><thead><tr><th>Case</th><th>Feature</th><th>Result</th><th>Evidence</th><th>Details</th>'
                      f'</tr></thead><tbody>{"".join(body)}</tbody></table></div></details>')
    return """<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width">
<title>Zig Browser Compliance · 500 Cases</title>
<style>
*{box-sizing:border-box}body{margin:0;background:#101625;color:#ebf3ff;font:16px/1.58 system-ui}
main{max-width:1080px;margin:auto;padding:clamp(20px,5vw,58px)}header{border-bottom:1px solid #34415a;padding-bottom:20px}
h1{font-size:clamp(2rem,7vw,4rem);max-width:16ch;margin:0;line-height:1.06;letter-spacing:-.04em}
.eyebrow{font-size:.76rem;letter-spacing:.14em;text-transform:uppercase;color:#a9f0d7;font-weight:800}
p{color:#b5c4dd}.cards{display:grid;grid-template-columns:repeat(auto-fit,minmax(116px,1fr));gap:8px;margin:22px 0}
.metric{border:1px solid #354561;border-radius:13px;background:#182439;padding:14px;display:grid}.metric b{font-size:1.65rem;line-height:1.1}
.pass{--tag:#81e6b9}.fail{--tag:#ff9dad}.gap{--tag:#ffce83}.unsupported{--tag:#b5abff}.not_run{--tag:#bac5d7}
.metric span,.badge{color:var(--tag)}aside{background:#202e48;border-left:4px solid #92b9fc;border-radius:7px;padding:15px;margin:0 0 20px}
details{background:#172236;border:1px solid #34415a;border-radius:12px;margin:10px 0;overflow:hidden}summary{cursor:pointer;padding:14px 17px;color:#edf4ff}
summary span{float:right;color:#b5c4dd;font-size:.86rem}.bar{clear:both;margin-top:10px;background:#2e3b53;display:flex;height:4px}
.bar i{background:var(--tag)}.table{overflow:auto;padding:0 12px 12px}table{width:100%;border-collapse:collapse;min-width:680px;font-size:.86rem}
th,td{text-align:left;padding:8px;border-bottom:1px solid #35425d;vertical-align:top}td:first-child,th[scope=row]{font-family:ui-monospace,monospace;white-space:nowrap}
td:last-child{min-width:180px;max-width:430px;overflow-wrap:anywhere}.badge{border:1px solid var(--tag);border-radius:14px;padding:1px 8px;white-space:nowrap}
footer{margin-top:27px;color:#adbfdd;font-size:.9rem} @media(max-width:540px){summary span{float:none;display:block}}
</style>
<main><header><p class="eyebrow">Zig browser · evidence report</p><h1>500 cases, five test lanes.</h1>
<p>Syntax, cascade, resource limits, and actual page revisions are measured separately. Counts are cases, not assertions or feature-compliance percentages.</p></header>
<div class="cards">"""+"".join(items)+f"""</div>
<aside><strong>Independent full-browser CSS cases executed: {totals["browser_reference"]}.</strong> A native fixture, Node result, or selector projection is not browser rendering evidence.</aside>
<h2>Inspect the results</h2>"""+''.join(tracks)+"""<footer>Original development suite only. This page makes no network calls and runs no scripts. Re-run with the included runner; a strict browser gate separately requires paired full-browser evidence.</footer></main></html>"""

if __name__=="__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("input",type=Path)
    parser.add_argument("output",type=Path)
    a=parser.parse_args()
    a.output.write_text(render(json.loads(a.input.read_bytes())),encoding="utf-8")
