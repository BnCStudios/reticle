#!/usr/bin/env python3
"""Check only stock Chromium's parsing of a bounded exact vendor pseudo roster."""
import argparse,hashlib,json
from pathlib import Path
from playwright.sync_api import sync_playwright
p=argparse.ArgumentParser(description=__doc__)
p.add_argument('--chromium',type=Path,required=True)
a=p.parse_args()
chrome=a.chromium.resolve(strict=True)
sha=hashlib.sha256(chrome.read_bytes()).hexdigest()
assert sha=='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
ps=['::-moz-color-swatch','::-moz-range-thumb','::-moz-range-track','::-webkit-color-swatch',
    '::-webkit-color-swatch-wrapper','::-webkit-slider-thumb','::-webkit-slider-runnable-track',
    '::-ms-thumb','::file-selector-button','::-webkit-file-upload-button','::placeholder',
    '::-moz-placeholder','::-webkit-input-placeholder','::-webkit-date-and-time-value','::-webkit-datetime-edit']
script="""pseudos => Object.fromEntries(pseudos.map(p => {
  const selector = "input"+p;
  const keeps = s => {
    const sheet = new CSSStyleSheet();
    sheet.replaceSync(s+" { color: rgb(1, 2, 3) }");
    return sheet.cssRules.length > 0;
  };
  return [p, {
    supportsSelector:CSS.supports("selector("+selector+")"),
    simpleRetained:keeps(selector),
    inUnforgivingListRetained:keeps("div,"+selector)
  }];
}))"""
with sync_playwright() as p:
    br=p.chromium.launch(executable_path=str(chrome),chromium_sandbox=True)
    ctx=br.new_context(offline=True,java_script_enabled=False,service_workers='block')
    page=ctx.new_page()
    rows=page.evaluate(script,ps)
    br.close()
print(json.dumps(dict(schema=1,chromium_sha256=sha,rows=rows,
    scope="Authored CSSOM fixtures. Stock Chromium only. Selector retention, not paint or WPT score."),indent=2))
