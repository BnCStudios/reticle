from pathlib import Path
import argparse,re,json,hashlib,subprocess,tempfile
from playwright.sync_api import sync_playwright
parser = argparse.ArgumentParser(description="Pinned WPT flex and gap value projections")
for name in ("wpt","chromium","zig"):
 parser.add_argument("--"+name,type=Path,required=True)
args=parser.parse_args()
root = next(path for path in Path(__file__).resolve().parents if (path/"zig-browser-style/src/cascade.zig").is_file())
wpt=args.wpt
pin="87fa1c988337be8a0629c8f78d7a89c8d29d8c32"
rows=[]; fixtures={}
pinned_fixtures={'css/css-flexbox/parsing/flex-flow-valid.html': 'af3df354e79807a419aa61c267db486459fcf0aa0c054765434db9ea5d8554d0', 'css/css-flexbox/parsing/flex-flow-invalid.html': 'e25fcc0408dbedebb60e0fcb1434291c56cfa6e49a637bcfa2a7875c98043ccf', 'css/css-flexbox/parsing/flex-flow-computed.html': 'eef8e4f0ed41ff2fc876bb63411548075d6cd834406aa155dd87606fa9a5f993', 'css/css-align/parsing/gap-computed.html': 'c778fd0a7075d9b0e5abbc65ecfcd38be9830bf098578b63ed6929f62db5e033'}
for name,digest in pinned_fixtures.items():
 assert hashlib.sha256((wpt/name).read_bytes()).hexdigest()==digest,name
assert hashlib.sha256(args.chromium.read_bytes()).hexdigest()=="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
for mode in ['valid','invalid','computed']:
 rel=f'css/css-flexbox/parsing/flex-flow-{mode}.html';raw=(wpt/rel).read_bytes();fixtures[rel]=hashlib.sha256(raw).hexdigest()
 for value in re.findall(r'test_(?:valid|invalid|computed)_value\("flex-flow",\s*"([^"]+)"',raw.decode()):
  terms=value.split(); direction=next((x for x in terms if x.split('-')[0] in ('row','column')),'row')
  wrap=next((x for x in terms if 'wrap' in x),'nowrap')
  rows.append(dict(value=value,valid=mode!='invalid',direction=direction,wrap=wrap,fixture=rel))
gap_file='css/css-align/parsing/gap-computed.html'; gap_data=(wpt/gap_file).read_bytes(); fixtures[gap_file]=hashlib.sha256(gap_data).hexdigest()
assert 'test_computed_value("gap", "10px")' in gap_data.decode()
with sync_playwright() as p:
 ch=args.chromium.resolve()
 b=p.chromium.launch(executable_path=str(ch),chromium_sandbox=True,args=['--disable-background-networking'])
 pg=b.new_page(offline=True,java_script_enabled=False,viewport={'width':720,'height':500})
 pg.set_content("""<style>body{margin:0} main{display:flex;width:224px;height:80px;gap:9px 20px;justify-content:space-between;align-items:center}
 main>a {width:56px;height:24px} main>a.next{height:36px}
 a:not([href]):not([class]){color:rgb(1,2,3)} a{color:rgb(5,6,7)}
 </style><main><a id='one'>One</a><a class='next' href='./next.html'>Two</a></main><p><a href=''>Empty present</a></p>""")
 visual=pg.evaluate("""() => { const main=document.querySelector('main');const s=getComputedStyle(main); const children=[...main.children].map(e=>{const r=e.getBoundingClientRect();return {rect:[r.x,r.y,r.width,r.height],color:getComputedStyle(e).color};});return {display:s.display,direction:s.flexDirection,wrap:s.flexWrap,justify:s.justifyContent,align:s.alignItems,gap:[s.rowGap,s.columnGap],children,empty_href:getComputedStyle(document.querySelector('p > a')).color};}""")
 assert visual==dict(display='flex',direction='row',wrap='nowrap',justify='space-between',align='center',gap=['9px','20px'],children=[dict(rect=[0,28,56,24],color='rgb(1, 2, 3)'),dict(rect=[168,22,56,36],color='rgb(5, 6, 7)')],empty_href='rgb(5, 6, 7)'),visual
 pg.set_content("<div id='x' style='display:flex'></div>")
 actual=pg.evaluate("""items=>items.map(row=>{const x=document.querySelector('#x'); x.style.flexFlow='';x.style.flexFlow=row.value; const s=getComputedStyle(x);return [CSS.supports('flex-flow',row.value), s.flexDirection, s.flexWrap];})""",rows)
 for row,actual_row in zip(rows,actual,strict=True):
  row['chromium']=actual_row
  assert actual_row[0]==row['valid'],row
  if row['valid']:assert actual_row[1:]==[row['direction'],row['wrap']],row
 assert pg.evaluate("() => {const x=document.querySelector('#x');x.style.gap='10px';return getComputedStyle(x).gap}")=='10px'
 version=b.version
code=['const std=@import("std");','const c=@import("cascade");','test "pinned flex-flow projections and numeric gap" {','const sheet=try c.parse(""); const e:c.Element=.{.tag="div"};']
for row in rows:
 literal=json.dumps('flex-flow:'+row['value'])
 code.append(f'try std.testing.expectEqual({str(row["valid"]).lower()},c.supportsDeclaration({literal}));')
 if row['valid']:
  direction=row['direction'].replace('-','_');wrap=row['wrap'].replace('-','_')
  code.append(f'{{ const actual=try sheet.computeWithContext(e,&.{{}},{literal}); try std.testing.expectEqual(c.FlexDirection.{direction},actual.flex_direction.?); try std.testing.expectEqual(c.FlexWrap.{wrap},actual.flex_wrap.?); }}')
code.append('const g=try sheet.computeWithContext(e,&.{},"display:flex;gap:10px");try std.testing.expectEqual(@as(u32,10),g.row_gap.?);try std.testing.expectEqual(@as(u32,10),g.column_gap.?);}')
zig=args.zig.resolve()
with tempfile.TemporaryDirectory(prefix='bs39-flex-') as tmp:
 f=Path(tmp)/'probe.zig'; f.write_text('\n'.join(code))
 subprocess.run([zig,'test','-O','ReleaseSafe','--cache-dir',Path(tmp)/'cache','--dep','cascade',f'-Mroot={f}',f'-Mcascade={root}/zig-browser-style/src/cascade.zig'],check=True)
print(json.dumps(dict(scope='Selected declaration projections and separate Chromium-only geometry',wpt=pin,fixtures=fixtures,chromium=version,wpt_flex_rows=rows,numeric_gap='10px',chromium_authored_geometry=visual),indent=2))
