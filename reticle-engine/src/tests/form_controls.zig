//! What scripts see of form controls and events, against Chrome for Testing 158.

const std = @import("std");
const engine_mod = @import("engine");
const input_support_mod = @import("input_support.zig");

const BrowserEngine = engine_mod.BrowserEngine;
const testing = std.testing;
const expectJs = input_support_mod.expectJs;
const initEngine = input_support_mod.initEngine;
const page_url = input_support_mod.page_url;

const page =
    \\<!doctype html><html><head><style>
    \\body { margin: 0 }
    \\input, textarea { position: absolute; left: 20px; border: 0; padding: 0; margin: 0; width: 80px; font: 16px/20px monospace }
    \\#f { top: 20px; height: 30px } #t { top: 60px; height: 60px } #go { position: absolute; top: 140px }
    \\</style></head><body><div id="q"><input id="f"></div><textarea id="t"></textarea><button id="go">go</button><p id="box"></p>
    \\<script>
    \\var log = [], f = el('f'), t = el('t'), q = el('q');
    \\function el(id) { return document.getElementById(id); }
    \\function say() { log.push(Array.prototype.join.call(arguments, ' ')); }
    \\function take() { var all = log.join('|'); log = []; return all; }
    \\function attempt(run) { try { return run(); } catch (e) { return e.name + ':' + e.message; } }
    \\function made(html) { el('box').innerHTML = html; return el('box').querySelector('*'); }
    \\</script></body></html>
;

const Page = struct {
    engine: BrowserEngine,

    fn open() !Page {
        var engine = try initEngine();
        errdefer engine.deinit();
        try engine.navigateHtml(page_url, page);
        return .{ .engine = engine };
    }

    fn run(self: *Page, script: []const u8) !void {
        _ = try self.engine.evalJs(script);
    }

    fn expect(self: *Page, script: []const u8, wanted: []const u8) !void {
        errdefer std.debug.print("{s}\n", .{script});
        try expectJs(&self.engine, script, wanted);
    }
};

test "each control has the value that its kind gives it" {
    var p = try Page.open();
    defer p.engine.deinit();
    for ([_][2][]const u8{
        .{ "input type=number value=abc", "" },
        .{ "input type=number value=5", "5" },
        .{ "input type=email value=' a '", "a" },
        .{ "input type=color value=red", "#ff0000" },
        .{ "input type=range value=200", "100" },
        .{ "input type=checkbox", "on" },
        .{ "input type=submit", "" },
        .{ "button value=3", "3" },
        .{ "option value=3", "3" },
        .{ "option", "tx" },
    }) |case| {
        const script = try std.fmt.allocPrint(testing.allocator, "String(made(\"<{s}>tx\").value)", .{case[0]});
        defer testing.allocator.free(script);
        try p.expect(script, case[1]);
    }
    try p.expect("String(made('<div value=3>').value)", "undefined");
    try p.run("var s = made('<select><option>a<option value=b>B</select>')");
    try p.expect("s.value + ' ' + (s.value = 'b', s.value) + ' ' + (s.value = 'zz', '[' + s.value + ']')", "a b []");
    try p.expect("f.value = null; '[' + f.value + ']'", "[]");
    try p.expect("f.value = undefined; f.value", "undefined");
    try p.expect("Object.keys(f).indexOf('value') + ' ' + ('value' in f) + ' ' + f.hasOwnProperty('value')", "-1 true false");
    try p.expect("var own = document.createElement('div'); own.value = 5; own.value + 1", "6");
}

test "a form sends no select without a chosen option" {
    var p = try Page.open();
    defer p.engine.deinit();
    try p.run("var g = made('<form><select name=c><option>a<option value=\\'\\'>b</select><input name=d value=e></form>'), c = g.querySelector('select')");
    try p.expect("String(new FormData(g).get('c'))", "a");
    try p.expect("c.value = ''; '[' + new FormData(g).get('c') + ']'", "[]");
    try p.expect("c.value = 'missing'; var sent = new FormData(g); sent.has('c') + ' ' + sent.get('d')", "false e");
}

test "properties of a control are its attributes" {
    var p = try Page.open();
    defer p.engine.deinit();
    try p.expect("f.type + f.name + f.disabled + f.required + f.placeholder", "textfalsefalse");
    try p.run("f.type = 'number'; f.name = 'n'; f.required = true; f.placeholder = 'p'; f.min = 2; f.defaultValue = '9'");
    try p.expect("['type', 'name', 'required', 'placeholder', 'min', 'value'].map(function (a) { return f.getAttribute(a); }).join()", "number,n,,p,2,9");
    try p.run("f.required = false; f.setAttribute('type', 'No Such'); f.setAttribute('disabled', '')");
    try p.expect("f.getAttribute('required') + f.type + f.disabled", "nulltexttrue");
}

