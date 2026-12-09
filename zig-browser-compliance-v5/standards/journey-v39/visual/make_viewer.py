"""Assemble an offline navigator for measured Chromium and native captures."""
import argparse
import base64
import json
from pathlib import Path

STATES=("open","visit","back","forward")
TEMPLATE=r'''<!doctype html><html lang=en><meta charset=utf-8><meta name=viewport content="width=device-width,initial-scale=1"><meta http-equiv=Content-Security-Policy content="default-src 'none'; img-src data:; style-src 'unsafe-inline'; script-src 'unsafe-inline'; base-uri 'none'; form-action 'none'"><title>Field Notes · Navigation proof</title>
<style>
:root{color-scheme:dark;background:#12231e;color:#f1ede2;font:16px/1.48 system-ui,sans-serif}*{box-sizing:border-box}body{max-width:1190px;margin:auto;padding:30px 20px}.kicker{color:#afd2bc;text-transform:uppercase;letter-spacing:.18em;font-weight:700;font-size:.75rem;margin:0}h1{margin:.18em 0 .1em;font-size:clamp(1.8rem,5vw,3rem);line-height:1.05}p{margin:.6em 0;color:#c6d6c9}.bar{display:flex;flex-wrap:wrap;gap:8px;margin:16px 0}button{border:1px solid #567064;border-radius:7px;padding:8px 13px;background:#224236;color:#f1ede2;font:inherit;cursor:pointer}button:focus-visible{outline:3px solid #f2c173;outline-offset:3px}button[aria-pressed=true]{background:#e9d9a7;color:#202e21;border-color:#e9d9a7;font-weight:650}.images{display:grid;grid-template-columns:1fr 1fr;gap:14px}.pane{margin:0;border-radius:10px;background:#223d32;padding:10px}.pane img{width:100%;height:auto;display:block}.pane figcaption{margin:0 0 8px;font-weight:600}.track{position:relative}.mark{position:absolute;border:2px dashed #f1c061;z-index:1;pointer-events:none;display:none}.showmarks .mark{display:block}.panel{border:1px solid #38574a;border-radius:8px;padding:12px;margin-top:14px;background:#192f27}.readout{font:14px/1.5 ui-monospace,monospace;white-space:pre-wrap;overflow-wrap:anywhere}.guide{font-size:.9rem}@media(max-width:730px){.images{grid-template-columns:1fr}.pane{max-width:660px}}
</style><main><p class=kicker>Offline evidence viewer / checkpoint 39</p><h1>One journey, two browser engines</h1><p>Inspect captures from paired real runs. This viewer replays saved evidence; it does not run either browser.</p>
<div class=bar role=group aria-label="Viewport width"><button data-width=452>452 px / wrapped</button><button data-width=704>704 px / one row</button><button id=overlay aria-pressed=false>Show hit rectangles</button></div>
<div class=bar role=group aria-label="Capture steps"><button data-step=0>1 / Open</button><button data-step=1>2 / Select card</button><button data-step=2>3 / Back</button><button data-step=3>4 / Forward</button></div>
<p id=status role=status></p><section class=images aria-label="Observed rendering frames"><figure class=pane><figcaption>Chromium · actual screenshot</figcaption><div class=track><img id=chromium alt="Pinned headless Chromium screenshot"><div id=chrome-marks></div></div></figure><figure class=pane><figcaption>Zig · rasterized native SVG</figcaption><div class=track><img id=native alt="Native SVG rasterization"><div id=native-marks></div></div></figure></section>
<section class=panel><strong>Observed HTTP requests</strong><p class=guide>Native Back and Forward restore committed frames without re-fetching. Chromium made the shown history reload requests in this run.</p><div id=requests class=readout></div></section></main>
<script type=application/json id=evidence>__DATA__</script>
<script>
const proof=JSON.parse(document.querySelector('#evidence').textContent);
let width='452',step=0,show=false;
const q=s=>document.querySelector(s);
function draw(){
 const run=proof[width],state=run.steps[step];
 q('#chromium').src=state.images.chromium; q('#native').src=state.images.native;
 q('#status').textContent=state.path+' · '+state.title+' · Native initial selection: '+run.activation;
 q('#requests').textContent=['Chromium  '+run.chrome_requests.join(' → '),'Zig       '+run.native_requests.join(' → '),'Rejected stale native commands: '+run.stale].join('\n');
 document.querySelectorAll('[data-step],[data-width]').forEach(b=>b.setAttribute('aria-pressed',b.dataset.step==step||b.dataset.width===width?'true':'false'));
 for(const id of ['#chrome-marks','#native-marks']){
   const host=q(id);host.replaceChildren();
   for(const r of state.link_rects){const mark=document.createElement('span');mark.className='mark';mark.title=r.name;
    Object.assign(mark.style,{left:100*r.x/width+'%',top:100*r.y/330+'%',width:100*r.width/width+'%',height:100*r.height/330+'%'});
    host.append(mark);}
 }
}
document.querySelectorAll('[data-step]').forEach(b=>b.onclick=()=>{step=Number(b.dataset.step);draw()});
document.querySelectorAll('[data-width]').forEach(b=>b.onclick=()=>{width=b.dataset.width;draw()});
q('#overlay').onclick=()=>{show=!show;q('#overlay').setAttribute('aria-pressed',show);document.body.classList.toggle('showmarks',show)};
draw();
</script></html>'''

def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("captures",type=Path)
    parser.add_argument("output",type=Path)
    a=parser.parse_args()
    folder=a.captures
    report=json.loads((folder/"linked-navigation.json").read_text())
    output={}
    for width,row in report["widths"].items():
        c,n=row["chromium"],row["native"]
        entry={"chrome_requests":[x[1] for x in c["requests"]],"native_requests":[x[1] for x in n["requests"]],
               "stale":n["stale_errors"],"activation":n["activation"]["mode"],"steps":[]}
        for stage,view in zip(STATES,c["states"],strict=True):
            links=[{"name":box["text"],**box["rect"]} for box in view["boxes"].values() if box["tag"]=="a"]
            images={engine:"data:image/png;base64,"+base64.b64encode((folder/f"{width}-{stage}-{engine}.png").read_bytes()).decode()
                    for engine in ("chromium","native")}
            entry["steps"].append({"path":view["path"],"title":view["title"],"link_rects":links,"images":images})
        output[width]=entry
    serialized=json.dumps(output,separators=(",",":"),ensure_ascii=True).replace("<","\\u003c")
    a.output.write_text(TEMPLATE.replace("__DATA__",serialized),encoding="utf-8")

if __name__=="__main__":
    main()
