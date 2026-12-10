const results=[];
let current=null;
function test(fn,name) {
  const row={name:name||'(unnamed)',operations:[],assertions:0,error:null};
  const old=current;
  current=row;
  try { fn(); }
  catch(e) { row.error=String(e); }
  finally { current=old; results.push(row); }
}
function assert_equals(a,b,d='') {
  if (current) current.assertions++;
  if (a!==b) throw Error(d+' actual='+JSON.stringify(a)+' expected='+JSON.stringify(b));
}
function assert_not_equals(a,b,d='') {
  if (current) current.assertions++;
  if (a===b) throw Error(d+' unexpectedly equal');
}
function assert_true(v,d) { assert_equals(v,true,d); }
function assert_false(v,d) { assert_equals(v,false,d); }
function assert_throws_js(type,fn) {
  if (current) current.assertions++;
  try { fn(); }
  catch(e) { if (e instanceof type) return; throw e; }
  throw Error('not thrown');
}
const BrowserDecoder=TextDecoder;
window.TextDecoder=class extends BrowserDecoder {
  constructor(label='utf-8',options) {
    super(label,options);
    this.sourceLabel=label;
  }
  get encoding() {
    const value=super.encoding;
    if (current) current.operations.push({op:'label',label:this.sourceLabel,value});
    return value;
  }
  decode(b,options) {
    const bytes=b===undefined?[]:ArrayBuffer.isView(b)?
      [...new Uint8Array(b.buffer,b.byteOffset,b.byteLength)]:[...new Uint8Array(b)];
    const o={op:'decode',label:this.sourceLabel,bytes,fatal:this.fatal,ignoreBom:this.ignoreBOM,stream:!!options?.stream};
    if (current) current.operations.push(o);
    try { o.value=super.decode(b,options); return o.value; }
    catch(e) { o.exception=e.name; throw e; }
  }
};