test "listeners are called as they were added" {
    var p = try Page.open();
    defer p.engine.deinit();
    try p.run(
        \\function a() { say('a'); }
        \\f.addEventListener('x', a, { once: true }); f.addEventListener('x', a); f.addEventListener('x', a, true);
        \\f.dispatchEvent(new Event('x')); say('-'); f.dispatchEvent(new Event('x'));
    );
    try p.expect("take()", "a|a|-|a");
    try p.run("f.removeEventListener('x', a, true); f.dispatchEvent(new Event('x'))");
    try p.expect("take()", "");
    // One that was called leaves room for others.
    try p.run("var calls = 0; for (var i = 0; i < 5000; i++) { f.addEventListener('x', function () { calls++; }, { once: true }); f.dispatchEvent(new Event('x')); }");
    try p.expect("calls", "5000");
    try p.run(
        \\var n = 0;
        \\f.addEventListener('y', function () { n++; if (n < 3) f.dispatchEvent(new Event('y')); }, { once: true });
        \\f.dispatchEvent(new Event('y'));
        \\f.addEventListener('z', { mark: 7, handleEvent: function (e) { say(this.mark, e.type); } });
        \\f.dispatchEvent(new Event('z'));
        \\f.addEventListener('p', function (e) { e.preventDefault(); say(e.defaultPrevented); }, { passive: true });
        \\f.dispatchEvent(new Event('p', { cancelable: true }));
        \\f.addEventListener('q', null);
    );
    try p.expect("n + take()", "17 z|false");
    try p.expect("attempt(function () { f.addEventListener('q'); })", "TypeError:Failed to execute 'addEventListener' on 'EventTarget': 2 arguments required, but only 1 present.");
    try p.expect("attempt(function () { f.addEventListener('q', 5); })", "TypeError:Failed to execute 'addEventListener' on 'EventTarget': parameter 2 is not of type 'Object'.");
    try p.expect("attempt(function () { f.removeEventListener('q'); })", "TypeError:Failed to execute 'removeEventListener' on 'EventTarget': 2 arguments required, but only 1 present.");
}

test "an event that a script dispatches goes as far as it says" {
    var p = try Page.open();
    defer p.engine.deinit();
    try p.run(
        \\var h = document.createElement('div'); h.id = 'h'; document.body.appendChild(h);
        \\var r = h.attachShadow({ mode: 'open' }); r.innerHTML = '<i id=in></i>'; var i = r.getElementById('in');
        \\[[document, 'doc'], [h, 'host'], [r, 'root'], [i, 'in']].forEach(function (pair) {
        \\  pair[0].addEventListener('x', function (e) { say(pair[1] + ':' + e.target.id + ':' + e.eventPhase + ':' + e.composedPath().length); });
        \\});
        \\function go(bubbles, composed) { log = []; i.dispatchEvent(new Event('x', { bubbles: bubbles, composed: composed })); return take(); }
    );
    try p.expect("go(false, false)", "in:in:2:2");
    try p.expect("go(true, false)", "in:in:2:2|root:in:3:2");
    try p.expect("go(false, true)", "in:in:2:7|host:h:2:7");
    try p.expect("go(true, true)", "in:in:2:7|root:in:3:7|host:h:2:7|doc:h:3:7");

    try p.expect("var e = new Event('x'); [e.bubbles, e.cancelable, e.composed, e.isTrusted, e.type, e.target, e.eventPhase].join()", "false,false,false,false,x,,0");
    try p.run("var got; f.addEventListener('k', function (e) { got = e; say(e.target.id, e.currentTarget.id, e.composedPath().map(function (n) { return n.id || n.tagName || (n === document ? '#document' : 'window'); }).join()); e.preventDefault(); });");
    try p.run("e = new Event('k', { bubbles: true, cancelable: true }); e.own = 5; say(f.dispatchEvent(e), got === e, got.own, e.target.id, e.currentTarget, e.eventPhase, e.composedPath().length)");
    try p.expect("take()", "f f f,q,BODY,HTML,#document,window|false true 5 f  0 0");
    try p.expect("e = new Event('none', { cancelable: true }); e.preventDefault(); f.dispatchEvent(e) + ' ' + e.defaultPrevented", "false true");
    try p.expect("attempt(function () { f.dispatchEvent('x'); })", "TypeError:Failed to execute 'dispatchEvent' on 'EventTarget': parameter 1 is not of type 'Event'.");
    try p.expect("attempt(function () { new Event(); })", "TypeError:Failed to construct 'Event': 1 argument required, but only 0 present.");
    try p.run("f.addEventListener('again', function (e) { say(attempt(function () { f.dispatchEvent(e); }).split(':')[0]); }); f.dispatchEvent(new Event('again'))");
    try p.expect("take()", "InvalidStateError");
    try p.expect("var c = new CustomEvent('c', { detail: { a: 1 } }); c.bubbles + ' ' + c.detail.a + ' ' + new CustomEvent('d').detail", "false 1 null");
}

