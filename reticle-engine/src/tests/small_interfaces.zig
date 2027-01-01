//! Slots, options, editing, accessibility attributes and storage as script sees them. The answers are
//! those of Chrome 158.

const std = @import("std");
const engine_mod = @import("engine");

const BrowserEngine = engine_mod.BrowserEngine;
const testing = std.testing;

const page =
    \\<!doctype html><html><body>
    \\<div id=host><b slot=a>1</b>text<i>2</i><b slot=a>3</b></div>
    \\<form id=form><select id=one name=one><option>  A
    \\ B </option><option label=L value=v selected>C</option><optgroup><option disabled>D</option></optgroup></select>
    \\<select id=many name=many multiple><option value=1 selected>x<option value=2>y<option value=3 selected>z</select></form>
    \\<div id=edit contenteditable><p id=in><span id=not contenteditable=false><u id=deep></u></span></p></div>
    \\<script>const $ = id => document.getElementById(id), name = f => { try { return f() } catch (e) { return e.name } };</script></body></html>
;

const cases = [_][2][]const u8{
    // Slots
    .{ "const root = $('host').attachShadow({ mode: 'open' }); root.innerHTML = '<slot name=a></slot><slot><em>unused</em></slot><slot name=none><em>f</em><!-- --></slot>'; var [a, rest, none] = root.children; a.assignedNodes().map(n => n.textContent).join()", "1,3" },
    .{ "rest.assignedNodes().map(n => n.nodeName).join()", "#text,I" },
    .{ "rest.assignedElements().map(n => n.nodeName).join()", "I" },
    .{ "none.assignedNodes().length + ',' + none.assignedNodes({ flatten: true }).length + ',' + none.assignedElements({ flatten: 1 })[0].nodeName", "0,1,EM" },
    .{ "[$('host').firstChild.assignedSlot === a, $('host').childNodes[1].assignedSlot === rest, a.assignedSlot].join()", "true,true," },
    .{ "$('in').attachShadow({ mode: 'closed' }).innerHTML = '<slot>'; $('not').assignedSlot", "null" },
    .{ "name(() => a.assignedNodes(1)) + name(() => HTMLSlotElement.prototype.assignedNodes.call(document.body))", "TypeErrorTypeError" },
    // Options
    .{ "const o = $('one').options; [...o].map(x => [x.text, x.label, x.value, x.index, x.selected, x.defaultSelected, x.form.id].join()).join(';')", "A B,A B,A B,0,false,false,form;C,L,v,1,true,true,form;D,D,D,2,false,false,form" },
    .{ "var s = $('one').selectedOptions; [s === $('one').selectedOptions, s instanceof HTMLCollection, s.length, s[0].label].join()", "true,true,1,L" },
    .{ "o[0].selected = true; [s.length, s[0].text, $('one').selectedIndex, $('one').value, o[1].selected].join()", "1,A B,0,A B,false" },
    .{ "o[2].selected = true; o[2].selected = false; $('one').selectedIndex", "0" },
    .{ "$('one').selectedIndex = -1; s.length + ',' + o[0].selected", "0,false" },
    .{ "o[0].text = ' n '; o[0].label = 'm'; [o[0].text, o[0].label, o[0].outerHTML].join()", "n,m,<option label=\"m\"> n </option>" },
    .{ "var e = document.createElement('option'); [e.index, e.form, e.selected, e.text, e.label].join()", "0,,false,," },
    .{ "var m = $('many'), chosen = () => [...m.selectedOptions].map(x => x.value).join('') + m.selectedIndex; chosen()", "130" },
    .{ "m.options[1].selected = true; m.options[0].selected = false; chosen()", "231" },
    .{ "new FormData($('form')).getAll('many').join()", "2,3" },
    .{ "m.value = '3'; const r = [chosen()]; m.selectedIndex = 0; r.push(chosen()); m.selectedIndex = -1; r.push(chosen()); $('form').reset(); r.push(chosen()); r.join()", "32,10,-1,130" },
    // Accessibility attributes
    .{ "const b = document.createElement('div'); const was = b.ariaChecked; b.ariaChecked = true; b.ariaHasPopup = 'menu'; b.role = 'x'; b.ariaPosInSet = 3; const now = b.outerHTML; b.ariaChecked = null; b.role = undefined; [was, b.ariaPosInSet, now, b.outerHTML].join()", ",3,<div aria-checked=\"true\" aria-haspopup=\"menu\" role=\"x\" aria-posinset=\"3\"></div>,<div aria-haspopup=\"menu\" aria-posinset=\"3\"></div>" },
    // Editing
    .{ "['edit', 'in', 'not', 'deep', 'host'].map(i => $(i).contentEditable + $(i).isContentEditable).join()", "truetrue,inherittrue,falsefalse,inheritfalse,inheritfalse" },
    .{ "const c = $('host'); c.contentEditable = 'PlainText-Only'; const at = c.getAttribute('contenteditable') + c.isContentEditable; c.contentEditable = 'inherit'; [at, c.hasAttribute('contenteditable'), name(() => c.contentEditable = 'x')].join()", "plaintext-onlytrue,false,SyntaxError" },
    // What runs, which is nothing
    .{ "[document.getAnimations(), document.body.getAnimations({ subtree: true })].map(l => Array.isArray(l) + '' + l.length).join() + crossOriginIsolated", "true0,true0false" },
    // Items of a storage as its properties
    .{ "const l = localStorage; l.theme = 1; l.setItem('b', 'x'); l.getItem2 = 'y'; [l.theme, l.b, l.none, 'theme' in l, 'none' in l, typeof l.getItem, l.length].join()", "1,x,,true,false,function,3" },
    .{ "delete l.getItem2; [Object.keys(l).join('+'), l.getItem('theme'), JSON.stringify(l), l.getItem('getItem2')].join()", "theme+b,1,{\"theme\":\"1\",\"b\":\"x\"}," },
    .{ "l.length = 'n'; [l.length, l.getItem('length'), sessionStorage.theme].join()", "2,," },
};

