"""Drive the generated evidence page at desktop and mobile sizes, offline."""
import argparse
from pathlib import Path
from playwright.sync_api import expect, sync_playwright

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--chromium", type=Path, required=True)
    p.add_argument("--viewer", type=Path, required=True)
    p.add_argument("--screenshot-directory", type=Path)
    a=p.parse_args()
    with sync_playwright() as pw:
        browser=pw.chromium.launch(executable_path=str(a.chromium.resolve(strict=True)),chromium_sandbox=True)
        for w,h,tag in [(1440,1050,"desktop"),(412,915,"mobile")]:
            with browser.new_context(viewport={"width":w,"height":h},offline=True,service_workers="block") as ctx:
                external=[]
                ctx.on("request", lambda req: external.append(req.url)
                       if req.url.startswith(("http://","https://")) else None)
                page=ctx.new_page()
                errors=[]
                page.on("pageerror",lambda e: errors.append(str(e)))
                page.goto(a.viewer.resolve(strict=True).as_uri())
                assert page.locator("#stage").inner_text()=="Disclosure"
                page.locator("#marks button").nth(0).click()
                assert page.locator("#stage").inner_text()=="Ready"
                page.locator("#scrub").fill("3")
                assert page.locator("#stage").inner_text()=="Disclosure"
                assert page.locator(".box").count()==4
                page.locator("#items button").nth(1).click()
                assert page.locator("#items button[aria-pressed=true]").inner_text().startswith("2 Reset")
                assert page.locator("#zig .box.on").count()==1 and page.locator("#chrome .box.on").count()==1
                assert page.locator("#zig > img").evaluate("(i)=>i.complete&&i.naturalWidth>0")
                page.locator("#svg").check()
                assert page.locator("#zig > img").get_attribute("src").startswith("data:image/svg+xml")
                page.locator("#zig > img").evaluate("(i)=>i.decode()")
                if a.screenshot_directory:
                    page.screenshot(path=str(a.screenshot_directory/f"visible-{tag}.png"),full_page=True)
                page.locator("#static").click()
                assert page.locator("#stage").inner_text()=="Field Notes"
                assert page.locator("#timeline").is_hidden() and page.locator(".box").count()==2
                page.locator("#show").uncheck()
                assert page.locator(".box").count()==0
                page.locator("#story").click()
                page.locator("#next").click()
                assert page.locator("#stage").inner_text()=="Confirmed"
                page.locator("#toggle").click()
                expect(page.locator("#stage")).to_have_text("Cancelled",timeout=3000)
                page.locator("#toggle").click()
                assert page.evaluate("document.documentElement.scrollWidth === innerWidth")
                assert not (errors or external),(errors,external)
        browser.close()
    print("Desktop and mobile: playback, scrub, next, static tab, outline toggle, synchronized selection, original SVG decode; no page errors or HTTP(S) requests.")

if __name__=="__main__":
    main()