test "an element that goes away or cannot keep the focus loses it" {
    var p = try Page.open();
    defer p.engine.deinit();
    try p.run(
        \\['change', 'blur', 'focusout'].forEach(function (type) { document.addEventListener(type, function (e) { say(type, e.target.id, document.activeElement.tagName); }, true); });
    );
    const away = "blur f BODY|focusout f BODY";
    // These tell of it at once, the others in the next frame.
    for ([_][]const u8{ "q.removeChild(f)", "q.innerHTML = ''", "document.body.removeChild(q)", "document.body.appendChild(f)" }) |removal| {
        try p.run("el('q') || document.body.appendChild(q); q.appendChild(f); f.focus(); log = []");
        const script = try std.fmt.allocPrint(testing.allocator, "{s}; say(document.activeElement.tagName); take()", .{removal});
        defer testing.allocator.free(script);
        try p.expect(script, away ++ "|BODY");
    }
    for ([_][2][]const u8{ .{ "f.hidden = false; f.disabled = true", "f.disabled = false" }, .{ "f.setAttribute('style', 'display: none')", "f.removeAttribute('style')" }, .{ "f.type = 'hidden'", "f.type = 'text'" }, .{ "f.setAttribute('style', 'visibility: hidden')", "f.removeAttribute('style')" } }) |case| {
        try p.run("f.focus(); log = []");
        const script = try std.fmt.allocPrint(testing.allocator, "{s}; say(document.activeElement.id); take()", .{case[0]});
        defer testing.allocator.free(script);
        try p.expect(script, "f");
        const pixels = try p.engine.renderRgba(testing.allocator);
        testing.allocator.free(pixels);
        _ = try p.engine.tickTimers(16);
        try p.expect("take()", away);
        try p.run(case[1]);
    }
}

test "scripts scroll the text of fields" {
    var p = try Page.open();
    defer p.engine.deinit();
    try p.run("f.addEventListener('scroll', function (e) { say('S', e.bubbles, e.cancelable, e.isTrusted); }); t.addEventListener('scroll', function () { say('T'); })");
    try p.expect("f.value = 'x'.repeat(200); f.scrollLeft + ' ' + f.scrollTop", "0 0");
    try p.run("f.scrollLeft = 30");
    try p.expect("f.scrollLeft + ' ' + take()", "30 S false false true");
    try p.expect("f.scrollLeft = 1e9; var end = f.scrollLeft; end > 1000 && end < 2000", "true");
    try p.expect("f.scrollLeft = -5; f.scrollLeft", "0");
    try p.expect("f.scrollLeft = '7'; f.scrollLeft", "7");
    try p.expect("f.scrollLeft = NaN; f.scrollLeft", "0");
    try p.expect("f.focus(); f.scrollLeft === end", "true");
    try p.expect("f.blur(); f.scrollLeft", "0");
    try p.expect("take(); t.value = 'x\\n'.repeat(20); t.scrollTop = 31; t.scrollTop", "31");
    try p.expect("take()", "T");
    try p.expect("t.scrollTop = 1e9; t.scrollTop", "360");
    try p.expect("t.value = 'a'; t.scrollTop", "0");
}

