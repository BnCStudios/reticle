"""Compare the exact nine retained parser-only WPT boundaries, without executing them."""
import argparse
from concurrent.futures import ThreadPoolExecutor
import hashlib
from html.parser import HTMLParser
import json
from pathlib import Path
import re
import subprocess
from tempfile import TemporaryDirectory

CHROME_SHA = 'b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
OLD_LEDGER_SHA = '9f1100ed107238c3de73ed00a5b42d3a5fba3c348a03136473ca642e81735e86'
PIN = '87fa1c988337be8a0629c8f78d7a89c8d29d8c32'
CHROMIUM_DRIVER = """
const d = new DOMParser();
const describe = (doc) => {
  const rows = [];
  function walk(node, depth) {
    const pad = '| ' + ' '.repeat(depth);
    if (node.nodeType === 10) {
      if (node.publicId || node.systemId) throw new Error('unexpected external identifier');
      rows.push(pad + '<!DOCTYPE ' + node.name + '>');
    } else if (node.nodeType === 8) {
      rows.push(pad + '<!-- ' + node.data + ' -->');
    } else if (node.nodeType === 3) {
      rows.push(pad + '"' + node.data + '"');
    } else if (node.nodeType === 1) {
      if (node.namespaceURI !== 'http://www.w3.org/1999/xhtml') throw new Error('unexpected namespace');
      rows.push(pad + '<' + node.localName + '>');
      for (const a of [...node.attributes].sort((a,b) => a.name < b.name ? -1 : Number(a.name > b.name))) {
        rows.push(pad + '  ' + a.name + '="' + a.value + '"');
      }
      if (node.localName === 'template') {
        rows.push(pad + '  content');
        for (const child of node.content.childNodes) walk(child, depth+4);
      } else {
        for (const child of node.childNodes) walk(child, depth+2);
      }
    } else throw new Error('unexpected node type ' + node.nodeType);
  }
  for (const child of doc.childNodes) walk(child, 0);
  return rows.join('\\n');
};
const outputs = inputs.map(([id, source]) => [id, describe(d.parseFromString(source, 'text/html'))]);
document.getElementById('proof').textContent = JSON.stringify(outputs);
"""

def sha(data):
    return hashlib.sha256(data).hexdigest()

class Evidence(HTMLParser):
    def __init__(self):
        super().__init__()
        self.capture = False
        self.out = ''

    def handle_starttag(self, tag, attrs):
        if tag == 'pre' and dict(attrs).get('id') == 'proof':
            self.capture = True

    def handle_endtag(self, tag):
        if tag == 'pre':
            self.capture = False

    def handle_data(self, data):
        if self.capture:
            self.out += data

def tree_chromium(chromium, cases):
    with TemporaryDirectory(prefix='html82-inert-') as d:
        box = Path(d)
        inputs = json.dumps(cases, ensure_ascii=True).replace('<', '\\u003c')
        page = box / 'owned.html'
        page.write_text('<!doctype html><meta charset=utf-8>'
                        '<meta http-equiv="Content-Security-Policy" content="default-src \'none\'; script-src \'unsafe-inline\'">'
                        '<pre id=proof></pre><script>const inputs=' + inputs + ';\n' + CHROMIUM_DRIVER + '</script>')
        run = subprocess.run([chromium, '--headless', '--dump-dom', '--disable-background-networking',
                              '--no-first-run', '--disable-sync', '--host-resolver-rules=MAP * ~NOTFOUND',
                              '--user-data-dir='+str(box/'profile'), page.as_uri()],
                             capture_output=True, check=True, timeout=30)
    evidence = Evidence()
    evidence.feed(run.stdout.decode())
    return dict(json.loads(evidence.out))

def tree_native(observed):
    obs = observed['observation']
    rows = obs['rows']
    d = obs['doctype']
    depth, output = [], []
    for i, n in enumerate(rows):
        if d is not None and i == d['preceding_metadata']:
            assert not d['public_id'] and not d['system_id']
            output.append('| <!DOCTYPE ' + d['name'] + '>')
        parent = n['parent']
        nd = 0 if parent is None else depth[parent] + (4 if rows[parent]['value'] == 'template' and rows[parent]['kind'] == 'element' else 2)
        depth.append(nd)
        pad = '| ' + ' ' * nd
        if n['kind'] == 'element':
            assert n['namespace'] == 'http://www.w3.org/1999/xhtml'
            output.append(pad+'<'+n['value']+'>')
            for attr in sorted(n['attributes'], key=lambda a: a['name']):
                output.append(pad+'  '+attr['name']+'="'+attr['value']+'"')
            if n['value'] == 'template':
                output.append(pad+'  content')
        elif n['kind'] == 'text':
            output.append(pad+'"'+n['value']+'"')
        elif n['kind'] == 'comment':
            output.append(pad+'<!-- '+n['value']+' -->')
        else:
            raise AssertionError(n)
    return '\n'.join(output)

