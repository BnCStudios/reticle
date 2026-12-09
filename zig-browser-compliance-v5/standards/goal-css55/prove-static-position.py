"""Authored absolute static-position controls, never score evidence."""
from pathlib import Path
from tempfile import TemporaryDirectory
import importlib.util
import json
import subprocess
import sys

native, tool_dir, out = map(Path, sys.argv[1:])
native = native.resolve(strict=True)
s = importlib.util.spec_from_file_location("ahem_controls", tool_dir / "ahem-controls.py")
c = importlib.util.module_from_spec(s)
s.loader.exec_module(c)
h, w = c.h, c.w
profile = h.PROFILE + ("--static-xhtml",) + h.AHEM_FLAGS
cases = {
    "both_axes_using_body_padding_and_normal_prefix": ("", "left:26px;top:41px"),
    "only_automatic_inline_start": ("top:77px", "left:26px;top:77px"),
    "only_automatic_block_start": ("left:77px", "left:77px;top:41px"),
}
result = dict(authored_only=True, native_sha256=h.m.digest(native), chromium_sha256=h.m.helper.CHROME_SHA, cases={})
orig = h.original
for name, (requested, expected) in cases.items():
    css = ("body{margin:11px 19px;padding:3px 7px}"
           "#intro{height:13px;width:30px;margin:5px 0 9px;background:blue}"
           "#late{height:7px;width:10px;background:green}"
           "#overlay{position:absolute;width:40px;height:22px;background:lime}")
    markup = '<div id="intro"/><div id="overlay"/><div id="late"/>'
    pair = [c.doc(css + f'#overlay{{{x}}}', markup) for x in (requested, expected)]
    with TemporaryDirectory(prefix="intrinsic-flex-control-") as tmp:
        imgs = [w.zig_pixels(native, h.m.RASTER, v, Path(tmp), str(i), native_args=profile) for i,v in enumerate(pair)]
    errors = [r for r in imgs if isinstance(r, dict)]
    r = dict(test=f"controls/{name}.xht", reference=f"controls/{name}-ref.xht",
             test_mime="application/xhtml+xml", reference_mime="application/xhtml+xml", operator="==")
    h.original = lambda _r, side, _b: pair[side == "reference"]
    try:
        h.chromium([r], {})
    finally:
        h.original = orig
    result["cases"][name] = {"native": {"status": "refused", "errors": errors} if errors else w.pair_status(*imgs,"=="), "chromium":r["chromium"]}
declines = {}
for label, markup in {
    "relative_predecessor": '<div style="position:relative;width:22px;height:8px"/><div id="probe"/>',
    "undetermined_size": '<div id="probe" style="width:auto"/>',
    "inline_hypothetical": '<span id="probe"/>',
    "nonzero_abs_margin": '<div id="probe" style="margin-left:5px"/>',
}.items():
    raw=c.doc("#probe{position:absolute;width:20px;height:20px;background:green}",markup)
    outp=subprocess.run([str(native),"snapshot","--viewport","800","600",*profile],input=raw,capture_output=True,timeout=8)
    assert outp.returncode and not outp.stdout
    declines[label]=outp.stderr.decode().splitlines()[0]
result["atomic_refusals"]=declines
out.write_text(json.dumps(result,indent=2)+"\n")
print({k:[v["status"] for v in val.values()] for k,val in result["cases"].items()})
raise SystemExit(any(v["status"]!="pass" for val in result["cases"].values() for v in val.values()))
