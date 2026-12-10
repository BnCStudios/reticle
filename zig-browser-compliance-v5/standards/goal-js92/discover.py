from pathlib import Path
import subprocess as sp,gzip,json,sys,re,collections,os,hashlib
h=Path(__file__).resolve().parent
root=Path(sys.argv[1]); repo=root/'wide-test262-source'; pin='169bb1606b2fa39589677883e833eb5ebf210cd9'
prior=set(json.loads(gzip.decompress((h/'prior.json.gz').read_bytes()))['verified_paths'])
g=['git','-C',str(repo)]; env={**os.environ,'GIT_NO_LAZY_FETCH':'1'}
scopes=('test/built-ins/Symbol','test/built-ins/Reflect','test/built-ins/Object','test/built-ins/JSON','test/built-ins/String','test/built-ins/Map','test/built-ins/Set','test/language/expressions/coalesce','test/language/expressions/logical-assignment')
ids=[]; rejects=collections.Counter()
for row in sp.check_output([*g,'ls-tree','-r','-z',pin,*scopes],env=env).split(b'\x00'):
 if not row:continue
 head,_,encoded=row.partition(b'\t'); f=encoded.decode(); oid=head.split()[-1]
 if f in prior: rejects['already-credited']+=1;continue
 if not f.endswith('.js') or f.endswith('_FIXTURE.js'):rejects['helper-file']+=1;continue
 raw=sp.check_output([*g,'cat-file','blob',oid],env=env)
 if len(raw)>7900: rejects['source-limit']+=1;continue
 assert hashlib.sha1(b'blob '+str(len(raw)).encode()+b'\x00'+raw).hexdigest().encode()==oid
 text=raw.decode('utf-8'); meta,body=text.split('---*/',1)
 body=re.sub(r'(?m)//.*$','',body)
 if not f.startswith('test/built-ins/Symbol/') and not re.search(r'\bSymbol\b',body):rejects['unrelated']+=1;continue
 if any(x in f.lower() for x in ('stress','exploit','crash','oom','giant')):rejects['outside-safe-scope']+=1;continue
 if '$262' in body or re.search(r'\b(SharedArrayBuffer|Atomics|Proxy|Function|RegExp|Date|Temporal|fetch|Worker|XMLHttpRequest|document|window|import|Intl|WebAssembly)\b',body):
  rejects['outside-closed-realm']+=1;continue
 flags=re.search(r'(?m)^flags:\s*\[([^\]]*)\]',meta)
 if flags and flags[1] not in ('onlyStrict','noStrict'): rejects['async-module-etc']+=1;continue
 inc=re.search(r'(?m)^includes:\s*\[([^\]]*)\]',meta)
 if inc and not set(inc[1].split(', '))<={'propertyHelper.js','isConstructor.js','compareArray.js'}:rejects['helper']+=1;continue
 if re.search(r'\b(eval|Function|Proxy|fetch|Worker|XMLHttpRequest|document|window|import|Intl|WebAssembly|SharedArrayBuffer)\b',body):rejects['outside-closed-realm']+=1;continue
 if re.search(r'(?m)^negative:',meta):
  if not re.search(r'(?m)^negative:\s*\n\s*phase: parse\s*\n\s*type: SyntaxError',meta) or '$DONOTEVALUATE();' not in body:rejects['unsupported-negative-contract']+=1;continue
 elif not re.search(r'\b(?:assert\s*\(|assert\.|compareArray\s*\(|verifyProperty\s*\(|throw\s+new\s+Test262Error\b)',body):rejects['no-proof']+=1;continue
 ids.append(f)
(h/'reviewed.txt').write_text('\n'.join(sorted(ids))+'\n')
print( len(ids),rejects )
