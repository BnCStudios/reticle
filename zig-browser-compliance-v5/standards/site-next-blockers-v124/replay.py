"""Exclusive localhost, offline pinned Dashboard and Chromium wheel witnesses."""
from pathlib import Path
import argparse, hashlib, importlib.util, json, subprocess, time
from urllib.parse import urlsplit
from playwright.sync_api import sync_playwright

def sha(data): return hashlib.sha256(data).hexdigest()
ORIGIN = "https://getbootstrap.com"
DOC = "/docs/5.3/examples/dashboard/"
PINS = {
    DOC: ("new-dashboard.html", "text/html", "d0f3d7e204a3a539d5308a241d258c07d57b0ed289256682719683dd51de8e6c"),
    "/docs/5.3/dist/css/bootstrap.min.css": ("bootstrap.min.css", "text/css", "9caac977a0af0c2229abd397eee3345899c4020da2a1a0b711c1cc543fe3719d"),
    DOC+"dashboard.css": ("dashboard.css", "text/css", "36c0b73e2cfabeaac6816001cdeb3f1b1c6af4351e3d5092b8d8240027a99b1d"),
}
CHROME = "b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
def pixel_hash(path):
    from PIL import Image
    with Image.open(path) as image:
        assert image.size == (1280, 480)
        return sha(image.convert("RGB").tobytes())

def main():
    p = argparse.ArgumentParser()
    for k in ("archive", "chromium", "baseline", "candidate", "out", "pair"):
        p.add_argument("--"+k, type=Path, required=True)
    a = p.parse_args()
    a.out.resolve().mkdir(parents=True, exist_ok=True)
    spec = importlib.util.spec_from_file_location("pair", a.pair)
    pair = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(pair)
    assets = {route: (a.archive / row[0]).read_bytes() for route, row in PINS.items()}
    assert all(sha(b) == PINS[k][2] for k,b in assets.items())
    assert sha(a.chromium.read_bytes()) == CHROME
    flags = ["--certify-static", "--fixed-first-frame", "--standards-body-flow", "--viewport", "1280", "480",
             "--document-path", DOC, "--capture-origin", ORIGIN,
             "--font-regular", "/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf",
             "--font-bold", "/usr/share/fonts/truetype/noto/NotoSans-Bold.ttf"]
    for asset in assets:
        if asset != DOC: flags.extend(("--capture-sheet", asset))
    records = []
    requests = []
    with sync_playwright() as pw:
        browser = pw.chromium.launch(executable_path=str(a.chromium.resolve()), chromium_sandbox=True,
            args=["--disable-background-networking", "--host-resolver-rules=MAP * ~NOTFOUND"])
        ctx = browser.new_context(viewport={"width":1280, "height":480}, device_scale_factor=1,
            offline=True, java_script_enabled=False, service_workers="block", color_scheme="light")
        def fulfill(r):
            path = r.request.url[len(ORIGIN):] if r.request.url.startswith(ORIGIN+"/") else None
            if r.request.method == "GET" and path in assets:
                requests.append(path)
                r.fulfill(status=200, content_type=PINS[path][1], body=assets[path],
                    headers={"Content-Security-Policy": "default-src 'none'; style-src 'self' 'unsafe-inline'; img-src data:"})
            else: r.abort()
        ctx.route("**/*", fulfill)
        page = ctx.new_page()
        assert page.goto(ORIGIN+DOC, wait_until="load").ok
        page.mouse.move(900, 440)
        for i, delta in enumerate((0, 160, 320, 1000, -2000)):
            before = page.evaluate("window.scrollY")
            expected = page.evaluate("(d) => Math.min(document.scrollingElement.scrollHeight-innerHeight, Math.max(0, window.scrollY+d))", delta)
            if delta:
                page.mouse.wheel(0, delta)
                for _ in range(80):
                    if page.evaluate("window.scrollY") == expected: break
                    time.sleep(.04)
            r = page.evaluate("""() => ({
                y:scrollY, scrollHeight:document.scrollingElement.scrollHeight,
                headerTop:document.querySelector("header").getBoundingClientRect().top,
                tableTop:document.querySelector("table").getBoundingClientRect().top,
                hit:document.elementFromPoint(900,440).tagName
            })""")
            assert r["y"] == expected, (i, before, delta, expected, r)
            image = a.out/f"chromium-{i}.png"
            page.screenshot(path=str(image))
            records.append(dict(wheel_delta=delta, chromium={**r,"rgb_sha256":pixel_hash(image)}))
        assert records[0]["chromium"]["rgb_sha256"] == records[-1]["chromium"]["rgb_sha256"]
        assert sorted(requests) == sorted(assets)
        ctx.close()
        browser.close()
    for i, record in enumerate(records):
        y = record["chromium"]["y"]
        for label in ("baseline", "candidate"):
            executable = getattr(a, label).resolve()
            with pair.loopback(assets) as (port, seen):
                cmd = [str(executable),str(port),*flags]
                if y: cmd.extend(("--scroll",str(y)))
                result = subprocess.run(cmd, stdin=subprocess.DEVNULL, capture_output=True, timeout=30)
                assert list(seen) == list(assets)[:len(seen)]
                obs = {"exit":result.returncode, "requests":list(seen), "stdout_bytes":len(result.stdout),
                       "diagnostics":result.stderr.decode("utf-8", "replace")[-1600:]}
            if result.returncode:
                assert not result.stdout
            else:
                assert list(seen) == list(assets)
                frame = json.loads(result.stdout)
                svg = a.out/f"{label}-{i}.svg"
                svg.write_text(frame["svg"])
                image = a.out/f"{label}-{i}.png"
                subprocess.run(["inkscape", str(svg), "--batch-process","--export-area-page","--export-type=png",
                                "--export-width=1280","--export-height=480",f"--export-filename={image}"],
                               check=True, capture_output=True, timeout=15)
                obs.update(rgb_sha256=pixel_hash(image), action_count=len(frame["actions"]))
            record[label] = obs
    report = {"target": ORIGIN+DOC, "inputs":{k:row[2] for k,row in PINS.items()},
              "chromium_sha256":CHROME, "chromium_requests":requests, "frames":records}
    (a.out/"report.json").write_text(json.dumps(report, indent=2)+"\n")

if __name__ == "__main__": main()
