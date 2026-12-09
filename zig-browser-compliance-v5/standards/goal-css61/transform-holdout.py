"""Author inputs to compare CSSOM transform semantics, never contribute WPT credit."""
import argparse,hashlib,itertools,json,subprocess
from pathlib import Path
from playwright.sync_api import sync_playwright

def main():
 p=argparse.ArgumentParser(description=__doc__)
 for flag in ('chromium','native','out'): p.add_argument('--'+flag,type=Path,required=True)
 a=p.parse_args()
 assert hashlib.sha256(a.chromium.read_bytes()).hexdigest()=="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
 declarations=[['width','129px'],['height','72px'],['font-size','17px']]
 transforms=[
  "translate(6px, 1em) rotate(90deg) scale(3, 2)",
  "scale(3, 2) rotate(90deg) translate(6px, 1em)",
  "rotate3d(0, 0, 4, 90deg)", "rotate3d(2, 2, 0, 180deg)",
  "translate3d(4%, -30%, 2em)", "translateX(13%) rotateZ(90deg)",
  "rotate(60deg)", "skew(18deg, -30deg)", "skewY(17deg)",
  "matrix(0.123456789,0,0,0.0000123456789,1234567.123,0)",
  "perspective(0.25px) translateZ(4px)", "perspective(none) scaleZ(3)",
  "matrix3d(2,0,0,0,0,3,0,0,0,0,1,0,4,5,0,1)",
  "matrix(1,2,3,4,5,6) matrix(2,1,4,3,6,5)", "scale(100%, 0.3)",
 ]
 origins={
  "transform-origin":["left 21%", "center bottom -2em","calc(100% - 7px) 90% 1px","center top 0px"],
  "perspective-origin":["bottom 25% right calc(10px + 1em)","10% bottom","-10% bottom","right 17px top -2em", "center center", "0.1px 1.23456789px"],
 }
 scenarios=[('transform',x) for x in transforms]+[(k,v) for k,vs in origins.items() for v in vs]
 ctx={'target_tag':'div','setup':[{'selector':'#target','property':k,'value':v,'inline':False} for k,v in declarations]}
 with sync_playwright() as pw:
  browser=pw.chromium.launch(executable_path=str(a.chromium),headless=True,chromium_sandbox=True,args=['--disable-background-networking','--no-first-run'])
  browser_context=browser.new_context(service_workers='block')
  browser_context.route('**/*',lambda route:route.abort())
  page=browser_context.new_page()
  chrome=page.evaluate("""([styles, cases]) => cases.map(([k,value]) => {
      const el=document.createElement('div'); document.body.append(el);
      for (const [key, val] of styles) el.style.setProperty(key,val);
      el.style.setProperty(k,value);
      const output=getComputedStyle(el).getPropertyValue(k);
      el.style.setProperty(k,output);
      const roundtrip=getComputedStyle(el).getPropertyValue(k);
      el.remove();
      return [output,roundtrip];
  })""",[declarations,scenarios])
  browser.close()
 rows=[]
 for (prop,input_),ref in zip(scenarios,chrome,strict=True):
  req=prop.encode()+b'\0'+input_.encode()+b'\0'+json.dumps(ctx,sort_keys=True).encode()
  r=json.loads(subprocess.run([str(a.native)],input=req,capture_output=True,check=True,timeout=5).stdout)
  rows.append({'property':prop,'input':input_,'chromium':ref,'native':r,'match':[r.get('computed'),r.get('computed_roundtrip')]==ref})
 out={'scope':'authored differential holdout; not WPT credit','matched':sum(r['match'] for r in rows),'results':rows}
 a.out.write_text(json.dumps(out,indent=2,sort_keys=True)+'\n')
 print('authored holdout',out['matched'],'/',len(rows))
 for r in rows:
  if not r['match']:print(r)
if __name__=='__main__':main()