test "the first line feed of a text area is not part of it" {
    var p = try Page.open();
    defer p.engine.deinit();
    for ([_][3][]const u8{
        .{ "<textarea>\\na</textarea>", "a", "<textarea>a</textarea>" },
        .{ "<textarea>\\n\\na</textarea>", "\na", "<textarea>\na</textarea>" },
        .{ "<textarea>&#10;a</textarea>", "a", "<textarea>a</textarea>" },
        .{ "<textarea> \\na</textarea>", " \na", "<textarea> \na</textarea>" },
        .{ "<pre>\\n\\na</pre>", "\na", "<pre>\na</pre>" },
        .{ "<pre><b>\\na</b></pre>", "\na", "<pre><b>\na</b></pre>" },
    }) |case| {
        const script = try std.fmt.allocPrint(testing.allocator, "var m = made('{s}'); m.textContent + '|' + m.outerHTML", .{case[0]});
        defer testing.allocator.free(script);
        const wanted = try std.mem.concat(testing.allocator, u8, &.{ case[1], "|", case[2] });
        defer testing.allocator.free(wanted);
        try p.expect(script, wanted);
    }
    // What is laid out has the line feed that the value starts with.
    try p.run("t.value = '\\n\\n\\n\\n\\n\\nz'; t.scrollTop = 1e9");
    try p.expect("t.scrollTop", "80");
}

/// An element and the message that Chrome has for it, in each line.
const messages = @embedFile("validation_messages.txt");

test "a control says which of its rules is broken" {
    var p = try Page.open();
    defer p.engine.deinit();
    var failed = false;
    var lines = std.mem.tokenizeScalar(u8, messages, '\n');
    while (lines.next()) |line| {
        const split = std.mem.indexOf(u8, line, " ~").?;
        var script: std.Io.Writer.Allocating = .init(testing.allocator);
        defer script.deinit();
        try script.writer.writeAll("made(");
        try std.json.Stringify.value(line[0..split], .{}, &script.writer);
        try script.writer.writeAll(").validationMessage");
        p.expect(script.written(), std.mem.trim(u8, line[split + 2 ..], " ")) catch {
            failed = true;
        };
    }
    try testing.expect(!failed);
    try p.expect("typeof el('q').validationMessage", "undefined");
}

test "what was typed counts for the rules about length and numbers" {
    var p = try Page.open();
    defer p.engine.deinit();
    for ([_][3][]const u8{
        .{ "minlength=3", "a", "Please lengthen this text to 3 characters or more (you are currently using 1 character)." },
        .{ "minlength=3", "ab", "Please lengthen this text to 3 characters or more (you are currently using 2 characters)." },
        .{ "minlength=3 value=\u{1f600}", "\u{e9}", "" },
        .{ "type=number", "-", "Please enter a number." },
        .{ "type=number required", "e", "Please enter a number." },
        .{ "type=number min=5", "1e", "Please enter a number." },
        .{ "type=email minlength=5", "a", "Please include an '@' in the email address. 'a' is missing an '@'." },
        .{ "type=email minlength=5 pattern=x", "a@b", "Please match the requested format." },
        .{ "type=number maxlength=1", "12", "" },
        .{ "maxlength=1 value=abc", "Backspace", "Please shorten this text to 1 characters or less (you are currently using 2 characters)." },
        .{ "maxlength=1 value=abc pattern=x", "Backspace", "Please match the requested format." },
    }) |case| {
        const script = try std.fmt.allocPrint(testing.allocator, "var c = made('<input id=c {s}>'); c.focus()", .{case[0]});
        defer testing.allocator.free(script);
        try p.run(script);
        try input_support_mod.pressAs(&p.engine, .human, "c", "End");
        if (case[1].len > 3) try input_support_mod.pressAs(&p.engine, .human, "c", case[1]) else _ = try p.engine.insertText(case[1]);
        try p.expect("c.validationMessage", case[2]);
    }
}

fn hasNotice(p: *Page) !bool {
    return (try p.engine.ensureLayout()).notice != null;
}

test "the user sees what is wrong until the text is edited or the focus moves" {
    var p = try Page.open();
    defer p.engine.deinit();
    const report = "f.required = true; f.value = ''; f.reportValidity(); f.validationMessage";
    try p.expect(report, "Please fill out this field.");
    try testing.expectEqualStrings("Please fill out this field.", (try p.engine.ensureLayout()).notice.?.message.text);

    _ = try input_support_mod.clickId(&p.engine, "f");
    try testing.expect(try hasNotice(&p));
    try input_support_mod.pressAs(&p.engine, .human, "f", "x");
    try testing.expect(!try hasNotice(&p));
    try p.run(report);
    try testing.expect(try hasNotice(&p));
    try p.run("t.focus()");
    try testing.expect(!try hasNotice(&p));
    try p.run("f.focus()");
    try testing.expect(!try hasNotice(&p));

    // Editing ends it also when the text is still wrong.
    try p.run("f.value = ''; f.setAttribute('minlength', '5'); f.focus()");
    try input_support_mod.pressAs(&p.engine, .human, "f", "x");
    try p.run("f.reportValidity()");
    try testing.expect(try hasNotice(&p));
    try input_support_mod.pressAs(&p.engine, .human, "f", "y");
    try testing.expect(!try hasNotice(&p));
    try p.run("f.removeAttribute('minlength')");

    // A script changes what it says, or ends it by making the control valid.
    try p.run(report);
    try p.run("f.setAttribute('pattern', 'b'); f.setAttribute('title', 'Only b'); f.value = 'a'");
    const notice = (try p.engine.ensureLayout()).notice.?;
    try testing.expectEqualStrings("Please match the requested format.", notice.message.text);
    try testing.expectEqualStrings("Only b", notice.detail.text);
    try p.run("f.value = 'b'");
    try testing.expect(!try hasNotice(&p));

    // The page can take over.
    try p.run("f.value = 'a'; f.addEventListener('invalid', function (e) { e.preventDefault(); }); f.reportValidity()");
    try testing.expect(!try hasNotice(&p));
}

