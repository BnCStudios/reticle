"""Owned reference controls for the next Dashboard CSS blocker."""
import argparse
from hashlib import sha256
from pathlib import Path
import json
from playwright.sync_api import sync_playwright

PIN="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
FIXTURE='''<!doctype html><style>
header,[data-sample]{background:Canvas;color:CanvasText}
[data-bs-theme=dark]{color-scheme:dark}
[data-sample]{color-scheme:light dark}
</style><header data-bs-theme="dark"><button>Check</button></header>
<button id="outside">Outside</button><div data-sample>Preference</div>'''

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--chromium",type=lambda s:Path(s).resolve(),required=True)
    p.add_argument("--output",type=Path,required=True)
    a=p.parse_args()
    assert sha256(a.chromium.read_bytes()).hexdigest()==PIN
    rows=[]
    with sync_playwright() as pw:
        browser=pw.chromium.launch(executable_path=str(a.chromium),chromium_sandbox=True,
            args=["--disable-background-networking","--disable-sync","--host-resolver-rules=MAP * ~NOTFOUND"])
        for pref in ("light","dark"):
            page=browser.new_page(offline=True,java_script_enabled=False,color_scheme=pref)
            page.set_content(FIXTURE)
            result=page.evaluate("""() => {
                const read=s=>{const c=getComputedStyle(document.querySelector(s));return {scheme:c.colorScheme,
                                      background:c.backgroundColor,text:c.color};};
                return {dark_header:read("header"), nested_button:read("header button"),
                        outside_button:read("#outside"), negotiated:read("[data-sample]")};
            }""")
            page.close()
            assert result["dark_header"]["scheme"]==result["nested_button"]["scheme"]=="dark"
            assert result["outside_button"]["scheme"]=="normal"
            assert result["nested_button"]["background"]!=result["outside_button"]["background"]
            rows.append({"preference":pref,**result})
        browser.close()
    assert rows[0]["dark_header"]["background"]==rows[1]["dark_header"]["background"]
    assert rows[0]["negotiated"]["background"]!=rows[1]["negotiated"]["background"]
    a.output.parent.mkdir(parents=True,exist_ok=True)
    a.output.write_text(json.dumps({"scope":"Chromium-only next-step CSS Color Adjustment reference; not a native result or site render.",
        "chromium_sha256":PIN,"fixture_sha256":sha256(FIXTURE.encode()).hexdigest(),"cases":rows},indent=2)+"\n")
    print("Both preferences: authored dark header affects its unstyled nested button; light dark follows user preference.")

if __name__=="__main__":
    main()
