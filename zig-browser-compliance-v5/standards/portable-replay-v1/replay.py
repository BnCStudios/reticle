#!/usr/bin/env python3
"""Replay authenticated archived HTML/CSS in a new offline browser workspace."""
from argparse import ArgumentParser
from hashlib import file_digest, sha256
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from io import BytesIO
from pathlib import Path
from threading import Thread
from urllib.parse import urlsplit
import json
import os
import re
import resource
import subprocess
import tempfile
import xml.etree.ElementTree as ET

from PIL import Image, ImageChops
from playwright.sync_api import sync_playwright

PIN = re.compile(r'[a-f0-9]{64}\Z')
VIEW = (1280, 800)
CAP = 12_000_000
SVG_CAP = 8_000_000
MAX_FILE = 10_000_000
NS = '{http://www.w3.org/2000/svg}'
ELEMENTS = set('svg rect defs g clipPath path use linearGradient radialGradient stop line circle ellipse polygon polyline text filter feGaussianBlur mask pattern'.split())
ATTRS = set('id xmlns width height viewbox x y x1 y1 x2 y2 dx dy rx ry r cx cy d points transform fill fill-opacity fill-rule opacity stroke stroke-width stroke-opacity stroke-linecap stroke-linejoin offset stop-color stop-opacity gradientunits gradienttransform patternunits patterncontentunits filterunits maskunits clippathunits clip-path filter mask stddeviation font-size font-family font-weight text-anchor data-kind preserveaspectratio'.split())
LOCAL = re.compile(r'#[A-Za-z_][A-Za-z0-9_.:-]*\Z')
LOCAL_PAINT = re.compile(r'url\(#[A-Za-z_][A-Za-z0-9_.:-]*\)\Z')
LOCAL_LAYOUT = re.compile(r'-?[0-9]+(?:\.[0-9]+)?\Z')
DIAGNOSTIC = re.compile(rb'^zig-styled-browser: ([A-Za-z0-9_]+)$', re.M)
BASE = ['--certify-static', '--fixed-first-frame', '--standards-body-flow', '--viewport', '1280', '800']


def sha(body):
    return sha256(body).hexdigest()


def digest(p):
    with p.open('rb') as f:
        return file_digest(f, 'sha256').hexdigest()


def require(ok, label):
    if not ok:
        raise ValueError(label)


def obj(root, pin):
    require(type(pin) is dict and set(pin) == {'sha256', 'size'}, 'ObjectMetadata')
    key, size = pin['sha256'], pin['size']
    require(isinstance(key, str) and PIN.fullmatch(key) and type(size) is int and 0 < size <= MAX_FILE, 'ObjectPin')
    p = root / 'objects' / key
    require(not p.is_symlink(), 'ObjectNotRegular')
    if not p.exists():
        return None
    require(p.is_file() and p.stat().st_size == size, 'ObjectSize:' + key)
    raw = p.read_bytes()
    require(sha(raw) == key, 'ObjectDigest:' + key)
    return raw


def verify_svg(s):
    require(isinstance(s, str) and len(s) <= SVG_CAP and '<!' not in s and '<?' not in s, 'SvgEnvelope')
    root = ET.fromstring(s)
    require(root.tag == NS+'svg' and (int(root.attrib['width']), int(root.attrib['height'])) == VIEW, 'SvgViewport')
    count = 0
    for n in root.iter():
        require(n.tag.startswith(NS) and n.tag[len(NS):] in ELEMENTS, 'SvgElement')
        count += 1
        for key, val in n.attrib.items():
            name = key.rsplit('}', 1)[-1].lower()
            if name == 'href':
                require(key in ('href', '{http://www.w3.org/1999/xlink}href') and LOCAL.fullmatch(val), 'SvgReference')
            elif name in {'overflow', 'data-layout-x', 'data-layout-y'}:
                require(n.tag == NS+'svg' and n.get('data-kind') == 'svg-path-viewport', 'SvgLayoutContext')
                require(val == 'hidden' if name == 'overflow' else LOCAL_LAYOUT.fullmatch(val), 'SvgLayoutValue')
            else:
                require(not key.startswith('{') and name in ATTRS, 'SvgAttribute')
                require(not re.search(r'url\s*\(', val, re.I) or LOCAL_PAINT.fullmatch(val), 'SvgPaintReference')
    return count


def proc(cmd, tmp, body=None, timeout=30):
    env = {'PATH':'/usr/bin:/bin','HOME':str(tmp),'LANG':'C.UTF-8','LC_ALL':'C.UTF-8'}
    with tempfile.TemporaryFile() as out, tempfile.TemporaryFile() as err:
        r = subprocess.run(cmd, input=body, stdin=None if body is not None else subprocess.DEVNULL,
                           cwd=tmp, env=env, stdout=out, stderr=err, timeout=timeout)
        out.seek(0); err.seek(0)
        stdout, stderr = out.read(CAP+1), err.read(8193)
    require(len(stdout)<=CAP and len(stderr)<=8192, 'ProcessOutputLimit')
    require(r.returncode in (0, 1), f'UnexpectedProcessExit:{r.returncode}')
    return r.returncode, stdout, stderr