test "a form that is not sent says why" {
    var p = try Page.open();
    defer p.engine.deinit();
    try p.run("made('<form id=m><input id=a value=1 required><input id=b required><input id=c required><button id=s>s</button></form>')");
    _ = try input_support_mod.clickId(&p.engine, "s");
    try p.expect("document.activeElement.id", "b");
    try testing.expect(try hasNotice(&p));
    try testing.expectEqual(null, p.engine.lastSubmission());
}

test "an event is what a constructor or a dispatch made, whatever its prototype is" {
    var p = try Page.open();
    defer p.engine.deinit();
    const refused = "TypeError:Failed to execute 'dispatchEvent' on 'EventTarget': parameter 1 is not of type 'Event'.";
    try p.run("function fire(e) { return attempt(function () { return f.dispatchEvent(e); }); } var proto = Object.getPrototypeOf(new Event('x'));");
    try p.expect("fire(Object.create(proto))", refused);
    try p.expect("fire(proto)", refused);
    try p.expect("fire(new Proxy(new Event('x'), {}))", refused);
    try p.expect("var got, e = Object.setPrototypeOf(new Event('zz'), {}); f.addEventListener('zz', function (x) { got = x === e; }); fire(e) + ' ' + got", "true true");
    try p.expect("fire(Object.setPrototypeOf(new CustomEvent('zz'), null))", "true");
    try p.expect("fire(new StorageEvent('zz'))", "true");
    for ([_][]const u8{ "preventDefault", "stopPropagation", "stopImmediatePropagation", "composedPath" }) |method| {
        const script = try std.fmt.allocPrint(testing.allocator, "attempt(function () {{ return Object.create(proto).{s}(); }})", .{method});
        defer testing.allocator.free(script);
        try p.expect(script, "TypeError:Illegal invocation");
    }
}

test "an event stays composed after its dispatch" {
    var p = try Page.open();
    defer p.engine.deinit();
    try p.run("var k; f.addEventListener('focus', function (e) { k = e; }); f.focus()");
    try p.expect("[k.composed, k.bubbles, k.eventPhase, k.currentTarget, k.composedPath().length].join()", "true,false,0,,0");
    try p.run("var o = new Event('w', { composed: true }); f.dispatchEvent(o)");
    try p.expect("o.composed + ' ' + new Event('w').composed", "true false");
}

test "removing a listener reads only which one it is" {
    var p = try Page.open();
    defer p.engine.deinit();
    try p.run("var h = 0, g = function () { h++; }; function opt(n) { var o = {}; ['capture', 'once', 'passive'].forEach(function (k) { Object.defineProperty(o, k, { get: function () { say(n + ' ' + k); return false; } }); }); return o; }");
    try p.run("f.addEventListener('q', g, opt('add')); f.removeEventListener('q', g, opt('remove')); f.dispatchEvent(new Event('q')); say(h)");
    try p.expect("take()", "add capture|add once|add passive|remove capture|0");
    try p.run("f.addEventListener('q', g); f.removeEventListener('q', g, { get once() { throw 1; } }); f.dispatchEvent(new Event('q'))");
    try p.expect("h", "0");
    try p.expect("attempt(function () { f.removeEventListener('q', g, { get capture() { throw new RangeError('c'); } }); })", "RangeError:c");
    try p.run("f.removeEventListener('q', null, opt('none'))");
    try p.expect("take()", "none capture");
}

