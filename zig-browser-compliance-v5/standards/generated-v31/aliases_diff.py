"""Probe CSS Color 4 Appendix A against the pinned Chromium headless palette."""
import argparse
from hashlib import sha256
import json
from pathlib import Path
import re
import subprocess
import xml.etree.ElementTree as ET
from playwright.sync_api import sync_playwright

SPEC = "https://www.w3.org/TR/css-color-4/#deprecated-system-colors"
PIN = "b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
MAPPINGS = dict(
    ActiveBorder="ButtonBorder", ActiveCaption="Canvas", AppWorkspace="Canvas",
    Background="Canvas", ButtonHighlight="ButtonFace", ButtonShadow="ButtonFace",
    CaptionText="CanvasText", InactiveBorder="ButtonBorder", InactiveCaption="Canvas",
    InactiveCaptionText="GrayText", InfoBackground="Canvas", InfoText="CanvasText",
    Menu="Canvas", MenuText="CanvasText", Scrollbar="Canvas", ThreeDDarkShadow="ButtonBorder",
    ThreeDFace="ButtonFace", ThreeDHighlight="ButtonBorder", ThreeDLightShadow="ButtonBorder",
    ThreeDShadow="ButtonBorder", Window="Canvas", WindowFrame="ButtonBorder", WindowText="CanvasText",
)
EXISTING = {"Canvas", "CanvasText", "ButtonFace", "ButtonText", "Field", "FieldText"}
NAMES = sorted(set(MAPPINGS) | set(MAPPINGS.values()) | EXISTING)
SCHEMES = ("light", "dark")
RGB = re.compile(r"rgb\((\d+), (\d+), (\d+)\)")

def hexrgb(channels):
    return "#" + "".join(f"{x:02X}" for x in channels)

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--chromium", type=lambda p:Path(p).resolve(), required=True)
    parser.add_argument("--native", type=lambda p:Path(p).resolve())
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    assert sha256(args.chromium.read_bytes()).hexdigest() == PIN
    colors = {}
    with sync_playwright() as maker:
        browser = maker.chromium.launch(executable_path=str(args.chromium), chromium_sandbox=True,
            args=["--disable-background-networking", "--disable-sync"])
        for scheme in SCHEMES:
            page = browser.new_page(offline=True, color_scheme=scheme)
            fixture = f'<style>:root{{color-scheme:{scheme}}}</style><main>'
            fixture += "".join(f'<div id="{token}" style="background-color:{token}">{token}</div>' for token in NAMES)
            page.set_content(fixture)
            values = page.evaluate("""() => Object.fromEntries([...document.querySelectorAll("main > div")].map(
                el => [el.id, getComputedStyle(el).backgroundColor]))""")
            colors[scheme] = {token:[int(x) for x in RGB.fullmatch(value).groups()] for token,value in values.items()}
            page.close()
        browser.close()
    splits = {name: {s: [colors[s][name], colors[s][target]] for s in SCHEMES}
              for name, target in MAPPINGS.items()
              if any(colors[s][name] != colors[s][target] for s in SCHEMES)}
    result = {
        "scope":"CSS Color 4 Appendix A, pinned Chromium 158 headless on isolated light/dark pages, forced colors off.",
        "normative_source":SPEC, "chromium_sha256":PIN, "mappings":MAPPINGS,
        "computed_rgb":colors, "divergent_alias_target_palettes":splits,
    }
    if args.native:
        rows = []
        for token in NAMES:
            for scheme in SCHEMES:
                if token in splits:
                    continue
                document = f'<!doctype html><html style="color-scheme:{scheme}"><head><style>div{{width:60px;height:30px;padding:0;background-color:{token}}}</style></head><body><div></div></body></html>'.encode()
                proc = subprocess.run([str(args.native),"snapshot"],input=document,capture_output=True,timeout=6)
                assert proc.returncode == 0, (token,scheme,proc.stderr)
                frame = json.loads(proc.stdout)
                want = hexrgb(colors[scheme][token])
                fills = [node.get("fill","").upper() for node in ET.fromstring(frame["svg"]).iter()
                         if node.tag.endswith("}rect") and float(node.get("width","0"))==60 and float(node.get("height","0"))==30]
                assert fills == [want],(token,scheme,want,fills)
                rows.append({"token":token,"scheme":scheme,"matched":True,"hex":want})
        result["native_sha256"] = sha256(args.native.read_bytes()).hexdigest()
        result["native_rows"] = rows
    args.output.parent.mkdir(parents=True,exist_ok=True)
    args.output.write_text(json.dumps(result,indent=2)+"\n")
    print(f"{len(MAPPINGS)} aliases, {len(splits)} Chromium/spec discrepancies, {len(result.get('native_rows',[]))} native paint checks")

if __name__=="__main__":main()
