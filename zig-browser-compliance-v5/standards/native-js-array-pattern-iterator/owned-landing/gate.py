"""Installed exact passive Serif landing gate; no build, no fixture mutation for the positive."""
from pathlib import Path
import argparse,json,re,resource,subprocess
import pinned_landing as m
D=Path(__file__).resolve().parent
INPUT=D/'fixture/reference-envelope.json'
REFERENCE_SHA='8e1aba04898bdd7053d68c98be4511fead682e7d0501f1069e651ce49ffd49f3'
PIN='9caef765d2e891c10dd73658894f01e660fe0c1c83e0bda7d6edf561d8f623d4'
def limits():
 resource.setrlimit(resource.RLIMIT_STACK,(8192*1024,8192*1024))
def finish(p):
 p.stdin.close()
 assert p.wait(timeout=10)==0 and not p.stderr.read()
def first_args(exe,port,font,passive_first=False):
 argv=m.args(exe,port)
 if passive_first:
  assert argv[3]==m.A;argv[3]=m.B
  own=argv.index('--owned-classic-route')
  passive=argv.index('--owned-static-route')
  argv=argv[:own]+argv[passive:]+argv[own:passive]
 if font:argv+=['--owned-passive-default-serif',str(font)]
 return argv
def direct(exe,font):
 with m.serve() as (port,wires):
  p=subprocess.run(first_args(exe,port,font,True),input=b'',capture_output=True,timeout=9,preexec_fn=limits)
  assert wires==[['GET',m.B],['GET',m.BS]],wires
  data=json.loads(p.stdout) if p.stdout else None
  return {'status':p.returncode,'stderr':p.stderr.decode().strip(),'wire':wires,'data':data}
def click(exe,font,expect):
 with m.serve() as (port,wires),subprocess.Popen(first_args(exe,port,font),stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.PIPE,preexec_fn=limits) as p:
  initial=m.receive(p)
  assert wires==[['GET',m.A],['GET',m.AS],['GET',m.AJ]]
  w0=list(wires);wires.clear()
  point=expect['point']
  assert m.rendered_link(initial)==expect['first']
  landed=m.command(p,initial,'click',**point)
  w1=list(wires);wires.clear()
  assert w1==[['GET',m.B],['GET',m.BS]]
  now=m.receive(p,{'command':'current'})
  if font:
   assert 'error' not in landed and landed['revision']==initial['revision']+1
   assert m.rendered_link(landed)==expect['landed'] and now==landed
   # First pixel past the authentic right edge is not a navigation hit.
   r=landed['frame']['actions'][0]['rect']
   miss=m.command(p,landed,'click',x=r['x']+r['width'],y=r['y'])
   assert miss=={'error':'NoNavigationHit','revision':landed['revision'],'path':m.B} and not wires,miss
   back=m.command(p,landed,'back')
   assert m.rendered_link(back)==expect['first'] and wires==[['GET',m.A],['GET',m.AS],['GET',m.AJ]],wires
   back_wire=list(wires);wires.clear()
   forward=m.command(p,back,'forward')
   assert m.rendered_link(forward)==expect['landed'] and wires==[['GET',m.B],['GET',m.BS]],wires
   forward_wire=list(wires);wires.clear()
  else:
   assert landed=={'error':'InvalidMetrics','path':m.A,'revision':initial['revision']},landed
   assert now==initial
   miss=back=forward=None
   back_wire=forward_wire=[]
  finish(p)
  return {'initial_raw':initial,'landed_raw':landed,'start':w0,'landing':w1,'miss':miss,'back':back,'forward':forward,'back_wire':back_wire,'forward_wire':forward_wire}
def wrong_font(exe):
 with m.serve() as (port,wires):
  p=subprocess.run(first_args(exe,port,m.F),input=b'',capture_output=True,timeout=9,preexec_fn=limits)
  assert p.returncode and not p.stdout and not wires and b'TrustedFontIdentityMismatch' in p.stderr
  return p.stderr.decode().strip()
