"""Chromium-only reference; no upstream code executes, and no live requests leave the browser."""
import argparse
from hashlib import sha256
from io import BytesIO
import json
from pathlib import Path

from PIL import Image
from playwright.sync_api import sync_playwright

PIN="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
ORIGIN="https://getbootstrap.com"
DASH="/docs/5.3/examples/dashboard/"
ROUTES={
    DASH:("new-dashboard.html","text/html","d0f3d7e204a3a539d5308a241d258c07d57b0ed289256682719683dd51de8e6c"),
    "/docs/5.3/dist/css/bootstrap.min.css":("bootstrap.min.css","text/css","9caac977a0af0c2229abd397eee3345899c4020da2a1a0b711c1cc543fe3719d"),
    DASH+"dashboard.css":("dashboard.css","text/css","36c0b73e2cfabeaac6816001cdeb3f1b1c6af4351e3d5092b8d8240027a99b1d"),
}

CSS_URL = ORIGIN + "/docs/5.3/dist/css/bootstrap.min.css"
OWNED = "https://owned.test/scroll"
FONT_SELECTORS = {
    "brand": ".navbar-brand", "heading": "main h1", "section": "main h2",
    "share": "main .btn-group button", "week": "main .dropdown-toggle",
    "table_head": "main th:nth-child(2)", "table_body": "main td:nth-child(2)",
    "sidebar_label": ".sidebar-heading span",
}
SNAPSHOT = """fontSelectors => {
  const rect = r => [r.x, r.y, r.width, r.height];
  const roots = [document.documentElement, document.body];
  const fonts = Object.fromEntries(Object.entries(fontSelectors).flatMap(([key, selector]) => {
      const el = document.querySelector(selector);
      if (!el || !el.getClientRects().length) return [];
      const s = getComputedStyle(el), ranges = [];
      for (const n of el.childNodes) {
        if (n.nodeType !== Node.TEXT_NODE || !n.textContent.trim()) continue;
        const range = document.createRange();
        range.selectNodeContents(n);
        for (const q of range.getClientRects()) if (q.width && q.height) ranges.push(rect(q));
      }
      return [[key, {fontFamily:s.fontFamily, fontSize:s.fontSize, fontWeight:s.fontWeight,
                     lineHeight:s.lineHeight, box:rect(el.getBoundingClientRect()), ranges}]];
  }));
  return {offsets:[scrollX, scrollY, visualViewport.offsetLeft, visualViewport.offsetTop],
          scrollSizes:roots.map(el => [el.scrollWidth, el.scrollHeight]),
          hasFragment:!!location.hash, reducedMotion:matchMedia('(prefers-reduced-motion: reduce)').matches,
          snapTypes:roots.map(el => getComputedStyle(el).scrollSnapType),
          scrollBehavior:getComputedStyle(roots[0]).scrollBehavior,
          visibleControlGeometry:[...document.querySelectorAll('a[href],button,input,select,textarea,[tabindex]')]
            .map((el,index) => ({index, tag:el.localName, rects:[...el.getClientRects()].map(rect)}))
            .filter(row => row.rects.some(([x,y,w,h]) => w>0 && h>0 && x<innerWidth && y<innerHeight && x+w>0 && y+h>0)),
          fonts};
}"""
MODIFY = """({address, replace}) => {
  const styleSheet = [...document.styleSheets].find(s => s.href === address);
  if (!styleSheet) throw new Error('primary CSS did not load');
  const rules = [...styleSheet.cssRules].flatMap(rule => rule instanceof CSSMediaRule &&
    rule.conditionText === '(prefers-reduced-motion: no-preference)' ? [...rule.cssRules] : []);
  const targets = rules.filter(rule => rule.selectorText === ':root' &&
    rule.style.getPropertyValue('scroll-behavior') === 'smooth');
  if (targets.length !== 1 || targets[0].style.length !== 1) throw new Error('scroll declaration not unique');
  if (replace) targets[0].style.setProperty('scroll-behavior','auto');
}"""


def digest(data):
    return sha256(data).hexdigest()


def new_context(browser, width, scripts=False):
    return browser.new_context(offline=True, java_script_enabled=scripts, color_scheme="light",
        reduced_motion="no-preference", device_scale_factor=1, service_workers="block",
        viewport={"width": width, "height": 800})


