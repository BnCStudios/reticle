"""Replay selected opaque RGB and decoration value projections offline."""
from pathlib import Path
import argparse
import re,json,hashlib,subprocess,tempfile
from playwright.sync_api import sync_playwright
parser = argparse.ArgumentParser(description=__doc__)
for name in ("wpt", "chromium", "zig", "bootstrap"):
    parser.add_argument("--"+name, type=Path, required=True)
args = parser.parse_args()
root = next(parent for parent in Path(__file__).resolve().parents if (parent / "zig-browser-style/src/cascade.zig").is_file())
pin = "87fa1c988337be8a0629c8f78d7a89c8d29d8c32"
chrome_version = "158.0.8127.107"

def pinned(path, expected):
    actual = hashlib.sha256(path.read_bytes()).hexdigest()
    if actual != expected:
        raise SystemExit(f"Input does not match pinned SHA-256: {path.name}")
    return actual

fixture = "css/css-color/parsing/color-computed-rgb.html"
decor = "css/css-text-decor/parsing/text-decoration-line-computed.html"
fixtures = {
    fixture: pinned(args.wpt/fixture, "cc7324d457c0f264c067edbc764e934cc614c7f28c6460220a1a7e56ff30ea6e"),
    decor: pinned(args.wpt/decor, "739caddd93acead16a0749e57cf2887747120d3cd95cd415fe5cdc40beae8444"),
}
chrome_sha = pinned(args.chromium, "b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614")
bootstrap_sha = pinned(args.bootstrap, "9caac977a0af0c2229abd397eee3345899c4020da2a1a0b711c1cc543fe3719d")
src = (args.wpt/fixture).read_bytes()
d = (args.wpt/decor).read_bytes()
frozen = args.bootstrap.read_bytes()
match=re.search(rb'(?<![\w-])a\{[^}]+\}',frozen); assert match
rows=[]
for s,e in re.findall(r'^\s*\[("(?:[^"\\]|\\.)*"),\s*("(?:[^"\\]|\\.)*")',src.decode(),re.M):
 try:value=json.loads(s); expected=json.loads(e)
 except ValueError:continue
 if re.fullmatch(r'rgb\(\d+, \d+, \d+\)', expected) and re.fullmatch(r'rgba?\([^()\\]+\)',value,re.I) and re.search(r'\bnone\b',value,re.I) is None:
  rows.append(dict(value=value,expected=expected))
decoration_rows=[x for x in re.findall(r'test_computed_value\("text-decoration-line", "([^"]+)"\);',d.decode()) if x in ('none','underline')]
assert len(rows) == 24 and len(decoration_rows) == 2
with sync_playwright() as p:
 b=p.chromium.launch(executable_path=str(args.chromium.resolve()),chromium_sandbox=True,args=['--disable-background-networking'])
 pg=b.new_page(offline=True,java_script_enabled=False)
 pg.set_content('<p id=x>X</p>')
 actual=pg.evaluate("""values=>values.map(v=>{const x=document.getElementById('x');x.style.color='';x.style.color=v;return getComputedStyle(x).color})""",[r['value'] for r in rows])
 for row,actual in zip(rows,actual,strict=True):row.update(chromium=actual);assert row['expected']==actual,row
 assert pg.evaluate("""vs=>vs.map(v=>{const x=document.getElementById('x');x.style.textDecorationLine=v;return getComputedStyle(x).textDecorationLine})""",decoration_rows)==decoration_rows
 pg.set_content('<style>'+frozen.decode()+'</style><a id=link href="#x">A</a><span id=nested></span>')
 links=pg.evaluate("""() => {
 const link=document.querySelector('#link'), child=document.createElement('span');
 link.append(child);
 const computed=(x)=>{const s=getComputedStyle(x);return [s.color,s.textDecorationLine]};
 const light=computed(link);
 const child_style=computed(child);
 document.documentElement.dataset.bsTheme='dark'; const dark=computed(link);
 link.style.setProperty('--bs-link-opacity','50%');const alpha=computed(link);
 link.style.textDecoration='none';const none=computed(link);
 return {light,child_style,dark,alpha,none};
 }""")
 assert links==dict(light=['rgb(13, 110, 253)','underline'],child_style=['rgb(13, 110, 253)','none'],dark=['rgb(110, 168, 254)','underline'],alpha=['rgba(110, 168, 254, 0.5)','underline'],none=['rgba(110, 168, 254, 0.5)','none']),links
 version=b.version
 assert version == chrome_version, version
lines = [
    'const std=@import("std");', 'const cascade=@import("cascade");',
    'test "opaque numeric RGB computed WPT projections" {',
    'const sheet = try cascade.parse(""); const element: cascade.Element = .{.tag="p"};',
]
for row in rows:
    declaration = json.dumps("color:" + row["value"])
    r, g, b = re.findall(r"\d+", row["expected"])
    lines.append(
        f'try std.testing.expectEqual(cascade.Color{{.r={r},.g={g},.b={b}}}, '
        f'(try sheet.computeWithContext(element, &.{{}}, {declaration})).color.?);'
    )
lines.append('}')
lines.append('test "pinned text-decoration-line computed projections" {')
for value in decoration_rows:
 declaration = json.dumps("text-decoration-line:"+value)
 lines.append('try std.testing.expectEqual(cascade.TextDecorationLine.'+value+', (try (try cascade.parse("")).computeWithContext(.{.tag="p"},&.{},'+declaration+')).text_decoration_line.?);')
lines.append('}')
with tempfile.TemporaryDirectory(prefix='bs38-rgb-') as dtmp:
 f=Path(dtmp)/'probe.zig';f.write_text('\n'.join(lines))
 subprocess.run([args.zig.resolve(),'test','-O','ReleaseSafe','--cache-dir',Path(dtmp)/'cache','--dep','cascade',f'-Mroot={f}',f'-Mcascade={root}/zig-browser-style/src/cascade.zig'],check=True)
print(json.dumps(dict(
    scope="Selective computed-value projections only; not full WPT or decoration paint.",
    chromium=version, chromium_sha256=chrome_sha, wpt=pin, fixtures=fixtures,
    computed_rgb=rows, computed_decoration_modes=decoration_rows,
    native="24 RGB and 2 decoration projections asserted",
    frozen_css_sha256=bootstrap_sha, link_rule_offset=match.start(),
    link_rule=match.group().decode(), chromium_frozen_link_behaviors=links),indent=2))
