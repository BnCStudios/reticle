"""Authored fixed-basis flex max-content controls, never score evidence."""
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
    "wrapped_row_gaps": ("flex-wrap:wrap;gap:7px 13px", "flex:0 0 20px", 86, 3),
    "explicit_border_box_cap": ("", "flex:0 0 200px;box-sizing:border-box;border:10px solid lime;max-width:100px", 100, 1),
    "positive_item_margin_and_padding": ("column-gap:5px", "flex:0 0 20px;padding:0 3px;margin:0 2px", 65, 2),
    "reverse_uses_same_outer_sum": ("flex-direction:row-reverse;column-gap:5px", "flex:0 0 20px;padding:0 3px;margin:0 2px", 65, 2),
}
result = dict(authored_only=True, native_sha256=h.m.digest(native), chromium_sha256=h.m.helper.CHROME_SHA, cases={})
orig = h.original
for name, (more, item, width, count) in cases.items():
    css = f'#row{{display:flex;background:green;height:40px;{more}}}#late{{width:20px;height:10px;background:green}}.item{{background:blue;{item}}}'
    markup = '<div id="row">' + '<div class="item"/>'*count + '</div><div id="late"/>'
    pair = [c.doc(css + f'#row{{width:{x}}}', markup) for x in ("max-content", f"{width}px")]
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
for label, rules in {
    "flexing_basis":"#row .item{flex:1 1 20px}",
    "percentage_basis":"#row .item{flex:0 0 25%}",
    "column_intrinsic":"#row{flex-direction:column}",
    "min_content_flex":"#row{width:min-content}",
}.items():
    raw=c.doc("#row{display:flex;width:max-content;height:40px}.item{flex:0 0 20px}"+rules,'<div id="row"><div class="item"/></div>')
    outp=subprocess.run([str(native),"snapshot","--viewport","800","600",*profile],input=raw,capture_output=True,timeout=8)
    assert outp.returncode and not outp.stdout
    declines[label]=outp.stderr.decode().splitlines()[0]
result["atomic_refusals"]=declines
out.write_text(json.dumps(result,indent=2)+"\n")
print({k:[v["status"] for v in val.values()] for k,val in result["cases"].items()})
raise SystemExit(any(v["status"]!="pass" for val in result["cases"].values() for v in val.values()))
