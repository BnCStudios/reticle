#!/usr/bin/env python3
"""Paired first-frame site gate. Writes no pictures for rejected/flat frames."""
import argparse
from hashlib import sha256
from pathlib import Path
import json

from PIL import Image, ImageChops, ImageStat

PINNED = {
    "https://getbootstrap.com/docs/5.3/examples/dashboard/": {
        "navbar": (0,0,1280,48), "sidebar": (0,80,220,550), "heading": (220,48,1280,130),
        "table": (220,600,1280,800),
    },
    "https://www.mozilla.org/en-US/": {
        "navigation": (0,0,1280,95), "hero": (0,95,1280,560), "content": (0,560,1280,800),
    },
}
PINNED["https://tailwindcss.com/docs/installation/using-vite"] = {
    "navigation": (0, 0, 1280, 80), "sidebar": (0, 80, 315, 800),
    "article": (315, 80, 1000, 800),
}
VIEW = (1280, 800)
def digest(p):
    return sha256(p.read_bytes()).hexdigest()

def from_pinned(path, expected):
    assert digest(path) == expected, f"raster does not match replay receipt: {path.name}"
    with Image.open(path) as img:
        assert img.format == "PNG" and img.size == VIEW
        return img.convert("RGB")

def difference(native, reference):
    diff = ImageChops.difference(native, reference)
    stats = ImageStat.Stat(diff)
    extrema = native.getextrema()
    return {"difference_pixels":sum(1 for RGB in diff.getdata() if any(RGB)),
            "pixel_count": reference.width * reference.height,
            "mean_rgb_absolute_error":sum(stats.mean)/3,
            "nonflat_native":any(lo != hi for lo, hi in extrema)}

def main():
    a=argparse.ArgumentParser(description=__doc__)
    a.add_argument("--receipt",type=Path,required=True)
    a.add_argument("--frames",type=Path,required=True)
    a.add_argument("--out",type=Path,required=True)
    a.add_argument("--font-supplement",type=Path,help="Same archived page, with matching authenticated webfont routes on both engines")
    a.add_argument("--target", type=int, default=2, help="Minimum nonflat native frames for this run")
    args=a.parse_args()
    if not 1 <= args.target <= 10:
        a.error("--target must be between 1 and 10")
    rec=json.loads(args.receipt.read_bytes())
    assert rec["schema"]==1 and tuple(rec["reference_viewport"])==VIEW
    assert len(rec["results"])==len({r["url"] for r in rec["results"]})==10
    supplement=None
    if args.font_supplement:
        supplement=json.loads(args.font_supplement.read_bytes())
        assert supplement["schema"]==1 and supplement["url"] in PINNED
        assert supplement["renderer_sha256"]==rec["renderer_sha256"]
        assert supplement["chromium"]["sha256"]==rec["chromium_sha256"]
    results=[]
    for r in rec["results"]:
        linked=r["linked_replay"]
        n=linked.get("native",{})
        frames=args.frames
        font_enriched=False
        if supplement and r["url"]==supplement["url"]:
            assert r["main_html_sha256"]==supplement["resources"][r["url"]]
            assert set(linked["css_response_sha256"].values())=={sha for url,sha in supplement["resources"].items() if url!=r["url"]}
            rowfont=supplement["native"]
            font_enriched=True
            if rowfont["status"]=="rendered_nonblank" or n.get("status")!="rendered_nonblank":
                n=rowfont
                linked={**linked,"chromium":supplement["chromium"]}
                frames=args.font_supplement.parent
        row={"url":r["url"],"exact_linked_replay":bool(n),"font_enriched":font_enriched,
             "native":n.get("status",r["top_level_only"].get("status","not available")),
             "top_level_reason":r["top_level_only"].get("reason")}
        if "stock_font_sha256" in r:
            row["stock_font_sha256"]=r["stock_font_sha256"]
        if n.get("status")=="rendered_nonblank":
            from urllib.parse import urlsplit
            hostname=urlsplit(r["url"]).hostname
            npath=frames/("native-"+hostname+".png")
            cpath=frames/("chromium-"+hostname+".png")
            native=from_pinned(npath,n["png_sha256"])
            ref=from_pinned(cpath,linked["chromium"]["png_sha256"])
            row["comparison"]=difference(native,ref)
            assert row["comparison"]["nonflat_native"]
            row["regions"]={key:difference(native.crop(box),ref.crop(box))
                            for key,box in PINNED.get(r["url"],{}).items()}
        elif n.get("stderr"):
            row["linked_reason"]=n["stderr"].strip().splitlines()[-1]
        results.append(row)
    count=sum("comparison" in row for row in results)
    assert rec["nonblank_linked_frames"]<=count<=rec["nonblank_linked_frames"]+int(bool(supplement))
    summary={"input_receipt_sha256":digest(args.receipt),"font_receipt_sha256":digest(args.font_supplement) if supplement else None,"renderer_sha256":rec["renderer_sha256"],
             "viewport":list(VIEW),"profile":"Exact archive, scripts disabled; render count is not visual equivalence or scripting/interaction support.",
             "native_nonblank_count":count,"pinned_total":10,"target":args.target,"target_met":count>=args.target,
             "results":results}
    args.out.write_text(json.dumps(summary,indent=2)+"\n")
    print(f"{count}/10 nonblank native first frames; target met={count>=args.target}")

if __name__=="__main__":
    main()
