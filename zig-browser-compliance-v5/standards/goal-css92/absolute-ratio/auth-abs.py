from prove import *
d=Path('/tmp/browser92-cq')
base=d/'renderer'
cand=d/'renderer-abs-final'
holdouts={
    'absolute-inline-inset-only-determines-block-direct':('<div class="box" style="position:absolute;width:80px;left:20px;top:10px;aspect-ratio:2/1;background:red"></div>',[[20,10,80,40]]),
    'absolute-ratio-backward-read-definite-height':('<div class="box" style="position:absolute;height:40px;right:20px;top:10px;aspect-ratio:2/1;background:red"></div>',[[700,10,80,40]]),
    'abspos-stretch-block-axis-on-two-insets':('<div class="box" style="position:relative;width:350px;height:120px;background:silver"><div class="box" style="position:absolute;right:5px;top:10px;bottom:20px;aspect-ratio:2/1;background:red"></div></div>',[[0,0,350,120],[165,10,180,90]]),
    'abspos-both-axes-have-insets-inline-determines':('<div class="box" style="position:relative;width:350px;height:280px;background:silver"><div class="box" style="position:absolute;left:30px;right:40px;top:10px;bottom:20px;aspect-ratio:2/1;background:red"></div></div>',[[0,0,350,280],[30,10,280,140]]),
    'abspos-does-not-drive-container-in-flow-height':('<div class="box" style="position:relative;width:320px;background:silver"><div class="box" style="position:absolute;left:90px;right:0;top:0;bottom:0;height:50%;aspect-ratio:2/1;background:red"></div><div class="box" style="width:80px;height:100px;background:blue"></div></div>',[[0,0,320,100],[90,0,100,50],[0,0,80,100]]),
    'abspos-with-border-box-preserves-authored-box-ratio':('<style>#bordered{border:2px solid black}</style><div id="bordered" class="box" style="position:absolute;left:20px;top:10px;width:100px;padding:10px 5px;box-sizing:border-box;aspect-ratio:2/1;background:red"></div>',[[20,10,100,50]]),
    'abspos-static-child-origin-after-separated-margins':('<div class="box" style="width:55px;height:30px;margin:0 0 12px;background:silver"></div><div class="box" style="position:absolute;height:20px;aspect-ratio:2/1;background:red"></div><div class="box" style="width:45px;height:25px;background:blue"></div>',[[0,0,55,30],[0,42,40,20],[0,42,45,25]]),
    'abspos-percentage-basis-uses-parent-padding-box-not-inset-space':('<div class="box" style="position:relative;width:200px;height:100px;padding:10px;border:3px solid black;background:silver"><div class="box" style="position:absolute;left:12px;right:20px;bottom:15px;width:50%;aspect-ratio:2/1;background:red"></div></div>',[[0,0,226,126],[15,53,110,55]]),
    'abspos-overflow-block-size-independent-of-inset-space':('<div class="box" style="position:relative;width:200px;height:28px;background:silver"><div class="box" style="position:absolute;left:20px;right:30px;top:5px;bottom:5px;aspect-ratio:3/2;background:red"></div></div>',[[0,0,200,28],[20,5,150,100]]),
}
neg={
    'abspos-cyclic-subtree-auto-minimum':'<div style="position:absolute;left:10px;top:20px;height:50px;aspect-ratio:1/1;background:red"><div style="width:200px;height:10px;background:blue"></div></div>',
    'fixed-position-ratio-not-implicitly-promoted':'<div style="position:fixed;left:10px;top:20px;height:50px;aspect-ratio:1/1;background:red"></div>',
    'abspos-fractional-geometry-not-mistaken-for-integer':'<div style="position:absolute;left:10px;top:20px;height:61px;aspect-ratio:1/2;background:red"></div>',
    'abspos-auto-inline-and-block-no-definite-axis':'<div style="position:absolute;left:10px;top:20px;aspect-ratio:1/2;padding:10px;background:red"></div>',
}
report={'authored':{},'negative':{}}
with sync_playwright() as pw:
    ch=pw.chromium.launch(executable_path=str(CHROME),chromium_sandbox=True,args=['--disable-background-networking','--host-resolver-rules=MAP * ~NOTFOUND'])
    for name,(markup,expected) in holdouts.items():
        raw=document(markup); path=name+'.html'
        c=chromium(ch,raw,path,'.box');r=native(cand,raw,path)
        print(name,c,r,flush=True)
        assert c['geometry']==expected,(name,expected,c)
        assert r.get('rgb')==c['rgb'],(name,c,r)
        report['authored'][name]={'sha':sha(raw),'chromium':c,'candidate':r,'baseline':native(base,raw,path)}
for name,markup in neg.items():
    raw=document(markup);r=native(cand,raw,name+'.html')
    assert r['status']=='refused',(name,r)
    report['negative'][name]=r
(d/'authored-abs.json').write_text(json.dumps(report,indent=2,sort_keys=True)+'\n')
