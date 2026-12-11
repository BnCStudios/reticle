#!/usr/bin/env python3
"""Independent full square-tile Chromium reference; no live requests."""
from argparse import ArgumentParser
from hashlib import sha256
from io import BytesIO
import json
from pathlib import Path

from PIL import Image
from playwright.sync_api import sync_playwright

ORIGIN = 'https://isolated-background.invalid/'
MATTE = (0x25, 0x65, 0xad)
W, H = 64, 96
X, Y, TILE_W, TILE_H = 7, 5, 45, 80
CHROMIUM_SHA = 'b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
PNG_SHA = {
    'light': '19576844b19b7d7c550b4e85bd1ac90e03e664041939b39051fc925c499a53f5',
    'dark': 'cb156e89c95317463bc768758cc474a09151856bade4821bcc23b3cccdecdea0',
}
RGB_SHA = {
    'light': 'b1efdba93f90dd9a4fcd190d9824568847e637dd8d49e430adf839f1b4a108c9',
    'dark': '802fd8ee10e2114bbbdba78f1f6659b050041446d1429b836140a3a76d95a5ed',
}
HTML = (b'<!doctype html><style>html,body{margin:0;background:#2565ad}'
        b'i{display:block;width:45px;height:80px;margin:5px 0 0 7px;'
        b'background:url(/asset.png) center/100% 100% no-repeat;image-rendering:auto}'
        b'</style><i></i>')

def digest(body):
    return sha256(body).hexdigest()

def main():
    p = ArgumentParser(description=__doc__)
    p.add_argument('--chromium', required=True, type=Path)
    p.add_argument('--assets', required=True, type=Path)
    p.add_argument('--out', required=True, type=Path)
    args = p.parse_args()
    chrome = args.chromium.resolve(strict=True)
    assert digest(chrome.read_bytes()) == CHROMIUM_SHA
    args.out.mkdir(exist_ok=False)
    evidence = []
    with sync_playwright() as play:
        browser = play.chromium.launch(executable_path=str(chrome), chromium_sandbox=True,
                                       args=['--disable-background-networking', '--host-resolver-rules=MAP * ~NOTFOUND'])
        ctx = browser.new_context(offline=True, java_script_enabled=False, service_workers='block',
                                  viewport={'width': W, 'height': H}, device_scale_factor=1, color_scheme='light')
        for theme, filename in [('light', 'meta-gradient.png'), ('dark', 'meta-gradient-dark.png')]:
            raw = (args.assets/filename).read_bytes()
            assert digest(raw) == PNG_SHA[theme]
            image = Image.open(BytesIO(raw))
            assert image.mode == 'RGB' and image.size == (TILE_W * 2, TILE_H * 2)
            pix = image.load()
            predicted = bytes(sum(c) // 4 for y in range(0, TILE_H*2, 2) for x in range(0, TILE_W*2, 2)
                              for c in zip(pix[x,y],pix[x+1,y],pix[x,y+1],pix[x+1,y+1]))
            assert digest(predicted) == RGB_SHA[theme]
            seen = []
            page = ctx.new_page()
            def capture(route):
                url = route.request.url
                seen.append(url)
                if url == ORIGIN:
                    route.fulfill(status=200, body=HTML,
                                  headers={'content-type':'text/html; charset=utf-8',
                                           'content-security-policy':"default-src 'none'; style-src 'unsafe-inline'; img-src 'self'"})
                elif url == ORIGIN+'asset.png':
                    route.fulfill(status=200, body=raw, content_type='image/png')
                else:
                    route.abort()
            page.route('**/*', capture)
            page.goto(ORIGIN, wait_until='load')
            cssom = page.locator('i').evaluate('''i=>{const b=i.getBoundingClientRect(),s=getComputedStyle(i);
                return [b.x,b.y,b.width,b.height,devicePixelRatio,s.backgroundSize,s.backgroundPosition,
                        s.backgroundRepeat,s.imageRendering,s.borderTopLeftRadius]}''')
            assert cssom == [X,Y,TILE_W,TILE_H,1,'100% 100%','50% 50%','no-repeat','auto','0px'],cssom
            assert seen == [ORIGIN,ORIGIN+'asset.png'],seen
            shot = page.screenshot(animations='disabled')
            page.close()
            actual = Image.open(BytesIO(shot)).convert('RGB')
            assert actual.size == (W,H)
            expected = Image.new('RGB',(W,H),MATTE)
            expected.paste(Image.frombytes('RGB',(TILE_W,TILE_H),predicted),(X,Y))
            assert actual.tobytes() == expected.tobytes()
            observed_tile = actual.crop((X,Y,X+TILE_W,Y+TILE_H)).tobytes()
            assert observed_tile == predicted
            (args.out/f'{theme}.rgb').write_bytes(observed_tile)
            evidence.append({'theme':theme,'fixture_asset_sha256':digest(raw),'requests':seen,'cssom':cssom,
                             'tile_rgb_sha256':digest(observed_tile),'whole_rgb_sha256':digest(actual.tobytes()),
                             'screenshot_png_sha256':digest(shot),'matched_tile_pixels':TILE_W*TILE_H,
                             'matched_matte_pixels':W*H-TILE_W*TILE_H})
        ctx.close()
        browser.close()
    (args.out/'receipt.json').write_text(json.dumps({'scope':'Detached authored strict 2:1 opaque square tile, no archived deployment or native site claim',
                                                    'chromium_sha256':CHROMIUM_SHA,'html_sha256':digest(HTML),
                                                    'viewport':[W,H],'profiles':evidence}, indent=2)+'\n')

if __name__ == '__main__':
    main()
