#!/usr/bin/env python3
"""Compare actual loopback HTML ingestion with Chromium DOM; keep unsupported glyphs held."""
import argparse,json,subprocess,threading
from hashlib import sha256
from http.server import BaseHTTPRequestHandler,ThreadingHTTPServer
from pathlib import Path
from playwright.sync_api import sync_playwright

URL = 'https://japanese-archive-control.invalid/page'
ROOT = '/page'
start = b'<!doctype html><html><head>'
end = b'</head><body><button id="sample">'
tail = b'</button></body></html>'
SAMPLE = b'Go'
def html(head,text):
    return start+head+end+text+tail
def archived_without_unicode_paint(source):
    # Preserve exactly the same UTF-8 conversion as the visible case;
    # move the tested text into an independent non-painted comment.
    head, remainder=source.split(end,1)
    text, _=remainder.split(tail,1)
    return head+b'<!--'+text+b'-->'+end+SAMPLE+tail
def digest(x):return sha256(x).hexdigest()

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('renderer',type=Path)
    p.add_argument('chromium',type=Path)
    p.add_argument('receipt',type=Path)
    a=p.parse_args()
    pin=digest(a.chromium.read_bytes())
    assert pin=='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
    tests=[
       ('shift_transport','text/html; charset=windows-31j',html(b'',bytes.fromhex('82a082a2')),'shift_jis','transport','あい'),
       ('shift_meta','text/html',html(b'<meta charset=shift_jis>',bytes.fromhex('82a082a2')),'shift_jis','meta_prescan','あい'),
       ('euc_aux_transport','text/html; charset=x-euc-jp',html(b'<meta charset=shift_jis>',bytes.fromhex('a4a28fa2af8eb1')),'euc-jp','transport','あ˘ｱ'),
       ('euc_meta','text/html',html(b'<meta charset=euc-jp>',bytes.fromhex('a4a28fa2af8eb1')),'euc-jp','meta_prescan','あ˘ｱ'),
       ('bom_wins','text/html; charset=euc-jp',b'\xef\xbb\xbf'+html(b'',b'\xe3\x81\x82'),'utf-8','bom','あ'),
       ('unmapped_eof_and_ascii','text/html; charset=shift_jis',html(b'',bytes.fromhex('82')+b'!'+bytes.fromhex('82')),'shift_jis','transport','�!�'),
    ]
    rows=[]
    with sync_playwright() as pw:
        b=pw.chromium.launch(executable_path=str(a.chromium.resolve(strict=True)),chromium_sandbox=True,
             args=['--disable-background-networking','--host-resolver-rules=MAP * ~NOTFOUND'])
        c=b.new_context(offline=True,service_workers='block')
        for name,mime,source,enc,via,expected in tests:
            browser=c.new_page()
            seen=[]
            def route(r):
                seen.append(r.request.url)
                assert r.request.url==URL
                r.fulfill(status=200,headers={'Content-Type':mime,'Content-Security-Policy':"default-src 'none'"},body=source)
            browser.route('**/*',route)
            browser.goto(URL,wait_until='load')
            ref=browser.locator('#sample').text_content()
            ref_charset=browser.evaluate('document.characterSet')
            assert seen==[URL] and ref==expected,(name,seen,ref,expected)
            browser.close()
            claims={}
            for profile,body in (('ascii_paint',archived_without_unicode_paint(source)),('unicode_paint_held',source)):
                got=[]
                class Archive(BaseHTTPRequestHandler):
                    def log_message(self,*_):pass
                    def do_GET(self):
                        got.append(self.path)
                        if self.path!=ROOT:
                            self.send_error(404)
                            return
                        self.send_response(200)
                        self.send_header('Content-Type',mime)
                        self.send_header('Content-Length',str(len(body)))
                        self.end_headers()
                        self.wfile.write(body)
                with ThreadingHTTPServer(('127.0.0.1',0),Archive) as srv:
                    worker=threading.Thread(target=srv.serve_forever,kwargs={'poll_interval':.05},daemon=True)
                    worker.start()
                    try:
                        q=subprocess.run([str(a.renderer.resolve(strict=True)),str(srv.server_port),'--document-path',ROOT,
                            '--http-html-bytes','--certify-static'],stdin=subprocess.DEVNULL,capture_output=True,timeout=15)
                    finally:
                        srv.shutdown()
                        worker.join()
                why=q.stderr.decode()
                raw_overhead=(len(body)-len(source))
                utf8_expected=len(source)-(3 if via=='bom' else 0)-len(source.split(end,1)[1].split(tail,1)[0])+len(ref.encode())+raw_overhead
                assert got==[ROOT] and f'HTML byte input: {enc} via {via}; {len(body)} response bytes, {utf8_expected} UTF-8 bytes' in why,(name,profile,q.returncode,got,why)
                if profile=='ascii_paint':
                    assert q.returncode==0,(name,profile,q.returncode,why)
                    data=json.loads(q.stdout)
                    assert [action['name'] for action in data['actions']]==['Go'],data
                else:
                    assert q.returncode==1 and not q.stdout and 'UnsupportedText' in why,(name,profile,q.returncode,why)
                claims[profile]=dict(body_sha256=digest(body),returncode=q.returncode,stdout_bytes=len(q.stdout),archive_paths=got)
            rows.append(dict(name=name,transport_mime=mime,chromium_character_set=ref_charset,
                native_encoding=enc,decoder_provenance=via,chromium_decoded_text=ref,profiles=claims))
        c.close()
        b.close()
    a.receipt.write_text(json.dumps({'scope':'actual byte-ingestion sizes and provenance; ASCII sibling paints, visible Japanese glyphs held; exhaustive decoder oracle separate',
        'renderer_sha256':digest(a.renderer.read_bytes()),'chromium_sha256':pin,'cases':rows},ensure_ascii=False,indent=2)+'\n')
    print(f'{len(rows)} Chromium/Zig loopback byte-input control pairs passed')
if __name__=='__main__':
    main()