test "the limits of a slider in markup count all at once, and later ones move it" {
    var p = try Page.open();
    defer p.engine.deinit();
    try p.expect("var r = made('<input type=range value=150 max=200>'); r.value", "150");
    try p.expect("r.setAttribute('max', '100'); r.setAttribute('max', '200'); r.value", "100");
    try p.expect("made('<input type=range min=1e18 max=2e18 value=5>').value", "1e+18");
}

test "the labels of a control, and the control of a label" {
    const markup =
        \\<!doctype html><label id=l1 for=a>one</label><label id=l2>two <b><input id=a></b><input id=b></label><label id=l3 for=a><label id=l4></label></label>
        \\<label id=l5><span></span><select id=s></select><textarea id=t></textarea></label><label id=l6 for=none></label><label id=l7 for=h><input id=h type=hidden></label>
        \\<label id=l8><meter id=m></meter></label><label id=l9><output id=o></output></label><label id=l10><progress id=p></progress></label><label id=l11><button id=g></button></label>
        \\<script>const ids = list => list && Array.prototype.map.call(list, l => l.id).join(); const of = id => document.getElementById(id).labels;</script>
    ;
    for ([_]bool{ false, true }) |stress| {
        var engine = try BrowserEngine.init(testing.allocator, .{ .limits = .{ .js = .{ .heap = .{ .stress = stress } } } });
        defer engine.deinit();
        try engine.navigateHtml(page_url, markup);
        try expectJs(&engine, "['a','b','s','t','m','o','p','g'].map(id => id + '=' + ids(of(id))).join(' ')", "a=l1,l2,l3 b= s=l5 t= m=l8 o=l9 p=l10 g=l11");
        try expectJs(&engine, "[of('h'), document.body.labels, 'labels' in l1].join()", ",,false");
        try expectJs(&engine, "['l1','l2','l3','l4','l5','l6','l7'].map(id => document.getElementById(id).control).map(c => c && c.id).join()", "a,a,a,,s,,");
        try expectJs(&engine, "var kept = of('a'); [kept === of('a'), kept instanceof NodeList, l1.htmlFor, l4.htmlFor].join()", "true,true,a,");
        // It is live, and the first element with an id has its labels.
        try expectJs(&engine, "l1.htmlFor = 'b'; l4.setAttribute('for', 'a'); ids(kept) + ' ' + ids(of('b'))", "l2,l3,l4 l1");
        try expectJs(&engine, "l2.prepend(document.createElement('button')); ids(kept) + ' ' + ids(l2.querySelector('button').labels)", "l3,l4 l2");
        try expectJs(&engine, "const twin = document.createElement('i'); twin.id = 'a'; document.body.prepend(twin); ids(kept) + '|' + l3.control", "|null");
        try expectJs(&engine, "twin.remove(); const before = kept.length; a.type = 'hidden'; [before, of('a') === null, kept.length].join()", "2,true,0");
        // Also in a tree that is in no document.
        try expectJs(&engine, "const div = document.createElement('div'); div.innerHTML = '<label for=x></label><label><input id=x></label>'; String(div.querySelector('input').labels.length)", "2");
    }
}

test "the controls of a disabled fieldset look and act like it, those of its legend do not" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.navigateHtml(page_url,
        \\<!doctype html><style>:disabled { width: 11px } input:enabled { width: 22px }</style>
        \\<form id=f><fieldset id=s disabled><legend><input id=a name=a></legend><input id=b name=b></fieldset></form>
        \\<script>const look = () => [a, b].map(e => [getComputedStyle(e).width, e.matches(':disabled')]).concat([...new FormData(f).keys()]).join(' ')</script>
    );
    try expectJs(&engine, "look()", "22px,false 11px,true a");
    try expectJs(&engine, "s.disabled = false; look()", "22px,false 22px,false a b");
    try expectJs(&engine, "s.disabled = true; look()", "22px,false 11px,true a");
    const boxes = try engine.ensureLayout();
    for ([_][]const u8{ "a", "b" }, [_]f32{ 22, 11 }) |id, width| {
        const node = engine_mod.devtools.findLayoutNodeForDom(boxes, engine.dom().getElementById(id).?).?;
        try testing.expectEqual(width, boxes.tree.nodes.items[node].geom.content.w);
    }
}

