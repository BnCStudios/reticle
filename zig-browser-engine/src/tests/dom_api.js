var el = function(id) { return document.getElementById(id); };
var fixture = '<div id="box" class="a b" title="T"><p id="one">One</p><!--note--><p id="two" class="b">Two</p>tail</div><ul id="list"><li>1</li><li name="n">2</li><li>3</li></ul><form id="f" name="ff"><input id="i" name="q"></form>';
function name(n) {
  if (n === document) return '#document';
  if (n.nodeType === 1) return '<' + n.localName + (n.id ? '#' + n.id : '') + '>';
  if (n.nodeType === 3) return JSON.stringify(n.data);
  if (n.nodeType === 8) return '<!--' + n.data + '-->';
  if (n.nodeType === 2) return n.name + '=' + JSON.stringify(n.value);
  return n.nodeName;
}
function show(v) {
  if (typeof v === 'string') return JSON.stringify(v);
  if (v === null || typeof v !== 'object' && typeof v !== 'function') return String(v);
  if (typeof v === 'function') return 'function ' + v.name;
  if (Array.isArray(v)) return '[' + v.map(show).join(', ') + ']';
  if (v instanceof Node) return name(v);
  if (v instanceof NodeList || v instanceof HTMLCollection || v instanceof NamedNodeMap) return v.constructor.name + '(' + Array.from(v, show).join(', ') + ')';
  return Object.prototype.toString.call(v);
}
function run(code) {
  document.body.innerHTML = fixture;
  return run2(() => (0, eval)(code));
}
function run2(f) {
  try { return show(f()); }
  catch (e) { return 'throws ' + (e instanceof DOMException ? 'DOMException ' + e.code + ' ' : '') + e.name + ': ' + e.message; }
}