def altered_document(exe,font,original):
 old=m.FROZEN[m.B]
 try:
  with m.serve() as (port,wires),subprocess.Popen(first_args(exe,port,font),stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.PIPE,preexec_fn=limits) as p:
   first=m.receive(p)
   assert wires==[['GET',m.A],['GET',m.AS],['GET',m.AJ]]
   wires.clear()
   m.FROZEN[m.B]=(old[0],old[1]+b'<!-- wrong body digest -->')
   result=m.command(p,first,'click',**original['point'])
   assert result=={'error':'InvalidOwnedJourneyDocument','revision':first['revision'],'path':m.A}
   assert wires==[['GET',m.B]] and m.receive(p,{'command':'current'})==first
   finish(p)
   return {'result':result,'wire':list(wires)}
 finally:
  m.FROZEN[m.B]=old
def altered_landing(exe,font,original,mode):
 with m.serve() as (port,wires):
  argv=first_args(exe,port,font)
  old=m.FROZEN[m.BS]
  active=m.FROZEN[m.A]
  # Preserve original pin in argv for tamper; author and pin true controls separately.
  raw=old[1].replace(b'}',{ 'tamper':b';font-family:monospace}', 'explicit-noto':b';font-family:"Noto Sans"}',
        'explicit-serif':b';font-family:serif}', 'overflow':b';width:100px}', 'width-control':b';width:260px;font-family:"Noto Sans"}'}[mode])
  m.FROZEN[m.BS]=(old[0],raw)
  try:
   if mode!='tamper':
    at=argv.index('--owned-static-route')
    argv[at+4]=m.pin(m.BS)
   with subprocess.Popen(argv,stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.PIPE,preexec_fn=limits) as p:
    initial=m.receive(p)
    assert m.rendered_link(initial)==original['first'] and wires==[['GET',m.A],['GET',m.AS],['GET',m.AJ]]
    wires.clear()
    output=m.command(p,initial,'click',**original['point'])
    assert wires==[['GET',m.B],['GET',m.BS]]
    if mode=='width-control':
     assert 'error' not in output and output['path']==m.B
    else:
     assert 'error' in output and output['path']==m.A and output['revision']==initial['revision'],output
     assert m.receive(p,{'command':'current'})==initial
     expected={'tamper':'InvalidOwnedJourneyStylesheet','explicit-noto':'InvalidMetrics','explicit-serif':'UnsupportedFontFamilyMetrics','overflow':'InvalidMetrics'}
     if mode in expected:assert output['error']==expected[mode],output
    finish(p)
    return {'result':output,'body_pin':m.pin(m.B),'style_pin':m.pin(m.BS),'wire':list(wires)}
  finally:
   m.FROZEN[m.BS]=old
   assert m.FROZEN[m.A]==active
def malformed_or_mixed(exe,font,original,mode):
 old_html=m.FROZEN[m.B];old_css=m.FROZEN[m.BS]
 if mode=='mixed':
  html=old_html[1].replace(b'</body>',b'<p>Default old font</p><p class="named">Explicit generic</p></body>')
  css=old_css[1]+b'p{display:block;width:205px;height:30px;margin:0;color:#224466}.named{font-family:sans-serif}'
 elif mode=='multiple':
  html=old_html[1].replace(b'</body>',b'<a id="second" href="index.html">Another default</a></body>')
  css=old_css[1]
 elif mode=='split-source':
  html=old_html[1].replace(b'Iterator completed',b'Iter<span>ator</span> completed')
  css=old_css[1]
 else:raise ValueError(mode)
 assert html!=old_html[1]
 m.FROZEN[m.B]=(old_html[0],html);m.FROZEN[m.BS]=(old_css[0],css)
 try:
  with m.serve() as (port,wires),subprocess.Popen(first_args(exe,port,font),stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.PIPE,preexec_fn=limits) as p:
   first=m.receive(p)
   assert m.rendered_link(first)==original['first'] and wires==[['GET',m.A],['GET',m.AS],['GET',m.AJ]]
   wires.clear()
   outcome=m.command(p,first,'click',**original['point'])
   assert wires==[['GET',m.B],['GET',m.BS]]
   if mode=='mixed':
    assert 'error' not in outcome and m.rendered_link(outcome)==original['landed']
    rows=structural(outcome)
    lead,rest=[r for r in rows if float(r[2])==22],[r for r in rows if float(r[2])>42]
    assert lead and rest and all(not r[0].startswith('nt1-') for r in lead) and all(r[0].startswith('nt1-') for r in rest)
   else:
    assert outcome['path']==m.A and outcome.get('error') and outcome['revision']==first['revision'],outcome
    assert m.receive(p,{'command':'current'})==first
   finish(p)
   return {'result':outcome,'wire':list(wires),'body_pin':m.pin(m.B),'style_pin':m.pin(m.BS)}
 finally:
  m.FROZEN[m.B]=old_html;m.FROZEN[m.BS]=old_css