test "reflected global and element attributes retain raw values and convert on read" {
    var p = try Page.open();
    defer p.engine.deinit();
    try p.expect("[q.dir,q.title,q.lang,q.accessKey,q.tabIndex,f.tabIndex,q.autofocus,q.inert].join()", ",,,,-1,0,false,false");
    try p.run("q.dir='RtL'; q.title=null; q.lang='en-US'; q.accessKey='X'; q.autofocus='false'; q.inert=true");
    try p.expect("[q.dir,q.getAttribute('dir'),q.title,q.lang,q.accessKey,q.getAttribute('accesskey'),q.autofocus,q.getAttribute('autofocus'),q.inert].join()", "rtl,RtL,null,en-US,X,X,true,,true");
    try p.run("q.dir='wrong'; q.autofocus=0; q.inert=false; q.setAttribute('tabindex','  -12px'); f.tabIndex=4294967295");
    try p.expect("[q.dir,q.hasAttribute('autofocus'),q.hasAttribute('inert'),q.tabIndex,f.tabIndex,f.getAttribute('tabindex')].join()", ",false,false,-12,-1,-1");
    try p.run("var ol=document.createElement('ol'), head=document.createElement('th'); ol.start=-3; head.scope='ROW'; f.size=-1");
    try p.expect("[ol.start,head.scope,head.getAttribute('scope'),f.size].join()", "-3,row,ROW,20");
    try p.expect("try { f.size=0 } catch(e) { e.name }", "IndexSizeError");
    try p.run("q.align='LeFt'; f.maxLength=12.9; t.minLength=4; t.setAttribute('maxlength','-1')");
    try p.expect("[q.getAttribute('align'),f.maxLength,f.minLength,t.minLength,t.maxLength,t.cols,t.rows].join()", "LeFt,12,-1,4,-1,20,2");
    try p.expect("try { f.maxLength=-1 } catch(e) { e.name + ':' + f.maxLength }", "IndexSizeError:12");
    try p.run("var v=document.createElement('video'), cell=document.createElement('td'), table=document.createElement('table'); v.width=-1; v.height=33.8; table.width='50%'; cell.colSpan=2000; cell.rowSpan=0");
    try p.expect("[v.width,v.height,v.getAttribute('width'),table.width,cell.colSpan,cell.rowSpan,v.crossOrigin===null].join()", "0,33,0,50%,1000,0,true");
    try p.run("v.crossOrigin='bad'; v.poster='p.png'; v.preload='NONE'");
    try p.expect("[v.crossOrigin,v.poster,v.preload].join()", "anonymous,https://form.example/p.png,none");
    try p.run("v.crossOrigin=null; v.preload=''");
    try p.expect("[v.hasAttribute('crossorigin'),v.preload].join()", "false,auto");
}

test "each reflected property is on the interface that has it, and on no other element" {
    var p = try Page.open();
    defer p.engine.deinit();
    try p.run(
        \\function on(name) { return Object.getOwnPropertyNames(window).filter(k => /^[A-Z].*Element$|^Element$/.test(k) && Object.hasOwn(window[k].prototype, name)).map(k => k.replace(/^HTML|Element$/g, '') || 'HTML').sort().join(' '); }
    );
    for ([_][2][]const u8{
        .{ "id", "HTML" },
        .{ "dir", "HTML" },
        .{ "inert", "HTML" },
        .{ "tabIndex", "HTML MathML SVG" },
        .{ "autofocus", "HTML MathML SVG" },
        .{ "maxLength", "Input TextArea" },
        .{ "colSpan", "TableCell" },
        .{ "scope", "TableCell" },
        .{ "cite", "Mod Quote" },
        .{ "preload", "Media" },
        .{ "poster", "Video" },
        .{ "noValidate", "Form" },
        .{ "formNoValidate", "Button Input" },
        .{ "disabled", "Button FieldSet Input Link Option Select Style TextArea" },
        .{ "src", "Embed IFrame Image Input Media Script Source Track" },
    }) |case| {
        var script: [64]u8 = undefined;
        try p.expect(try std.fmt.bufPrint(&script, "on('{s}')", .{case[0]}), case[1]);
    }
    try p.expect("[Object.hasOwn(Element.prototype, 'id'), Object.hasOwn(HTMLElement.prototype, 'dir'), Object.hasOwn(Element.prototype, 'dir'), 'width' in q, 'width' in HTMLMediaElement.prototype].join()", "true,true,false,false,false");
    // Without the property it is a name as any other.
    try p.expect("q.colSpan = '3'; [q.colSpan, q.hasAttribute('colspan')].join()", "3,false");
    try p.expect("try { Object.getOwnPropertyDescriptor(HTMLTableCellElement.prototype, 'colSpan').get.call(q) } catch (e) { e.name }", "TypeError");
    try p.expect("var svg = document.createElementNS('http://www.w3.org/2000/svg', 'g'); svg.tabIndex = 3; [svg.tabIndex, svg.getAttribute('tabindex'), 'title' in svg].join()", "3,3,false");
}