def rows_for(root, manifest):
    rows = {}
    for row in manifest['sites']:
        id_ = row['id']
        require(id_ not in rows, 'DuplicateSiteId')
        doc = obj(root, row['document'])
        missing = [] if doc is not None else [row['url']]
        linked = {}
        for s in row['styles']:
            pin = s['pin']
            b = obj(root, pin) if pin is not None else None
            if b is None:
                missing.append(s['url'])
            else:
                linked[s['url']] = b
        rows[id_] = dict(row, document_bytes=doc, available_styles=linked, missing=missing, body_complete=not missing)
    return rows


def origin_of(url):
    u = urlsplit(url)
    require(u.scheme=='https' and u.hostname and u.netloc==u.hostname and not u.query and not u.fragment and u.path.startswith('/'), 'OriginRoute')
    return f'https://{u.netloc}',u.path


def route_set(row):
    origin, page = origin_of(row['url'])
    assets = {page: (row['document_bytes'],'text/html')}
    for url, b in row['available_styles'].items():
        base, path = origin_of(url)
        require(base==origin and path not in assets,'SameOriginRouteSet')
        assets[path] = (b,'text/css')
    return origin,page,assets


def native(exe, origin, page, assets, fonts, tmp):
    seen = []
    class Server(BaseHTTPRequestHandler):
        def do_GET(self):
            seen.append(self.path)
            if self.path not in assets:
                self.send_error(404);return
            body, mime = assets[self.path]
            self.send_response(200)
            self.send_header('Content-Type',mime)
            self.send_header('Content-Length',str(len(body)))
            self.end_headers()
            self.wfile.write(body)
        def log_message(self, *_): pass
    with ThreadingHTTPServer(('127.0.0.1',0),Server) as server:
        worker=Thread(target=server.serve_forever,kwargs={'poll_interval':0.05});worker.start()
        try:
            command=[str(exe),str(server.server_port),*BASE,'--document-path',page,'--capture-origin',origin]
            for path in assets:
                if path!=page:command.extend(('--capture-sheet',path))
            if fonts:
                command.extend(('--font-regular',str(fonts['regular']),'--font-bold',str(fonts['bold'])))
            rc,data,err=proc(command,tmp)
        finally:
            server.shutdown();worker.join()
    require(seen==list(assets)[:len(seen)],'UnexpectedNativeRequestSequence')
    if rc:
        m=DIAGNOSTIC.search(err)
        require(m and not data,'UnclassifiedNativeExit')
        return {'status':'engine_rejected','stage':'zig_snapshot','code':m[1].decode(),'requests':seen,'stdout_bytes':0},None
    require(not err and seen==list(assets),'NativeTraceMismatch')
    frame=json.loads(data);s=frame['svg']
    require([frame['viewport']['width'],frame['viewport']['height']]==list(VIEW),'NativeViewport')
    return {'status':'rendered','requests':seen,'snapshot_sha256':sha(data),'svg_sha256':sha(s.encode()),
            'svg_nodes':verify_svg(s),'actions':len(frame['actions'])},s


def chromium(exe, origin, page, assets):
    served=[]
    def intercept(route):
        request=route.request
        original=urlsplit(request.url)
        if request.method=='GET' and original.scheme=='https' and 'https://'+original.netloc==origin and not original.query and original.path in assets:
            body,mime=assets[original.path]
            served.append(original.path)
            route.fulfill(status=200,content_type=mime,body=body)
        else: route.abort()
    with sync_playwright() as pw:
        browser=pw.chromium.launch(executable_path=str(exe),chromium_sandbox=True,args=['--disable-background-networking','--disable-sync','--host-resolver-rules=MAP * ~NOTFOUND'])
        context=browser.new_context(viewport={'width':VIEW[0],'height':VIEW[1]},device_scale_factor=1,offline=True,java_script_enabled=False,service_workers='block',color_scheme='light')
        context.route('**/*',intercept)
        p=context.new_page()
        require(p.goto(origin+page,wait_until='load',timeout=12000).ok,'ChromiumHTTP')
        output=p.screenshot(timeout=7000)
        rows=p.locator('table td, table th').count() if origin=='https://getbootstrap.com' else None
        context.close();browser.close()
    require(len(served)==len(assets) and set(served)==set(assets),'ChromiumRouteSet')
    return {'requests':sorted(served),'table_cells':rows,'png_sha256':sha(output)},output