test "slots, options, editing, accessibility attributes and storage answer as in Chrome" {
    var engine = try BrowserEngine.init(testing.allocator, .{});
    defer engine.deinit();
    try engine.navigateHtml("https://app.example/", page);
    var wrong: usize = 0;
    for (cases) |case| {
        const got = try engine.evalJs(case[0]);
        const text = (try engine.state.js.inner.valueToString(got)).bytes;
        if (std.mem.eql(u8, text, case[1])) continue;
        wrong += 1;
        std.debug.print("{s}\n  expected {s}\n  got      {s}\n", .{ case[0], case[1], text });
    }
    try testing.expectEqual(0, wrong);
}

test "select.options follows wrapped options in tree order and skips selectedcontent copies" {
    const expectJs = @import("input_support.zig").expectJs;
    var engine = try BrowserEngine.init(testing.allocator, .{});
    defer engine.deinit();
    try engine.navigateHtml("https://app.example/",
        \\<form><select multiple><button><selectedcontent></button>
        \\<div><option value=1>A<option value=2 selected>B</div></select></form>
    );
    try expectJs(&engine,
        \\const sel = document.querySelector('select'), opts = sel.options;
        \\[opts.length, opts[0].value, opts[1].value, opts[1].index, opts[1] === sel.selectedOptions[0],
        \\ opts[1].form === document.querySelector('form'), opts[0] === document.querySelector('div option')].join()
    , "2,1,2,1,true,true,true");
    try expectJs(&engine,
        \\const nested = document.createElement('select');
        \\sel.appendChild(nested);
        \\nested.appendChild(opts[0]);
        \\[opts.length, opts[0].value, nested.options.length, nested.options[0].value].join()
    , "1,2,1,1");
}
