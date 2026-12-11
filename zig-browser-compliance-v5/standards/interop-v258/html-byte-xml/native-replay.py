#!/usr/bin/env python3
"""Reproduce native charset decisions on pinned exact WPT child bytes."""
import argparse
from hashlib import sha256
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile

RECEIPT_SHA='0d62d931e0e7cee5ad4a4e45f14648bac5e64bda2109a52d0f78cce284a1b577'
FILES=('html_bytes.zig','tokenizer.zig','byte_index.zig','japanese_bytes.zig','jis_index.zig',
       'korean_index.zig','big5_index.zig','iso2022jp.zig','gb18030.zig','gb18030_index.zig')

def run(a, cases, override):
    with tempfile.TemporaryDirectory(prefix='native-html-xml-prescan-') as root:
        tmp=Path(root)
        for name in FILES:
            src=override if override and name=='html_bytes.zig' else a.html_src/name
            (tmp/name).write_bytes(src.read_bytes())
        children=tmp/'exact'
        children.mkdir()
        source=['const std = @import("std");',
                'const html = @import("html_bytes.zig");',
                'const Case = struct { body: []const u8, transport: ?[]const u8 };',
                'const entries = [_]Case{']
        for i,r in enumerate(cases):
            uri=r['route']
            assert re.fullmatch(r'html/syntax/xmldecl/support/[A-Za-z0-9-]+\.(?:htm|html)',uri)
            body=(a.wpt/uri).read_bytes()
            if sha256(body).hexdigest()!=r['body_sha256']:
                raise SystemExit('Input pin mismatch: '+uri)
            filename='case-%03d.htm'%i
            (children/filename).write_bytes(body)
            mime=r['content_type'].lower()
            assert mime in ('text/html','text/html; charset=utf-8')
            charset='"UTF-8"' if ';' in mime else 'null'
            source+=['    .{ .body = @embedFile("exact/'+filename+'"), .transport = '+charset+' },']
        source+=['};','test "capture real native XML-shaped document byte decisions" {',
                 '    for (entries, 0..) |r, i| {',
                 '        var arena = std.heap.ArenaAllocator.init(std.testing.allocator);',
                 '        defer arena.deinit();',
                 '        const out = try html.decodeDocument(arena.allocator(), r.body, .{.transport_label = r.transport});',
                 '        std.debug.print("CASE:{d}:{s}:{s}\\n", .{i,@tagName(out.encoding),@tagName(out.provenance)});',
                 '    }','}']
        (tmp/'main.zig').write_text('\n'.join(source)+'\n')
        env=os.environ.copy()
        env['ZIG_GLOBAL_CACHE_DIR']=str(a.global_cache.resolve() if a.global_cache else tmp/'global')
        proc=subprocess.run([str(a.zig.resolve(strict=True)),'test','-fno-llvm','-fno-lld','-OReleaseSafe',
                        '--cache-dir',str(tmp/'cache'),str(tmp/'main.zig')], cwd=tmp, env=env, capture_output=True)
        log=proc.stdout.decode()+proc.stderr.decode()
        print(log,end='')
        if proc.returncode!=0:
            raise SystemExit(proc.returncode)
        out=[(i,enc,how) for i,enc,how in re.findall(r'CASE:(\d+):([^:\n]+):([^:\n]+)',log)]
        assert [int(r[0]) for r in out]==list(range(len(cases)))
        return [(enc,how) for _,enc,how in out]

def main():
    p=argparse.ArgumentParser(description=__doc__)
    for name in ('zig','html-src','wpt','chromium-receipt','out'):
        p.add_argument('--'+name,required=True,type=Path)
    p.add_argument('--candidate-html-bytes',type=Path)
    p.add_argument('--global-cache',type=Path)
    a=p.parse_args()
    raw=a.chromium_receipt.read_bytes()
    if sha256(raw).hexdigest()!=RECEIPT_SHA:
        raise SystemExit('Unrecognized Chromium receipt')
    cases=json.loads(raw)['cases']
    assert len(cases)==87
    old=run(a,cases,None)
    new=run(a,cases,a.candidate_html_bytes) if a.candidate_html_bytes else old
    totals={'baseline':0,'candidate':0,'regressions':0}
    for r,b,c in zip(cases,old,new):
        wanted=r['charset'].lower()
        x=b[0].lower()==wanted
        y=c[0].lower()==wanted
        totals['baseline']+=x
        totals['candidate']+=y
        totals['regressions']+=(x and not y)
        r.update(native_before={'encoding':b[0],'provenance':b[1],'agrees_with_chromium':x},
                 native_after={'encoding':c[0],'provenance':c[1],'agrees_with_chromium':y})
    a.out.write_text(json.dumps({'scope':'Native document byte charset decisions for unchanged WPT child files only; not whole iframe or WPT parity.',
                                 'chromium_receipt_sha256':RECEIPT_SHA,'totals':totals,'cases':cases},indent=2)+'\n')
    print(totals)

if __name__=='__main__':
    main()