def dashboard(browser, routes, width, replace):
    with new_context(browser, width) as ctx:
        hits = []
        def route(r):
            value = routes.get(r.request.url)
            if value is None:
                r.abort()
                return
            hits.append(r.request.url)
            r.fulfill(status=200, body=value[0], content_type=value[1]+"; charset=utf-8")
        ctx.route("**/*", route)
        page = ctx.new_page()
        assert page.goto(ORIGIN+DASH, timeout=8000).ok and set(hits) == set(routes)
        page.evaluate(MODIFY, dict(address=CSS_URL, replace=replace))
        info = page.evaluate(SNAPSHOT, FONT_SELECTORS)
        shot = Image.open(BytesIO(page.screenshot(timeout=8000))).convert("RGB")
        info["pixels_rgb_sha256"] = digest(shot.tobytes())
        assert info["offsets"] == [0, 0, 0, 0]
        assert not info["hasFragment"] and not info["reducedMotion"]
        assert info["snapTypes"] == ["none", "none"]
        assert info["scrollBehavior"] == ("auto" if replace else "smooth")
        assert info["visibleControlGeometry"]
        cdp = ctx.new_cdp_session(page)
        cdp.send("DOM.enable")
        cdp.send("CSS.enable")
        root = cdp.send("DOM.getDocument", {"depth": 0})["root"]["nodeId"]
        for key, row in info["fonts"].items():
            node = cdp.send("DOM.querySelector", {"nodeId": root, "selector": FONT_SELECTORS[key]})["nodeId"]
            fonts = cdp.send("CSS.getPlatformFontsForNode", {"nodeId": node})["fonts"]
            assert fonts and row["ranges"], (width, key, row, fonts)
            row["platformFonts"] = fonts
        return info


def owned_fragment(browser, root_value, body_value):
    with new_context(browser, 900, scripts=True) as ctx:
        body = ("<!doctype html><meta charset=utf-8><style>html{scroll-behavior:"+root_value+
                "}body{scroll-behavior:"+body_value+
                ";margin:0}.spacer{height:2400px}#target{height:80px}</style><a href=#target>Go</a>"
                "<div class=spacer></div><div id=target>Target</div><div class=spacer></div>")
        def route(r):
            if r.request.url == OWNED:
                r.fulfill(status=200, body=body, content_type="text/html; charset=utf-8")
            else:
                r.abort()
        ctx.route("**/*", route)
        page = ctx.new_page()
        assert page.goto(OWNED, timeout=8000).ok
        target = page.evaluate("document.querySelector('#target').getBoundingClientRect().top")
        # Initiate a real same-document fragment navigation in the harness, with no fixture JS.
        values = page.evaluate("""() => new Promise(resolve => {
          const offsets = [scrollY];
          document.querySelector('a').click();
          const sample = () => {
            offsets.push(scrollY);
            if (offsets.length < 70) requestAnimationFrame(sample); else resolve(offsets);
          };
          requestAnimationFrame(sample);
          setTimeout(() => resolve(offsets), 3000);
        })""")
        assert page.url == OWNED + "#target"
        assert values[0] == 0 and values[-1] == target
        intermediate = sorted({y for y in values if 0 < y < target})
        assert bool(intermediate) == (root_value == "smooth"), (root_value, body_value, values)
        return dict(root=root_value, body=body_value, target=target, samples=values, intermediate=intermediate)


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--chromium", type=Path, required=True)
    p.add_argument("--captures", type=Path, required=True)
    p.add_argument("--output", type=Path, required=True)
    a = p.parse_args()
    assert digest(a.chromium.read_bytes()) == PIN
    routes = {}
    capture_shas = {}
    for path, (file, content_type, want) in ROUTES.items():
        raw = (a.captures / file).read_bytes()
        assert digest(raw) == want, file
        routes[ORIGIN+path] = (raw, content_type)
        capture_shas[file] = want
    data = dict(chromium_sha256=PIN, immutable_capture_sha256=capture_shas, dashboard=[], owned_fragment=[])
    with sync_playwright() as pw:
        browser = pw.chromium.launch(executable_path=str(a.chromium.resolve()), chromium_sandbox=True)
        data["chromium_version"] = browser.version
        for width in (767, 768, 1280):
            exact = dashboard(browser, routes, width, False)
            toggled = dashboard(browser, routes, width, True)
            assert {k:v for k,v in exact.items() if k!="scrollBehavior"} == {
                k:v for k,v in toggled.items() if k!="scrollBehavior"}, width
            data["dashboard"].append(dict(width=width, height=800, exact=exact, toggled=toggled))
        for root_value, body_value in (("smooth", "auto"), ("auto", "auto"), ("auto", "smooth")):
            data["owned_fragment"].append(owned_fragment(browser, root_value, body_value))
        browser.close()
    a.output.write_text(json.dumps(data, indent=2, sort_keys=True)+"\n")
    print("Chromium only: 3 unchanged first frames, 3 distinct fragment controls; no native CSS passes claimed")


if __name__ == "__main__":
    main()
