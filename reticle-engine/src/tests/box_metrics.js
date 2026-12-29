for (const e of document.querySelectorAll('[id]')) window[e.id] = e;
function r(q) { return [q.x, q.y, q.width, q.height].join(' '); }
function at(e, x, y) { const q = e.getBoundingClientRect(); return document.elementFromPoint(q.x + x, q.y + y); }
function show(v) {
  if (Array.isArray(v)) return '[' + v.map(show).join(', ') + ']';
  if (v instanceof Element) return '<' + v.localName + (v.id ? '#' + v.id : '') + '>';
  return typeof v === 'string' ? JSON.stringify(v) : String(v);
}
function run(code) {
  try { return show((0, eval)(code)); }
  catch (e) { return 'throws ' + e.name + ': ' + e.message; }
}
