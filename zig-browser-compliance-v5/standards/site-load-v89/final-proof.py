#!/usr/bin/env python3
"""Actual fixed-capture q absence, no native quotes support claim."""
import argparse, importlib.util, json, os, subprocess, tempfile
from pathlib import Path
from playwright.sync_api import sync_playwright
p=argparse.ArgumentParser(description=__doc__)
for name in ('pair','baseline','candidate','chromium'):
    p.add_argument('--'+name,type=Path,required=True)
a=p.parse_args()
s=importlib.util.spec_from_file_location('pair',a.pair);pair=importlib.util.module_from_spec(s);s.loader.exec_module(pair)
assert pair.sha(a.chromium.read_bytes())==pair.CHROMIUM_SHA
pair.ORIGIN='https://capture.example';pair.DOC='/quotation.html';pair.VIEW=(240,100)
sheet='/quotation.css'
css=b'blockquote,q{quotes:none} div{display:block;width:120px;height:30px;background-color:green}'
table_css=b'table{border-collapse:collapse;border-spacing:0} div{display:block;width:120px;height:30px;background-color:green}'
plain=b'div{display:block;width:120px;height:30px;background-color:green}'
vendor=b'div{-ms-interpolation-mode:bicubic;display:block;width:120px;height:30px;background-color:green}'
unknown=b'div{-ms-interpolation-mode:unknown;display:block;width:120px;height:30px;background-color:green}'
standard=b'div{image-rendering:pixelated;display:block;width:120px;height:30px;background-color:green}'
marker=b'summary::-webkit-details-marker{display:none} '+plain
font_smoothing=b'div{-moz-osx-font-smoothing:grayscale;-webkit-font-smoothing:antialiased;display:block;width:120px;height:30px;background-color:green}'
font_other=b'div{-webkit-font-smoothing:none;display:block;width:120px;height:30px;background-color:green}'
search=b'[type=search]{appearance:textfield;outline-offset:-2px} '+plain
deco=b'[type=search]::-webkit-search-decoration{-webkit-appearance:none} '+plain
padding='<!--'+'x'*(70*1024)+'-->'

rows={
    'no_quote':('<div></div>',css,0,0,True,1),
    'quoted_visible':('<q>Quotation</q><div></div>',css,1,0,False,0),
    'comment_quote_candidate':('<!-- <q> --><div></div>',css,0,0,False,0),
    'raw_text_quote_candidate':("<script type=application/json>[\"<q\"]</script><div></div>",css,0,0,False,0),
    'long_prefix_quote_candidate':('<query-panel></query-panel><div></div>',css,0,0,False,0),
    'no_table':('<div></div>',table_css,0,0,True,1),
    'table_present':('<table><tr><td>Table</td></tr></table><div></div>',table_css,0,1,False,0),
    'comment_table_candidate':('<!-- <table> --><div></div>',table_css,0,0,False,0),
    'obsolete_interpolation_keyword':('<div></div>',vendor,0,0,True,0),
    'unknown_interpolation_keyword':('<div></div>',unknown,0,0,False,0),
    'standard_image_rendering':('<div></div>',standard,0,0,False,0),
    'no_marker_host':('<div></div>',marker,0,0,True,1),
    'author_summary_marker_host':('<details><summary>Title</summary></details><div></div>',marker,0,0,False,0),
    'details_ua_marker_host':('<details><p>Text</p></details><div></div>',marker,0,0,False,0),
    'comment_marker_candidate':('<!-- <summary> --><div></div>',marker,0,0,False,0),
    'stock_smoothing_spelling':('<div></div>',font_smoothing,0,0,True,0),
    'unproved_smoothing_spelling':('<div></div>',font_other,0,0,False,0),
    'long_capture_no_search_type':(padding+'<div></div>',search,0,0,True,1),
    'long_capture_late_search_type':(padding+'<div type=SeArCh></div>',search,0,0,False,0),
    'long_capture_unresolved_search_type':(padding+'<div type="se&#97;rch"></div>',search,0,0,False,0),
    'long_capture_no_attached_search_host':(padding+'<div></div>',deco,0,0,True,1),
    'long_capture_late_attached_search_host':(padding+'<input type=search><div></div>',deco,0,0,False,0),



}
args=['--capture-origin',pair.ORIGIN,'--document-path',pair.DOC,'--capture-sheet',sheet,'--certify-static','--fixed-first-frame','--standards-body-flow','--viewport','240','100']
def run(binary, assets):
    with pair.loopback(assets) as (port,seen), tempfile.TemporaryDirectory(prefix='quote-absence-') as home:
        r=subprocess.run([str(binary.resolve()),str(port),*args],capture_output=True,timeout=15,env={'HOME':home,'PATH':'/usr/bin:/bin','LC_ALL':'C.UTF-8'})
        assert list(seen)==list(assets)
        if r.returncode:
            assert not r.stdout
            return dict(status='rejected',reason=r.stderr.decode())
        j=json.loads(r.stdout)
        return dict(status='rendered',svg_sha256=pair.sha(j['svg'].encode()),rules_absent=j['certificate']['rules_proven_absent'])
result=[]
for key,(body,case_css,quote_count,table_count,passed,expected_absent) in rows.items():
    document=('<!doctype html><link rel=stylesheet href="/quotation.css">'+body).encode()
    assets={pair.DOC:document,sheet:case_css}
    pair.ASSETS={pair.DOC:('quotation.html','text/html',pair.sha(document)),sheet:('quotes.css','text/css',pair.sha(case_css))}
    reference,cref=pair.chromium(a.chromium.resolve(),assets,lambda page:page.evaluate('''() => ({
         q:document.querySelectorAll('q').length,
         quotes:document.querySelector('q')?getComputedStyle(document.querySelector('q')).quotes:null,
         table:document.querySelectorAll('table').length, search:document.querySelectorAll('[type=search]').length, green:getComputedStyle(document.querySelector('div')).backgroundColor
       })'''))
    assert cref['observations']==dict(q=quote_count,quotes='none' if quote_count else None,table=table_count,search=int(key in ('long_capture_late_search_type','long_capture_unresolved_search_type','long_capture_late_attached_search_host')),green='rgb(0, 128, 0)')
    old,new=run(a.baseline,assets),run(a.candidate,assets)
    assert old['status']=='rejected'
    assert (new['status']=='rendered')==passed, (key,new)
    if passed:assert new['rules_absent']==expected_absent
    result.append(dict(key=key,baseline=old,candidate=new,chromium=cref))
peer={pair.DOC:b'<!doctype html><link rel=stylesheet href="/quotation.css"><div></div>',sheet:plain}
projection=next(r for r in result if r['key']=='obsolete_interpolation_keyword')
control=run(a.candidate,peer)
assert control['svg_sha256']==projection['candidate']['svg_sha256']
smooth=next(r for r in result if r['key']=='stock_smoothing_spelling')
assert control['svg_sha256']==smooth['candidate']['svg_sha256']
scope='Authored fixed-capture controls only; no live q, table formatting or general image styling claimed.'
print(json.dumps(dict(schema=1,url=pair.ORIGIN+pair.DOC,scope=scope,identical_vendor_control_svg_sha256=control['svg_sha256'],baseline_sha256=pair.sha(a.baseline.read_bytes()),candidate_sha256=pair.sha(a.candidate.read_bytes()),cases=result),indent=2))
