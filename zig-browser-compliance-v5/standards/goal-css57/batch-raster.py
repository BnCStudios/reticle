"""Compare same Inkscape pixels while amortizing startup in test-only local batches."""
from __future__ import annotations
import json,os,re,subprocess
from concurrent.futures import ThreadPoolExecutor
from functools import lru_cache
from pathlib import Path
from tempfile import TemporaryDirectory
import xml.etree.ElementTree as ET

def capture_svg(wpt,exe,raw,flags):
    p=subprocess.run([str(exe),"snapshot","--viewport",str(wpt.WIDTH),str(wpt.HEIGHT),*flags],input=raw,capture_output=True,timeout=8)
    if p.returncode:
        tag=re.search(r"zig-styled-browser:\s+([A-Za-z0-9_]+)",p.stderr.decode(errors="replace"))
        return {"status":"unsupported" if p.returncode==1 and tag and not p.stdout else "error","stage":"zig_snapshot","error":tag[1] if tag else "unknown","exit":p.returncode}
    svg=json.loads(p.stdout)["svg"]
    if len(svg)>4_000_000 or re.search(r"<!|url\(\s*[\"']?[^#]",svg,re.I):raise ValueError("rejected_native_svg")
    root=ET.fromstring(svg)
    allowed={"svg","rect","defs","g","clipPath","path","use","linearGradient","radialGradient","stop","line","text","filter","feGaussianBlur","mask","pattern","polygon"}
    if root.tag!=wpt.NS+"svg" or root.attrib.get("viewBox")!=f"0 0 {wpt.WIDTH} {wpt.HEIGHT}":raise ValueError("invalid_native_svg")
    for element in root.iter():
        if not element.tag.startswith(wpt.NS) or element.tag[len(wpt.NS):] not in allowed:raise ValueError("unsafe_native_svg_tag")
        for attr,val in element.attrib.items():
            key=attr.rsplit("}",1)[-1].lower()
            if key.startswith("on") or key in {"base","style"} or (key=="href" and not val.startswith("#")):raise ValueError("unsafe_native_svg_attr")
    return svg

def native_batch(wpt,rasterizer,env_path,inputs):
    inputs=list(inputs);res=[None]*len(inputs)
    with TemporaryDirectory(prefix="v56-raster-batch-",dir="/tmp") as t:
        temp=Path(t);commands=[];images={}
        for i,svg in enumerate(inputs):
            if isinstance(svg,dict):res[i]=svg;continue
            path=temp/f"e{i}.svg";pic=temp/f"e{i}.png"
            path.write_text(svg,encoding="utf-8");images[i]=pic
            commands.append(f"file-open:{path};export-area-page;export-type:png;export-filename:{pic};export-width:{wpt.WIDTH};export-height:{wpt.HEIGHT};export-do;file-close")
        if commands:
            env={**os.environ,"XDG_CONFIG_HOME":str(env_path/"config"),"XDG_CACHE_HOME":str(env_path/"cache")}
            p=subprocess.run([str(rasterizer),"--shell"],input="\n".join(commands+["quit",""]),capture_output=True,encoding="utf-8",env=env,check=True,timeout=max(40,len(commands)*3))
            for i,pic in images.items():
                if not pic.is_file():raise ValueError("batch_raster_failed")
                res[i]=wpt.pixels(pic)
    return res
