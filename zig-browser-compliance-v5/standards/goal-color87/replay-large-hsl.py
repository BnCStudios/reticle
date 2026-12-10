"""Audit one intact large CSS Color WPT original with a bounded finite table reader."""
from argparse import ArgumentParser
from pathlib import Path
import subprocess,sys
from tempfile import TemporaryDirectory
p=ArgumentParser(description=__doc__)
for k in ['root','standards','native','chromium','output']:p.add_argument('--'+k,type=Path,required=True)
a=p.parse_args(); base=a.standards.resolve()
def edit(s,source,replacement):
 if source not in s:raise ValueError('versioned replay parent changed: '+source)
 return s.replace(source,replacement)
with TemporaryDirectory(prefix='closed-large-color-') as d:
 t=Path(d)
 for name in ['wide_css.py','wide_css_batch_v16.py']:(t/name).symlink_to(base/name)
 for name in ['goal-css47','goal-css48']:(t/name).mkdir()
 path='goal-css47/cssom-exact.py'
 s=edit((base/path).read_text(),'ROOT=S.parents[1]','ROOT=Path('+repr(str(a.root.resolve()))+')')
 (t/path).write_text(s)
 path='goal-css47/computed-opportunity.py'
 # Only this one closed original is ever admitted. All statement validation,
 # pending/helper checks, and fresh actual Chromium execution stay unchanged.
 s=edit((base/path).read_text(),'len(b)>65536','len(b)>524288')
 (t/path).write_text(s)
 path='goal-css48/color-cssom-context-replay.py'
 s=(base/path).read_text()
 for before,after in [
  ('len(out)>20000','len(out)>65536'),
  ('>1200:raise','>5000:raise'),
  ('if rec["type"]!="testharness" or not path.startswith("css/css-color/") or not path.endswith(".html"):continue',
   'if path!="css/css-color/parsing/color-computed-hsl.html":continue'),
 ]:s=edit(s,before,after)
 dest=t/path;dest.write_text(s)
 subprocess.run([sys.executable,'-B',str(dest),'--native',str(a.native.resolve()),'--chromium',str(a.chromium.resolve()),'--output',str(a.output.resolve()),'--details'],check=True)
