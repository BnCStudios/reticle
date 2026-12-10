// Local instrumented WPT adapter; source fixture scripts remain byte-identical.
const wptResults = [];
let current = null;
function assert_equals(got, wanted, detail = '') {
    if (current) current.assertions++;
    if (got !== wanted) throw new Error('assert_equals '+detail+' '+JSON.stringify({got,wanted}));
}
function assert_true(value, detail) { assert_equals(value, true, detail); }
function test(fn, name) {
    const record = {name, assertions:0, snapshots:[], fragments:[], error:null};
    wptResults.push(record);
    const old = current;
    current = record;
    try { fn({add_cleanup(){}}); }
    catch(error) { record.error=String(error); }
    finally { current=old; }
}
function generate_tests(fn, records) { for (const [name,...args] of records) test(() => fn(...args),name); }
const pending = [];
function async_test(fn, name) {
    const record={name,assertions:0,snapshots:[],fragments:[],error:null};
    wptResults.push(record);
    pending.push(new Promise(resolve => {
        const done = () => resolve();
        const spec = {done, step_func_done(callback) {
            return (...args) => {
                const old=current;
                current=record;
                try { callback(...args); }
                catch(error) { record.error=String(error); }
                finally { current=old; done(); }
            };
        }};
        try { fn(spec); }
        catch(error) { record.error=String(error); done(); }
        setTimeout(() => { if (!record.assertions && !record.error) record.error='async test did not complete'; done(); },500);
    }));
}
function serializeInput(element) {
    const rows = [];
    function walk(node, parent) {
        const i = rows.length;
        const kind = ({1:'element',3:'text',4:'text',7:'processing_instruction',8:'comment'})[node.nodeType];
        if (!kind) throw new Error('serializer capture: unsupported node kind '+node.nodeType);
        if (kind === 'element') {
            rows.push({kind,parent, value:node.prefix?node.prefix+':'+node.localName:node.localName, namespace:node.namespaceURI,
                attributes:[...node.attributes].map(a=>({name:a.name,local_name:a.localName,namespace:a.namespaceURI,value:a.value}))});
            const children = node.localName==='template' && node.namespaceURI==='http://www.w3.org/1999/xhtml' ? node.content.childNodes : node.childNodes;
            for (const child of children) walk(child,i);
        } else {
            rows.push({kind,parent,value:node.data,processing_target:kind==='processing_instruction'?node.target:null});
        }
    }
    walk(element,null);
    return {rows,root:0};
}
for (const property of ['innerHTML','outerHTML']) {
    const original = Object.getOwnPropertyDescriptor(Element.prototype, property);
    Object.defineProperty(Element.prototype,property,{...original,
        get() {
            const result=original.get.call(this);
            if (current) current.snapshots.push({mode:property==='innerHTML'?'inner':'outer',observed:result,
                scripting:this.ownerDocument.defaultView?'enabled':'disabled', input:serializeInput(this), parseSelector:endToEnd(this)});
            return result;
        },
        set(value) {
            original.set.call(this,value);
            if (current && property==='innerHTML' && currentFragmentTokenizer) current.fragments.push({
                source:value, context:this.localName, scripting:this.ownerDocument.defaultView?'enabled':'disabled'});
        }
    });
}
let currentFragmentTokenizer = false;
let parseSelector = '';
function endToEnd(element) {
    if (parseSelector === 'id' && element.id) return [element.id];
    if (parseSelector === 'test-child' && element.parentElement?.id === 'test') return ['test',String([...element.parentElement.children].indexOf(element))];
    return null;
}
window.addEventListener('load', async () => {
    await Promise.all(pending);
    const host=document.createElement('pre');
    host.id='instrumented-html-wpt-result';
    host.textContent=JSON.stringify(wptResults);
    document.body.appendChild(host);
});