def cli(bin, args, data):
    result = subprocess.run([bin, *args], input=data, capture_output=True, timeout=15)
    return [result.returncode, result.stdout, result.stderr]

def verify(args):
    ledger_raw = args.ledger.read_bytes()
    assert sha(ledger_raw) == OLD_LEDGER_SHA
    ledger = json.loads(ledger_raw)
    assert ledger['revision'] == PIN
    assert sha(args.chromium.read_bytes()) == CHROME_SHA
    manifest = json.loads(args.blobs.read_bytes())
    cases = []
    for name, blob in sorted(manifest.items()):
        raw = (args.wpt / name).read_bytes()
        assert hashlib.sha1(b'blob ' + str(len(raw)).encode() + b'\0' + raw).hexdigest() == blob
        for i, row in enumerate(re.split(rb'(?m)^#data\r?\n', raw)[1:], 1):
            body = re.split(rb'(?m)^#(?:errors|new-errors|script-on|script-off|document-fragment|document)\s*$', row, maxsplit=1)[0]
            assert not body or body.endswith(b'\n')
            body = body[:-1]
            commands = [['snapshot'], ['snapshot-dom'], ['snapshot-strict'], ['snapshot-parse-scripting-enabled'], ['snapshot-parse-inert']]
            frag = re.search(rb'(?m)^#document-fragment\n([^\n]+)\n', row)
            if frag:
                terms = frag[1].decode().split()
                context = terms if len(terms) == 2 else ['html', *terms]
                commands += [['snapshot-fragment', *context], ['snapshot-fragment-template-contents', *context]]
            cases.append((name+f':{i:04d}', body, commands, row))
    assert len(manifest) == 62 and len(cases) == 1973

    subset = {k: v['source_sha256'] for k,v in ledger['uncredited_by_id'].items() if v['disposition'] == 'outside_offline_parser_envelope'}
    selected = []
    for id, body, _, row in cases:
        if id not in subset:
            continue
        assert sha(body) == subset[id]
        assert not re.search(rb'(?m)^#(?:document-fragment|script-on)', row)
        # Reviewed original examples only. Nothing is admitted based on a guessed keyword.
        selected.append((id, body, row.split(b'\n#document\n', 1)[1].decode().strip()))
    assert len(selected) == len(subset) == 9
    chromium = tree_chromium(args.chromium, [(k, b.decode()) for k,b,_ in selected])
    observations = []
    for id, body, expected in selected:
        code, out, err = cli(args.candidate, ['snapshot-parse-inert'], body)
        assert code == 0 and not err
        native = tree_native(json.loads(out))
        row = {'id':id, 'source_sha256':sha(body), 'wpt_tree_sha256':sha(expected.encode()),
               'chromium_tree_sha256':sha(chromium[id].encode()), 'zig_tree_sha256':sha(native.encode()),
               'all_match': native == chromium[id] == expected}
        if not row['all_match']:
            row['trees'] = dict(wpt=expected, chromium=chromium[id], zig=native)
        observations.append(row)
    output = {'wpt_revision':PIN, 'chromium_sha256':CHROME_SHA, 'native_sha256':sha(args.candidate.read_bytes()),
              'v81_native_sha256':sha(args.baseline.read_bytes()), 'cases':observations}
    if args.retention:
        def compared(case):
            id, body, commands, _ = case
            results = []
            for argv in commands:
                old = cli(args.baseline, argv, body)
                new = cli(args.candidate, argv, body)
                assert old == new, (id, argv)
                results.append([argv, old[0], sha(old[1]), sha(old[2])])
            return [id, results]
        with ThreadPoolExecutor(10) as pool:
            retained = list(pool.map(compared, cases))
        output['retention'] = {'original_records':len(retained), 'native_invocations':sum(len(c[1]) for c in retained),
                               'identical_result_sha256':sha(json.dumps(retained,sort_keys=True).encode())}
    args.out.write_text(json.dumps(output, indent=2, sort_keys=True)+'\n')
    print(json.dumps(output,indent=2))

if __name__ == '__main__':
    p = argparse.ArgumentParser()
    for kind in ('chromium', 'wpt', 'blobs', 'ledger', 'baseline', 'candidate', 'out'):
        p.add_argument('--'+kind, required=True, type=Path)
    p.add_argument('--retention', action='store_true')
    verify(p.parse_args())