def rgb(data):
    with Image.open(BytesIO(data)) as im:
        require(im.format=='PNG' and im.size==VIEW,'InvalidRaster')
        return im.convert('RGB')


def compare(exe,chrome,row,fonts,inkscape):
    origin,page,assets=route_set(row)
    with tempfile.TemporaryDirectory(prefix='zig-clean-case-') as name:
        tmp=Path(name)
        z,svg=native(exe,origin,page,assets,fonts,tmp)
        c,c_png=chromium(chrome,origin,page,assets)
        cr=rgb(c_png)
        c['rgb_sha256']=sha(cr.tobytes())
        report={'native':z,'chromium':c,'published_site_credit':False}
        if svg is None:
            report['status']='engine_rejected'
            return report
        source=tmp/'frame.svg'; png=tmp/'frame.png'
        source.write_text(svg)
        code,_,_=proc([str(inkscape),str(source),'--batch-process','--export-area-page','--export-type=png','--export-width=1280','--export-height=800',f'--export-filename={png}'],tmp,timeout=15)
        require(code==0 and png.is_file(),'Rasterizer')
        zr=rgb(png.read_bytes())
        z['rgb_sha256']=sha(zr.tobytes())
        z_nonflat=any(lo!=hi for lo,hi in zr.getextrema())
        c_nonflat=any(lo!=hi for lo,hi in cr.getextrema())
        report.update(status='meaningful_frame' if z_nonflat and c_nonflat else 'flat_no_content' if not z_nonflat and not c_nonflat else 'content_disagreement',
                      different_pixels=sum(any(pixel) for pixel in ImageChops.difference(zr,cr).getdata()))
        return report


def main():
    p=ArgumentParser(description=__doc__)
    p.add_argument('--seed',type=Path,required=True)
    p.add_argument('--manifest-sha',required=True)
    p.add_argument('--zig',type=Path,required=True)
    p.add_argument('--chromium',type=Path,required=True)
    p.add_argument('--inkscape',type=Path,default=Path('/usr/bin/inkscape'))
    p.add_argument('--out',type=Path,required=True)
    a=p.parse_args()
    root=a.seed.resolve(strict=True)
    body=(root/'seed.json').read_bytes()
    require(PIN.fullmatch(a.manifest_sha) and sha(body)==a.manifest_sha,'SeedManifestDigest')
    m=json.loads(body)
    require(m['schema']==1 and m['viewport']==list(VIEW),'SeedSchema')
    rows=rows_for(root,m)
    require(len(rows)==10 and {'bootstrap','three','react'}<=set(rows),'UnexpectedFrozenRoster')
    fonts={}
    for key,pin in m['fonts'].items():
        require(obj(root,pin) is not None,'FontFixtureMissing')
        fonts[key]=root/'objects'/pin['sha256']
    for exe,key in ((a.zig,'zig_sha256'),(a.chromium,'chromium_sha256')):
        require(digest(exe)==m[key],key+' mismatch')
    resource.setrlimit(resource.RLIMIT_CORE,(0,0))
    resource.setrlimit(resource.RLIMIT_STACK,(8388608,8388608))
    results={}
    for id_,row in rows.items():
        if row['missing']:
            results[id_]={'status':'missing_fixture_assets','missing':row['missing'],'native_invoked':False}
        elif row['profile'] in ('meaningful','blank'):
            results[id_]=compare(a.zig.resolve(),a.chromium.resolve(),row,fonts if id_=='bootstrap' else None,a.inkscape.resolve())
        else:
            results[id_]={'status':'no_authorized_replay_profile','native_invoked':False}
    # A separate diagnostic deliberately withholds all styles to preserve the
    # old scanner boundary. This is never a counted complete-page replay.
    with tempfile.TemporaryDirectory(prefix='zig-clean-top-control-') as t:
        code,out,err=proc([str(a.zig.resolve()),'snapshot','--viewport','1280','800'],t,body=rows['bootstrap']['document_bytes'])
        actual=DIAGNOSTIC.search(err)
        require(code==1 and not out and actual and actual[1]==b'UnsupportedExternalStylesheet','TopLevelControlMismatch')
    report={'schema':1,'manifest_sha256':a.manifest_sha,'published_zig_commit':m['published_zig_commit'],
            'scope':'Same archived HTML/CSS only; scripts and outside requests disabled. No new compliance or site credit.',
            'cases':results,'top_level_only_control':{'status':'engine_rejected_in_incomplete_control','code':actual[1].decode(),'stdout_bytes':0}}
    with a.out.open('x',encoding='utf-8') as f:f.write(json.dumps(report,sort_keys=True,indent=2)+chr(10))


if __name__=='__main__':
    main()
