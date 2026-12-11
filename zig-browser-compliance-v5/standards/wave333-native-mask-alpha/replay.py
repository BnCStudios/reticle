"""Compare actual native standalone SVG-mask CLI frames to pinned reference RGB."""
import hashlib
import json
from pathlib import Path
import subprocess
import sys
import tempfile
from PIL import Image

directory = Path(__file__).resolve().parent
binary = Path(sys.argv[1]).resolve()
sha = lambda contents: hashlib.sha256(contents).hexdigest()
reference = {row['name']: row for row in json.loads((directory/'chromium-reference.json').read_bytes())}
results = []
for fixture in ('opaque', 'luminance', 'alpha', 'masked-consumer',
                'colored-source', 'clip-held', 'group-held'):
    html = (directory/(fixture+'.html')).read_bytes()
    with tempfile.TemporaryDirectory() as scratch:
        run = subprocess.run([str(binary), 'snapshot', '--certify-static',
                              '--fixed-first-frame', '--standards-body-flow',
                              '--viewport', '96', '68'], input=html,
                             capture_output=True, cwd=scratch, timeout=15)
        row = {'fixture':fixture, 'html_sha256':sha(html), 'exit':run.returncode}
        if fixture not in reference:
            assert run.returncode==1 and not run.stdout, (fixture,run.returncode,run.stderr)
            row['stdout_bytes'] = 0
            row['refusal'] = run.stderr.decode().strip().splitlines()[-1]
        else:
            assert run.returncode==0, (fixture, run.stderr)
            snapshot=json.loads(run.stdout)
            assert snapshot['certificate']['document_sha256']==sha(html)
            assert 'native-integral-svg-mask' in snapshot['svg']
            a,b=Path(scratch)/'frame.svg',Path(scratch)/'frame.png'
            a.write_text(snapshot['svg'])
            subprocess.run(['/usr/bin/inkscape',str(a),'--batch-process','--export-area-page',
                          '--export-type=png',f'--export-filename={b}'],check=True,
                           stdout=subprocess.DEVNULL,stderr=subprocess.PIPE,timeout=15)
            im=Image.open(b).convert('RGB')
            digest=sha(im.tobytes())
            assert im.size==(96,68) and digest==reference[fixture]['sha'], (fixture,digest,im.size)
            row.update(rgb_sha256=digest,exact_pixels=im.width*im.height)
        results.append(row)
print(json.dumps({'renderer_sha256':sha(binary.read_bytes()), 'pinned_chromium_sha256':
    'b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614','results':results},indent=2))