test "what an interface reflects is for its own elements, also where others have a property of that name" {
    var p = try Page.open();
    defer p.engine.deinit();
    try p.run(
        \\var made = 'input textarea select button form fieldset hr font td col table canvas video audio ol a slot object option output'.split(' ').map(name => document.createElement(name));
        \\var of = (i, name) => Object.getOwnPropertyDescriptor(i.prototype, name), select = made[2], input = made[0];
        \\function thrown(f) { try { return String(f()) } catch (e) { return e.name } }
        \\function wrong() {
        \\  const out = [];
        \\  for (const own of made) {
        \\    const I = own.constructor;
        \\    for (const name of Object.getOwnPropertyNames(I.prototype)) {
        \\      if (name === 'constructor') continue;
        \\      const d = of(I, name);
        \\      for (const f of [d.get, d.set, d.value]) for (const other of made) {
        \\        if (typeof f === 'function' && !(other instanceof I) && thrown(() => f.call(other, 1)) !== 'TypeError') out.push(I.name + '.' + name + ' on ' + other.localName);
        \\      }
        \\    }
        \\  }
        \\  return out.join();
        \\}
    );
    try p.expect("[thrown(() => of(HTMLInputElement, 'size').set.call(select, 7)), select.hasAttribute('size'), thrown(() => of(HTMLInputElement, 'size').get.call(select))].join()", "TypeError,false,TypeError");
    try p.expect("[thrown(() => of(HTMLSelectElement, 'size').set.call(input, 7)), input.hasAttribute('size'), thrown(() => of(HTMLSelectElement, 'size').get.call(input))].join()", "TypeError,false,TypeError");
    try p.expect("of(HTMLSelectElement, 'size').set.call(select, 7); of(HTMLInputElement, 'size').set.call(input, 8); [select.size, input.size, of(HTMLSelectElement, 'size').get === of(HTMLInputElement, 'size').get].join()", "7,8,false");
    try p.expect("[thrown(() => HTMLTextAreaElement.prototype.select.call(input)), thrown(() => HTMLInputElement.prototype.select.call(input)), thrown(() => HTMLElement.prototype.focus.call(document.createElementNS('http://www.w3.org/2000/svg', 'g')))].join()", "TypeError,undefined,TypeError");
    // One that several interfaces inherit is for the elements of each.
    try p.expect("made.filter(e => thrown(() => of(HTMLMediaElement, 'loop').get.call(e)) === 'false').map(e => e.localName).join()", "video,audio");
    try p.expect("wrong()", "");
}

test "a span is as large as it can be when its attribute says more" {
    var p = try Page.open();
    defer p.engine.deinit();
    try p.run(
        \\var cell = document.createElement('td'), col = document.createElement('col'), area = document.createElement('textarea');
        \\function spans(text) { cell.setAttribute('colspan', text); cell.setAttribute('rowspan', text); col.setAttribute('span', text); return [cell.colSpan, cell.rowSpan, col.span].join(); }
    );
    for ([_][2][]const u8{
        .{ "2147483647", "1000,65534,1000" },
        .{ "2147483648", "1000,65534,1000" },
        .{ " +99999999999999999999999999x", "1000,65534,1000" },
        .{ "1000", "1000,1000,1000" },
        .{ "0", "1,0,1" },
        .{ "-0", "1,0,1" },
        .{ "-2147483648", "1,1,1" },
        .{ "x", "1,1,1" },
        .{ "", "1,1,1" },
    }) |case| {
        var script: [64]u8 = undefined;
        try p.expect(try std.fmt.bufPrint(&script, "spans('{s}')", .{case[0]}), case[1]);
    }
    // A number without a range of its own is none when it is too large.
    try p.expect("area.setAttribute('cols', '2147483648'); area.setAttribute('maxlength', '2147483648'); [area.cols, area.maxLength].join()", "20,-1");
}

test "the size of an input is that of its image" {
    var p = try Page.open();
    defer p.engine.deinit();
    try p.run("var image = document.createElement('input'); image.type = 'image'; image.width = 20; image.height = 30");
    try p.expect("[image.width, image.height, image.getAttribute('width')].join()", "20,30,20");
    try p.run("image.style = 'width:80px;height:40px;border:0;padding:0'; document.body.append(image)");
    try p.expect("[image.width, image.height].join()", "80,40");
    try p.expect("image.type = 'text'; [image.width, image.height, image.getAttribute('width')].join()", "0,0,20");
}