def missing_font(exe):
 filename=D/'absent-passive-font.ttf';assert not filename.exists()
 with m.serve() as (port,wires):
  p=subprocess.run(first_args(exe,port,filename),input=b'',capture_output=True,timeout=9,preexec_fn=limits)
  assert p.returncode and not p.stdout and not wires and b'FileNotFound' in p.stderr
  return p.stderr.decode().strip()
def structural(frame):
 svg=frame['frame']['svg']
 return re.findall(r'<use data-kind="trusted-glyph" href="#([^"]+)" transform="translate\((\S+) (\S+)\) scale\((\S+) (\S+)\)"',svg)
def main():
 args=argparse.ArgumentParser(description=__doc__)
 args.add_argument('--native',type=Path,required=True)
 args.add_argument('--native-sha',required=True)
 args.add_argument('--serif',type=Path,required=True)
 args.add_argument('--noto',type=Path,default=m.F)
 args.add_argument('--out',type=Path,required=True)
 args=args.parse_args();exe=args.native;font=args.serif
 m.F=args.noto.resolve();assert m.digest(m.F.read_bytes())==m.NOTO_SHA
 assert m.digest(exe.read_bytes())==args.native_sha
 assert m.digest(font.read_bytes())==PIN
 raw=INPUT.read_bytes(); assert m.digest(raw)==REFERENCE_SHA
 source=json.loads(raw)['chromium']
 no_lease=click(exe,None,source);opt=click(exe,font,source)
 assert opt['initial_raw']==no_lease['initial_raw']
 passive=direct(exe,font);ordinary=direct(exe,None)
 assert ordinary['status'] and ordinary['data'] is None and ordinary['stderr'].endswith('InvalidMetrics')
 assert passive['status']==0 and m.rendered_link(passive['data'])==source['landed']
 assert passive['data']['frame']==opt['landed_raw']['frame']
 glyphs=structural(opt['landed_raw'])
 assert len(glyphs)==len(source['landed']['link'][0].replace(' ','')),glyphs
 assert len(set(row[2] for row in glyphs))==1 and all(float(y)==22 for _,_,y,_,_ in glyphs),glyphs
 # Existing trusted representation scales each stock design unit as 1/(2*UPEM).
 assert all(float(s)==16/(2*2048) for _,_,_,s,_ in glyphs),glyphs
 negatives={k:altered_landing(exe,font,source,k) for k in ('tamper','explicit-noto','explicit-serif','overflow')}
 easy0=altered_landing(exe,None,source,'width-control')
 easy1=altered_landing(exe,font,source,'width-control')
 assert easy0==easy1
 result={'native_sha':args.native_sha,'font_sha':PIN,'admitted_original_pins':m.PINS,
         'reference':source,'unconfigured_original':no_lease,'configured_original':opt,'direct_without':ordinary,
         'direct_with':passive,'true_serif_glyph_transforms':glyphs,'negative_controls':negatives,
         'wrong_font':wrong_font(exe),'missing_font':missing_font(exe),'wrong_document':altered_document(exe,font,source),'unchanged_explicit_style':easy1,'mixed_and_malformed':{k:malformed_or_mixed(exe,font,source,k) for k in ('mixed','multiple','split-source')},'credited_wpt':False}
 args.out.write_text(json.dumps(result,indent=2)+'\n')
 print(m.digest(args.out.read_bytes()))
if __name__=='__main__':
 main()
