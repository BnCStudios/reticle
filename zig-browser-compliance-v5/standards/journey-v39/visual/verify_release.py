"""Verify paired navigation receipts, captures, request timelines and guards."""
import argparse
from hashlib import sha256
import json
from pathlib import Path

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("report",type=Path)
    p.add_argument("binary",type=Path)
    a=p.parse_args()
    folder=a.report
    evidence=json.loads((folder/"linked-navigation.json").read_text())
    pin=sha256(a.binary.read_bytes()).hexdigest()
    assert evidence["native_sha256"]==pin
    for route,digest in evidence["resources"].items():
        ext="" if route.endswith(".css") else ".html"
        assert sha256((folder/(route.lstrip("/")+ext)).read_bytes()).hexdigest()==digest
    assert set(evidence["widths"])=={"452","704"}
    paint_count=hit_count=stale_count=0
    for width,pick in (("452","/west-crossing"),("704","/east-ridge")):
        r=evidence["widths"][width]
        chrome,native=r["chromium"],r["native"]
        trace=native["transcript"]
        assert chrome["back_exact_raster"] and chrome["forward_exact_raster"]
        assert native["restored_exact_svg"] and native["forward_exact_svg"] and native["restored_exact_receipt"]
        assert [x["path"] for x in chrome["states"]]==["/trail-desk",pick,"/trail-desk",pick]
        assert native["requests"]==[["GET","/trail-desk"],["GET","/trail-desk.css"],["GET",pick],["GET",pick+".css"]]
        assert [x["revision"] for x in trace if "error" not in x]==[1,2,2,3,3,4,5]
        stale_count+=sum(x.get("error")=="StaleRevision" for x in trace)
        hits=chrome["states"][0]["boxes"]
        assert len({hits[k]["rect"]["y"] for k in ("west","east","north")})==(2 if width=="452" else 1)
        if width=="452":
            assert native["activation"]["mode"]=="pointer"
            assert native["activation"]["gap_no_io"] and not chrome["gap_click"]["navigation"]
            assert native["activation"]["gap_reply"]["error"]=="NoNavigationHit"
            for key in ("x","y"):
                assert native["activation"][key]==chrome["activation"][key]
        else:
            assert native["activation"]["mode"]=="semantic"
        for compare,s in zip(r["comparisons"],chrome["states"],strict=True):
            assert compare["document_receipt"]["document_sha256"]==evidence["resources"][s["path"]]
            assert all(x["native_geometry_match"] and x["rgb"]==x["native_rgb"] for x in compare["checked_paint"].values())
            paint_count+=len(compare["checked_paint"])
            hit_count+=compare["matching_link_hits"]
        for engine,extension in (("chromium","png"),("native","png"),("native","svg")):
            def raw(state):return (folder/f"{width}-{state}-{engine}.{extension}").read_bytes()
            assert raw("open")==raw("back")
            assert raw("visit")==raw("forward")
            assert raw("open")!=raw("visit")
    assert (paint_count,hit_count,stale_count)==(32,16,5),(paint_count,hit_count,stale_count)
    print(f"{paint_count} selected paint checks, {hit_count} linked hit checks, {stale_count} atomic stale guards at {pin}")

if __name__=="__main__":
    main()
