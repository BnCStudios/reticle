#!/usr/bin/env python3
"""Native-only diagnostic gate, no network outside a three-route loopback."""
import argparse
from hashlib import sha256
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
import re
import resource
import subprocess
from tempfile import TemporaryDirectory, TemporaryFile
from threading import Thread

DOC = '/docs/installation/using-vite'
ORIGIN = 'https://tailwindcss.com'
ROOT_HTML = 'f3e1d6ab781c4edf4d2e375f199f577e4885481cc443ccdb7a40fd30ad117275'
SHEETS = [
    ('/_next/static/chunks/017r-ibrf-le-.css', 'c4870da5ca1efe37273ba6a706c47825413c72bc2c9c553623f6f7e56027a40e', 654795),
    ('/_next/static/chunks/0n9_1tq74i09x.css', '4381b1c970af2bb270f5e22caab62bb88f1c6fe88af3b7f3d8890afee6e21133', 2908),
]
FONT_PINS = [
    ('Inter_400Regular.ttf','a414b48aa577ef2c62ebb135341ddeef33ee26a4f5dc9f787f93c1aab08ebb50'),
    ('Inter_700Bold.ttf','fbe825cbfc749317f57a1433d3905aa9d3f388732fd29b8e8a36f34845e3bc3e'),
    ('DejaVuSansMono.ttf','54bf827eb99404e8f430c330ad30f063334f637eba0109b6a18d4f566a8e9dd8'),
    ('DejaVuSansMono-Bold.ttf','0d3c03d1b667192f91223660a3163325cf83132662fe4d9f7d6e596bf7a995c2'),
]


def pinned(path, digest, n=None):
    body = path.read_bytes()
    if sha256(body).hexdigest() != digest or (n is not None and len(body) != n):
        raise SystemExit(f'Pin mismatch: {path}')
    return body


p = argparse.ArgumentParser()
p.add_argument('renderer', type=Path)
p.add_argument('--html',type=Path,required=True)
p.add_argument('--assets',type=Path,required=True)
p.add_argument('--fonts',type=Path,required=True)
p.add_argument('--expect-section', choices=['ordinary_bound','owner_absent','foreign_owner','section_not_ordinary','not_bound','observe'], default='ordinary_bound')
a = p.parse_args()
binary = a.renderer.resolve(strict=True)
records = {DOC: ('text/html', pinned(a.html,ROOT_HTML))}
for route, digest, size in SHEETS:
    records[route] = ('text/css',pinned(a.assets/('asset-'+digest),digest,size))
font_paths = []
for file,digest in FONT_PINS:
    font = (a.fonts/file).resolve(strict=True)
    pinned(font,digest)
    font_paths.append(str(font))
# Preserve the standard soft 8MiB + existing unlimited hard stack. This
# driver does not increase or otherwise change the inherited stack limit.
stack = resource.getrlimit(resource.RLIMIT_STACK)
if stack != (8192*1024, resource.RLIM_INFINITY):
    raise SystemExit(f'Expected ordinary soft 8MiB / unlimited hard stack; got {stack}')
