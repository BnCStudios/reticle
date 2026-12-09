"""Compare CSSOM before and after a pointer enters an owned authored fixture."""
from argparse import ArgumentParser
from hashlib import sha256
import json
from pathlib import Path
import subprocess
from playwright.sync_api import sync_playwright

HTML = b"""<!doctype html><style>
a:not([href]):not([class]),a:not([href]):not([class]):hover{color:blue}
p.stub,#rare:hover{background-color:red}
p.stub.other{background-color:lime}
</style><p id='rare' class='stub other'><a>Ready</a></p>"""
CHROME_SHA = "b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"

def main():
    p = ArgumentParser(description=__doc__)
    for key in ("chromium", "native", "output"):
        p.add_argument("--" + key, type=Path, required=True)
    a = p.parse_args()
    assert sha256(a.chromium.read_bytes()).hexdigest() == CHROME_SHA
    with sync_playwright() as pw:
        b = pw.chromium.launch(executable_path=str(a.chromium.resolve()), chromium_sandbox=True,
                               args=["--disable-background-networking"])
        page = b.new_page(offline=True, java_script_enabled=False, viewport={"width": 320, "height":180})
        page.set_content(HTML.decode())
        primary = page.locator("p")
        state = """p=>[getComputedStyle(p).backgroundColor,getComputedStyle(p.querySelector('a')).color,p.matches(':hover')]"""
        before = primary.evaluate(state)
        assert before == ["rgb(0, 255, 0)", "rgb(0, 0, 255)", False], before
        area = primary.bounding_box()
        page.mouse.move(area["x"]+area["width"]/2, area["y"]+area["height"]/2)
        after = primary.evaluate(state)
        assert after == ["rgb(255, 0, 0)", "rgb(0, 0, 255)", True], after
    native = str(a.native.resolve())
    cmd = [native, "snapshot", "--certify-static", "--viewport", "320", "180"]
    denied = subprocess.run(cmd, input=HTML, capture_output=True, timeout=8)
    assert denied.returncode == 1 and not denied.stdout and b"UnsupportedSelector" in denied.stderr
    admitted = subprocess.run(cmd+["--fixed-first-frame"], input=HTML, capture_output=True, timeout=8, check=True)
    payload = json.loads(admitted.stdout)
    cert = payload["certificate"]
    assert cert["selector_branches_pruned_for_initial_pointer"] == 2
    assert cert["rules_admitted"] == 3 and cert["rules_proven_absent"] == 0
    assert "#00ff00" in payload["svg"].lower() and "#0000ff" in payload["svg"].lower()
    a.output.write_text(json.dumps(dict(
        html_sha256=sha256(HTML).hexdigest(), chromium_version=b.version, chromium_sha256=CHROME_SHA,
        native_sha256=sha256(a.native.read_bytes()).hexdigest(),
        chromium_cssom_outside=before, chromium_cssom_inside=after,
        native_fixed_first_frame_certificate=cert,
        native_fixed_first_frame_svg_sha256=sha256(payload["svg"].encode()).hexdigest(),
        native_strict_denial=denied.stderr.decode(),
    ),indent=2)+"\n")
if __name__=="__main__":
    main()
