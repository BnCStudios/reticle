"""Exercise the interactive evidence viewer in pinned offline Chromium."""
import argparse
from hashlib import sha256
from pathlib import Path
from playwright.sync_api import sync_playwright

PIN="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("chromium",type=Path)
    p.add_argument("viewer",type=Path)
    a=p.parse_args()
    assert sha256(a.chromium.read_bytes()).hexdigest()==PIN
    with sync_playwright() as pw,pw.chromium.launch(executable_path=str(a.chromium.resolve()),chromium_sandbox=True) as b:
        for width in (412,1240):
            with b.new_context(offline=True,service_workers="block",viewport={"width":width,"height":790}) as ctx:
                requests=[]
                def stop(route):
                    requests.append(route.request.url);route.abort()
                ctx.route("http**://**/*",stop)
                page=ctx.new_page()
                errors=[];page.on("pageerror",lambda problem:errors.append(str(problem)))
                page.set_content(a.viewer.read_text())
                assert page.locator("#status").text_content().startswith("/trail-desk")
                for img in ("chromium","native"):
                    assert page.locator("#"+img).evaluate("e=>e.complete && e.naturalWidth===452")
                page.get_by_role("button",name="Show hit rectangles").click()
                assert page.locator("#native-marks .mark:visible").count()==3
                page.get_by_role("button",name="2 / Select card").click()
                assert page.locator("#status").text_content().startswith("/west-crossing")
                assert page.locator("#native-marks .mark:visible").count()==1
                page.get_by_role("button",name="3 / Back").click()
                assert page.locator("#status").text_content().startswith("/trail-desk")
                page.get_by_role("button",name="4 / Forward").click()
                assert page.locator("#status").text_content().startswith("/west-crossing")
                page.get_by_role("button",name="704 px / one row").click()
                assert page.locator("#status").text_content().startswith("/east-ridge")
                for img in ("chromium","native"):
                    assert page.locator("#"+img).evaluate("e=>e.complete && e.naturalWidth===704")
                assert page.evaluate("document.documentElement.scrollWidth===innerWidth")
                assert not errors and not requests,(errors,requests)
    print("Interactive controls, route labels, all embedded captures, responsive viewport and zero HTTP verified.")

if __name__=="__main__":
    main()
