"""Emit an offline visual proof from three actual network-driven snapshots."""
import json
from html import escape
from pathlib import Path
import sys
from loopback import exchange

def main():
    out = Path(sys.argv[1])
    fixture = Path(__file__).resolve().parents[2] / "zig-browser-js-dom-v4/fixtures/confirm.html"
    document = fixture.read_bytes()
    cases = [
        ("Before activation", ("--scripted",)),
        ("After Confirm shift", ("--activate", "1", "confirm")),
        ("After Finish check-in", ("--activate", "1", "confirm", "--activate", "2", "finish")),
    ]
    stages = []
    for title, args in cases:
        code, data, err = exchange(document, args=args)
        assert (code, err) == (0, b""), err
        frame = json.loads(data)
        generation = frame["generation"]
        picture = frame.pop("svg")
        stages.append((title, picture, frame))
        (out / f"scripted-{generation}.svg").write_text(picture, encoding="utf-8")
        (out / f"scripted-{generation}.json").write_text(json.dumps(frame, indent=2) + "\n", encoding="utf-8")
    markup = '''<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width">
<title>Zig browser: one page, three revisions</title>
<style>
:root{color-scheme:dark;background:#0f1625;color:#e9f2ff;font:16px/1.55 system-ui}
body{margin:0 auto;padding:28px;max-width:1500px}h1{line-height:1.12;font-size:clamp(2rem,4vw,3.8rem);margin:0}
.eyebrow{color:#88e8c4;letter-spacing:.12em;font-size:.75rem;font-weight:700}
.sub{color:#abbed8;max-width:68ch;margin-bottom:28px}
main{display:grid;gap:14px;grid-template-columns:repeat(auto-fit,minmax(min(330px,100%),1fr))}
article{background:#162337;border:1px solid #2b405e;border-radius:16px;overflow:hidden}
header,pre{padding:12px 16px;margin:0}h2{font-size:1.03rem;margin:.2rem 0}
label{font-size:.7rem;letter-spacing:.12em;color:#88e8c4;text-transform:uppercase}
img{width:100%;height:auto;display:block;background:#f5f7fa}
pre{color:#d5e4ff;font-size:12px;white-space:pre-wrap;min-height:6rem}
footer{margin-top:20px;color:#a3b8d1;font-size:.9rem}
</style>
<body><p class="eyebrow">NATIVE ZIG · LOOPBACK FIXTURE · ACTUAL BURIN SVG</p>
<h1>One page, three committed revisions.</h1>
<p class="sub">A real local HTML response, CSS layout, and a Zig-implemented JavaScript subset change one shared frame. The matching action map sits under each rendered revision.</p><main>'''
    # Data URLs keep the proof self-contained and isolate each SVG's reusable IDs.
    from base64 import b64encode
    for title, picture, frame in stages:
        gen = frame["generation"]
        encoded = b64encode(picture.encode()).decode()
        actions = "\n".join(f"{a['key']}  ·  {a['name']}\n{a['rect']}" for a in frame["actions"])
        markup += f'<article><header><label>Revision {gen}</label><h2>{escape(title)}</h2></header><img alt="{escape(title, quote=True)}" src="data:image/svg+xml;base64,{encoded}"><pre>{escape(actions)}</pre></article>'
    markup += "</main><footer>Saved snapshots, not an interactive browser. All three states came from the native loopback CLI. No external requests or scripts are made by this proof.</footer></body></html>"
    (out / "scripted-proof.html").write_text(markup, encoding="utf-8")

if __name__ == "__main__":
    main()
