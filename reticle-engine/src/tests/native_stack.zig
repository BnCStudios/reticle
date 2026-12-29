//! What the engine itself does fits on the native stack above the deepest calls of a page.

const std = @import("std");
const engine_mod = @import("engine");

const BrowserEngine = engine_mod.BrowserEngine;
const testing = std.testing;

/// All our threads have 16 MB: `std.Thread` and `Io.Threaded` give that to those they start, and the
/// linker asks for it for the main thread, on Windows too. Some of it is left for what called the engine.
const smallest_stack = 12 << 20;

const page =
    \\<!doctype html><html><body><div id=top></div><div id=target></div><script>
    \\const levels = n => '<div class=a>'.repeat(n) + 'x' + '</div>'.repeat(n), top_ = document.getElementById('top'), target = document.getElementById('target');
    \\top_.innerHTML = levels(240); let nest = [1]; for (let i = 0; i < 60; i++) nest = i % 2 ? [nest] : { nest };
    \\const sheet = document.createElement('style'); document.head.append(sheet);
    \\const inside = css => { sheet.textContent = css + '#top{width:' + Math.random() * 300 + 'px}'; const is = top_.offsetHeight >= 0 && top_.querySelector('.a').getBoundingClientRect().width >= 0; sheet.textContent = ''; return is; };
    \\// Each calls `next` through native code.
    \\const ways = {
    \\  getter: next => ({ get x() { next(); } }).x,
    \\  sort: next => [1, 2].sort(() => (next(), 0)),
    \\  observed: next => new Proxy({}, { get: next }).x,
    \\};
    \\const works = {
    \\  layout: () => { target.innerHTML = levels(230); target.style.cssText = 'display:flex;width:' + Math.random() * 500 + 'px'; return target.offsetHeight >= 0; },
    \\  flex: () => inside('.a{display:flex;flex-wrap:wrap}'),
    \\  column: () => inside('.a{display:flex;flex-direction:column;height:50%}'),
    \\  grid: () => inside('.a{display:grid;grid-template-columns:auto min-content}'),
    \\  inlineBlocks: () => inside('.a{display:inline-block}'),
    \\  floats: () => inside('.a{float:left;writing-mode:vertical-rl}'),
    \\  placed: () => inside('.a{position:absolute;inset:0;overflow:auto}'),
    \\  cells: () => inside('.a{display:table-cell}'),
    \\  tables: () => { target.innerHTML = '<table><tr><td>'.repeat(60) + 'x'; return target.offsetHeight >= 0; },
    \\  inline: () => { target.innerHTML = '<span>'.repeat(230) + 'x'; return target.offsetHeight >= 0; },
    \\  markup: () => top_.outerHTML.length > 1000 && new XMLSerializer().serializeToString(top_).length > 1000,
    \\  parser: () => new DOMParser().parseFromString('<b><i>'.repeat(100), 'text/html').body.childNodes.length > 0,
    \\  xml: () => new DOMParser().parseFromString('<a>'.repeat(200) + '</a>'.repeat(200), 'text/xml').documentElement !== null,
    \\  svg: () => { target.innerHTML = '<svg>' + '<g>'.repeat(200) + '<rect width=5 height=5 />'; return target.firstChild.getBoundingClientRect().width > 0; },
    \\  clone: () => top_.cloneNode(true).textContent === 'x' && document.importNode(top_, true).innerText === 'x',
    \\  selectors: () => top_.querySelectorAll('div div div > .a:not(.b .c):is(div .a, .b)').length > 0,
    \\  styles: () => { const s = document.createElement('style'); s.textContent = '@media all{'.repeat(200) + '.a{color:red}' + '}'.repeat(200) + '.a{width:' + 'calc('.repeat(200) + '1px' + ')'.repeat(201) + '}' + '.a{'.repeat(200); document.head.append(s); return getComputedStyle(top_.firstChild).display === 'block' && s.sheet.cssRules.length > 0; },
    \\  variables: () => { for (let i = 0; i < 60; i++) target.style.setProperty('--v' + i, 'var(--v' + (i + 1) + ')'); target.style.width = 'var(--v0, 1px)'; return target.offsetWidth >= 0; },
    \\  bubbling: () => { let n = 0; let at = top_; while (at.firstElementChild) at = at.firstElementChild; const count = () => n++; top_.addEventListener('y', count, true); at.dispatchEvent(new Event('y', { bubbles: true })); top_.removeEventListener('y', count, true); return n === 1; },
    \\  values: () => JSON.stringify(nest).length > 60 && JSON.stringify(structuredClone(nest)).length > 60 && JSON.parse('['.repeat(60) + ']'.repeat(60)).length === 1,
    \\  code: () => new Function('return ' + '['.repeat(60) + ']'.repeat(60))().length === 1 && /^(((a|b)*c)*d)*$/.test('abc'.repeat(300) + 'd'),
    \\  frame: () => { const f = document.createElement('iframe'); f.srcdoc = levels(200); document.body.append(f); f.remove(); return true; },
    \\  writing: () => { const d = document.implementation.createHTMLDocument(''); d.body.innerHTML = levels(200); d.adoptNode(top_.cloneNode(true)); d.body.normalize(); return d.body.textContent === 'x'; },
    \\};
    \\function atTheEnd(way, work) {
    \\  let done = 'never', depth = 0;
    \\  const next = () => {
    \\    depth++;
    \\    try { ways[way](next); } catch (e) {
    \\      if (!(e instanceof RangeError)) throw e;
    \\      // The innermost calls may have too little left even for this.
    \\      if (done !== true) try { done = works[work](); } catch (again) { done = String(again); }
    \\      throw e;
    \\    }
    \\  };
    \\  try { next(); } catch (e) {}
    \\  return depth > 20 ? done : 'only ' + depth;
    \\}
    \\</script></body></html>
;

fn run(failed: *?anyerror) void {
    failed.* = if (tryAll()) |_| null else |err| err;
}

fn tryAll() !void {
    var limits: engine_mod.EngineLimits = .{};
    limits.js.max_instructions = 2_000_000_000;
    var engine = try BrowserEngine.init(testing.allocator, .{ .viewport_width = 320, .viewport_height = 240, .limits = limits });
    defer engine.deinit();
    try engine.navigateHtml("https://deep.example/", page);
    const ways = (try engine.evalJs("Object.keys(ways).length")).number;
    const works = (try engine.evalJs("Object.keys(works).length")).number;
    var wrong: usize = 0;
    for (0..@trunc(ways)) |way| for (0..@trunc(works)) |work| {
        var buf: [200]u8 = undefined;
        const got = try engine.evalJs(try std.fmt.bufPrint(&buf, "var w = Object.keys(ways)[{d}], k = Object.keys(works)[{d}], r = atTheEnd(w, k); r === true ? '' : w + ' ' + k + ': ' + r", .{ way, work }));
        const text = (try engine.state.js.inner.valueToString(got)).bytes;
        if (text.len > 0) std.debug.print("{s}\n", .{text});
        wrong += @intFromBool(text.len > 0);
    };
    try testing.expectEqual(0, wrong);
}

test "what the engine does fits above the deepest calls on the smallest stack" {
    var failed: ?anyerror = null;
    const thread = try std.Thread.spawn(.{ .stack_size = smallest_stack }, run, .{&failed});
    thread.join();
    if (failed) |err| return err;
}
