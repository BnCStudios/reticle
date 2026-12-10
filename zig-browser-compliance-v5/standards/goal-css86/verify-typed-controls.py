"""Run authored controls through native CLI and exact sandboxed Chromium.
These are holdouts, not WPT and never add official coverage."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
from playwright.sync_api import sync_playwright

CHROMIUM = "b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
FIXTURE = '<!doctype html><meta charset=utf-8><div id="container"><div id="target"></div></div>'
FIELDS = ("container", "container-type", "container-name", "font-stretch", "line-height", "initial-letter", "aspect-ratio")

def probe(binary, data):
    p = subprocess.run([str(binary.resolve())],input=data,capture_output=True,check=True,timeout=5)
    assert not p.stderr
    return json.loads(p.stdout)

def case(name, value, setup=(), lane="both", status="valid"):
    assert name in FIELDS
    return dict(name=name,value=value,lane=lane,status=status,
                setup=[{"selector":n,"property":p,"value":v} for n,p,v in setup])

def main():
    ap=argparse.ArgumentParser(description=__doc__)
    for arg in ("specified","computed","chromium","output"):
        ap.add_argument("--"+arg,required=True,type=Path)
    a=ap.parse_args()
    assert hashlib.sha256(a.chromium.read_bytes()).hexdigest()==CHROMIUM
    context=(("#container","container-type","inline-size"),("#container","width","100px"),("#container","font-size","40px"))
    line_context=(("#container","font-size","40px"),("#target","font-size","20px"))
    rows=[
        case("container","Café Side Side / scroll-state size anchored"),
        case("container","Foo/**/Bar/inline-size"),
        case("container","foo\\/bar/scroll-state"),
        case("container","Foo / normal"),
        case("container","inherit",(("#container","container","Höst / size anchored"),)),
        case("container","revert",(("#container","container","Höst / size anchored"),)),
        case("container-name","\\!Menu Case Case"),
        case("container-name","AND",lane="specified",status="invalid"),
        case("container-name","none foo",lane="specified",status="invalid"),
        case("container-type","anchored inline-size scroll-state"),
        case("container-type","normal scroll-state",lane="specified",status="invalid"),
        case("container-type","size inline-size",lane="specified",status="invalid"),
        case("initial-letter","drop 2.35"),
        case("initial-letter","raise 5.6"),
        case("aspect-ratio","16 / 9 auto"),
        case("aspect-ratio","0 auto"),
        case("font-stretch","extra-condensed"),
        case("font-stretch","semi-expanded"),
        case("font-stretch","234.5%"),
        case("font-stretch","calc(50% - 52%)"),
        case("font-stretch","calc(100% + (sign(2cqw - 10px) * 5%))",context),
        case("font-stretch","inherit",(("#container","font-stretch","expanded"),)),
        case("font-stretch","-2%",lane="specified",status="invalid"),
        case("font-stretch","3px",lane="specified",status="invalid"),
        *[case("line-height",v,context,lane="computed") for v in (
            "normal","0","1.5","1.2em","0.125rem","0.5%","137.5%","12.9%",
            "calc(0.5%)","calc(137.5% + 0px)","calc(137.5% + 0.1em)",
            "calc(137.5% + (sign(2cqw - 10px) * 1%))",
            "calc(137.5% + (sign(2cqw - 10px) * 1px))","min(137.5%, 200%)",
            "calc(0.25 + 1.25)","calc(10px - 1em)")],
        *[case("line-height","inherit",line_context+(("#container","line-height",v),),lane="computed")
          for v in ("1.5","150%","calc(100% + 5px)","normal","137.5%")],
    ]
    with sync_playwright() as pw:
        browser=pw.chromium.launch(executable_path=str(a.chromium),headless=True,chromium_sandbox=True,args=[
            "--disable-background-networking","--disable-sync","--no-first-run","--no-default-browser-check",
            "--host-resolver-rules=MAP * ~NOTFOUND"])
        with browser.new_context(service_workers="block") as ctx:
            ctx.route("**/*", lambda route: route.abort())
            page=ctx.new_page()
            for row in rows:
                page.set_content(FIXTURE)
                chrome=page.evaluate("""r => {
                  for (const d of r.setup) document.querySelector(d.selector).style.setProperty(d.property, d.value);
                  const t = document.getElementById("target");
                  t.style.setProperty(r.name, r.value);
                  return {supported:CSS.supports(r.name,r.value),specified:t.style.getPropertyValue(r.name),
                          computed:getComputedStyle(t).getPropertyValue(r.name)};
                }""",row)
                name,value=row["name"],row["value"]
                row["chromium"]=chrome
                assert chrome["supported"]==(row["status"]=="valid"),row
                native_context=dict(target_parent="container",target_ancestry=["container"],setup=row["setup"])
                if row["lane"] in ("specified","both"):
                    specified=probe(a.specified,(name+"\0"+value).encode())
                    row["native_specified"]=specified
                    assert specified["serialized"]==chrome["specified"] and specified["status"]==row["status"],row
                if row["lane"] in ("computed","both"):
                    computed=probe(a.computed,(name+"\0"+value+"\0").encode()+json.dumps(native_context).encode())
                    row["native_computed"]=computed
                    assert computed["status"]=="valid" and computed["supported"] and computed["computed_property_exposed"],row
                    assert computed["computed"]==computed["computed_roundtrip"]==chrome["computed"],row
        browser.close()
    out=dict(scope="authored Chromium CSSOM controls, no official credit",chromium_sha256=CHROMIUM,rows=rows)
    a.output.write_text(json.dumps(out,sort_keys=True,indent=2)+"\n")
    print(f"{len(rows)} authored controls matched pinned Chromium")

if __name__=="__main__":
    main()