seen = []
class Handler(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass
    def do_GET(self):
        seen.append(self.path)
        record = records.get(self.path)
        if record is None:
            self.send_error(404)
            return
        mime, body = record
        self.send_response(200)
        self.send_header('Content-Type',mime)
        self.send_header('Content-Length',str(len(body)))
        self.send_header('Connection','close')
        self.end_headers()
        self.wfile.write(body)

with ThreadingHTTPServer(('127.0.0.1',0),Handler) as server:
    t = Thread(target=server.serve_forever,daemon=True)
    t.start()
    try:
        with TemporaryDirectory(prefix='tailwind-section-native-') as home, TemporaryFile() as stdout:
            flags = ['--certify-static','--fixed-first-frame','--standards-body-flow','--viewport','1280','800',
                     '--document-path',DOC,'--capture-origin',ORIGIN,'--capture-tailwind-stock-fonts',*font_paths]
            for route, _, _ in SHEETS:
                flags.extend(('--capture-sheet',route))
            result = subprocess.run([str(binary),str(server.server_port),*flags],
                                    cwd=home,env={'PATH':'/usr/bin:/bin','HOME':home,'LC_ALL':'C.UTF-8'},
                                    stdin=subprocess.DEVNULL,stderr=subprocess.PIPE,stdout=stdout,timeout=30)
            n = stdout.tell()
    finally:
        server.shutdown()
        t.join()
stderr = result.stderr.decode('utf8','replace')
m = re.search(r'Tailwind pending native descriptor: source=(\d+) parent=(\d+) root=(\d+) centered=(\d+) roster=(\d+) existing_plans=(\d+) existing_root_members=(\d+) width=not_measured paint=unbound',stderr)
winner = re.search(r'Tailwind live Steps CSS: (\w+) native direct sources=(\d+) gaps=\((\d+),(\d+)\)px64; measurements unbound', stderr)
hold = re.search(r'Tailwind live Steps CSS held: (\w+)', stderr)
if not m or (bool(winner) == bool(hold)):
    raise SystemExit('Expected exactly one genuine CSS winner result or refusal')
live_inline = re.search(r'Tailwind live Steps inline: root=(\d+) selected_track=(\d+) centered=(\d+) section=(\d+)px64; rows and paint unbound', stderr)
inline_hold = re.search(r'Tailwind live Steps inline held: (\w+)', stderr)
if winner and bool(live_inline) == bool(inline_hold):
    raise SystemExit('Expected exactly one live inline result or hold after CSS winner')
native_badge = re.search(r'Tailwind native badge intrinsics: count=6 auto_inline=(\d+)px64; child rows and paint unbound', stderr)
badge_hold = re.search(r'Tailwind native badge intrinsics held: (\w+)', stderr)
badges = re.findall(r'Tailwind badge native: source=(\d+) width=(\d+) block=(\d+) advance=(\d+) glyphs=(\d+),(\d+)', stderr)
if live_inline and bool(native_badge) == bool(badge_hold):
    raise SystemExit('Expected a complete live badge result or an explicit hold after inline proof')
if native_badge and (len(badges) != 6 or max(int(r[1]) for r in badges) != int(native_badge[1])):
    raise SystemExit('Native badge receipt not closed')
inline_children = re.search(r'Tailwind native child inline requests: count=(\d+) source owned; block providers and paint unbound',stderr)
inline_child_hold = re.search(r'Tailwind native child inline requests held: (\w+)',stderr)
requested = re.findall(r'Tailwind child inline request: source=(\d+)\.\.(\d+) role=(\w+) x=(\d+) width=(\d+) used_x=(\d+) used_width=(\d+)',stderr)
if native_badge and bool(inline_children) == bool(inline_child_hold):
    raise SystemExit('Expected complete 18 inline requests or typed hold after badges')
if inline_children:
    if int(inline_children[1]) != 18 or len(requested) != 18:
        raise SystemExit('Incomplete source-qualified request roster')
    for i,(source,end,role,x,area,used_x,used_width) in enumerate(requested):
        if not (int(source)<int(end) and role==['badge','description','code'][i%3] and
                int(x)<=int(used_x) and int(used_width)>0 and int(used_x)+int(used_width)<=int(x)+int(area) and
                (i==0 or requested[i-1][1]==source)):
            raise SystemExit('Broken inline request source closure')
headers = [list(map(int,t)) for t in re.findall(r'Tailwind live code header: owner=(\d+) label=(\d+) face=(\d+) glyphs=(\d+) advance=(\d+) block=(\d+) inline_offer=(\d+)px64; code body unbound',stderr)]
header_holds = re.findall(r'Tailwind live code header held: source=(\d+) (\w+)',stderr)
copies = [list(map(int,t)) for t in re.findall(r'Tailwind native copy used rect: source=(\d+) x=(\d+) y=(\d+) w=(\d+) h=(\d+)px64; SVG paint and actions unbound', stderr)]
bodies = [list(map(int,t)) for t in re.findall(r'Tailwind native code pane: source=(\d+) lines=(\d+) tokens=(\d+) natural_block=(\d+) scroll_inline=(\d+) inline_offer=(\d+)px64; paint unbound',stderr)]
body_holds = re.findall(r'Tailwind code pane held: source=(\d+) (\w+)',stderr)
rows = [list(map(int,t)) for t in re.findall(r'Tailwind native code line: source=(\d+)/(\d+) x=(\d+) y=(\d+) w=(\d+) h=(\d+) text_width=(\d+) clip_x=(\d+) clip_y=(\d+) clip_w=(\d+) clip_h=(\d+)px64',stderr)]
if inline_children:
    code_widths={int(r[0]):int(r[6]) for r in requested if r[2]=='code'}
    headers_seen=sorted([h[0] for h in headers]+[int(r[0]) for r in header_holds])
    bodies_seen=sorted([b[0] for b in bodies]+[int(r[0]) for r in body_holds])
    if headers_seen!=sorted(code_widths) or bodies_seen!=sorted(h[0] for h in headers):
        raise SystemExit('Missing or duplicate code source result/hold')
    if any(h[6]!=code_widths[h[0]] for h in headers) or any(b[5]!=code_widths[b[0]] for b in bodies):
        raise SystemExit('Code branch did not consume native request width')
    for source,count,*_ in bodies:
        measured=[r for r in rows if r[0]==source]
        if len(measured)!=count or sorted(set(r[1] for r in measured))!=[r[1] for r in measured]:
            raise SystemExit('Missing, duplicate, or reordered code line')
        for _,_,x,y,w,h,text,cx,cy,cw,ch in measured:
            if not (text<=w and x<=cx and y<=cy and cx+cw<=x+w and cy+ch<=y+h and cw>0 and ch>0):
                raise SystemExit('Clip not justified by original native line')
keys=['source','parent','root','centered','roster','existing_plans','existing_root_members']
print(json.dumps({'scope':'exact source-only production frontier; still refuses layout and paint','renderer_sha256':sha256(binary.read_bytes()).hexdigest(),'stack':stack[0],'exit':result.returncode,'stdout_bytes':n,'requests':seen,'native_descriptor':dict(zip(keys,map(int,m.groups()))) if m else None,'live_style_winners':winner.groups() if winner else None,'live_style_hold':hold[1] if hold else None,'live_inline':list(map(int, live_inline.groups())) if live_inline else None,'inline_hold':inline_hold[1] if inline_hold else None,'native_badges':[list(map(int,b)) for b in badges],'badge_hold':badge_hold[1] if badge_hold else None,'child_inline_requests':requested,'child_inline_hold':inline_child_hold[1] if inline_child_hold else None,'code_headers':headers,'header_holds':header_holds,'copy_used_rects':copies,'code_bodies':bodies,'body_holds':body_holds,'code_rows':rows,'stderr':stderr},indent=2))
if result.returncode != 1 or n != 0 or seen != list(records) or 'zig-styled-browser: UnsupportedFlexContainer' not in stderr:
 raise SystemExit('Refusal/frontier envelope changed')
