//! Forms that go to the window of a frame, and what their listeners and servers see of them.

const std = @import("std");
const engine_mod = @import("engine");
const helpers = @import("tests_frames.zig").helpers;

const BrowserEngine = engine_mod.BrowserEngine;
const loads = engine_mod.loads;
const testing = std.testing;
const allocator = testing.allocator;

/// A site that shows what it was asked, and notes it.
const Site = struct {
    asked: std.ArrayList(u8) = .empty,
    /// Where a request for `moved` ends.
    target: []const u8 = "https://other.example/end",
    /// The last request that got no answer yet.
    waiting: u64 = 0,

    fn load(ctx: ?*anyopaque, request: loads.Request) anyerror!loads.Reply {
        const self: *Site = @ptrCast(@alignCast(ctx.?));
        try self.asked.print(allocator, "{t} {s}", .{ request.method, request.url });
        if (request.content_type) |kind| try self.asked.print(allocator, " {s} {s}", .{ kind, request.body });
        try self.asked.append(allocator, '\n');
        if (std.mem.indexOf(u8, request.url, "never") != null) {
            self.waiting = request.id;
            return .later;
        }
        if (std.mem.indexOf(u8, request.url, "nothing") != null) return .{ .answer = .{ .status = 204, .url = request.url, .body = "" } };
        if (std.mem.indexOf(u8, request.url, "moved") == null) return .{ .answer = .{ .url = request.url, .body = "<title>shown</title>" } };
        if (!try request.redirects.allows(self.target)) {
            try self.asked.appendSlice(allocator, "refused\n");
            return .failed;
        }
        return .{ .answer = .{ .url = self.target, .body = "<title>moved</title>" } };
    }

    fn open(self: *Site, script: []const u8, headers: engine_mod.ResponseHeaders, stress: bool) !BrowserEngine {
        const html = try std.mem.concat(allocator, u8, &.{ "<!doctype html>", helpers, tools, "<script>", script, "</script>" });
        defer allocator.free(html);
        var limits: engine_mod.EngineLimits = .{};
        limits.js.heap.stress = stress;
        var engine = try BrowserEngine.init(allocator, .{ .limits = limits, .loader = .{ .ctx = self, .load = load } });
        errdefer engine.deinit();
        try engine.navigateHtmlWithHeaders("https://site.example/dir/page.html", html, headers);
        for (0..4) |_| _ = try engine.tickTimers(50);
        return engine;
    }

    fn deinit(self: *Site) void {
        self.asked.deinit(allocator);
    }
};

const tools =
    \\<script>
    \\  var form = (attributes, inside = '<input name=a value=1>', parent = document.body) => { const f = document.createElement('form'); for (const n in attributes) f.setAttribute(n, attributes[n]); f.innerHTML = inside; parent.append(f); return f };
    \\  // Notes where the frame is each time that it has loaded.
    \\  var watch = (f, name) => { f.onload = () => note(name + ' ' + f.contentWindow.location.href.replace('https://site.example', '')); return f };
    \\</script>
;

const Case = struct { []const u8, []const u8, []const u8 };

/// Each script runs in a page of its own. What it notes, and what the site was asked for, have to be the
/// texts behind it.
fn expectAll(headers: engine_mod.ResponseHeaders, cases: []const Case) !void {
    var failed = false;
    for ([_]bool{ false, true }) |stress| for (cases) |case| {
        const script, const expected, const asked = case;
        var site: Site = .{};
        defer site.deinit();
        var engine = try site.open(script, headers, stress);
        defer engine.deinit();
        const got = (try engine.evalJs("out()")).string.bytes;
        const requests = std.mem.trimEnd(u8, site.asked.items, "\n");
        if (std.mem.eql(u8, got, expected) and std.mem.eql(u8, requests, asked)) continue;
        std.debug.print("{s}{s}\n  expected {s}\n  got      {s}\n  asked    {s}\n", .{ if (stress) "(collecting) " else "", script, expected, got, requests });
        const console = engine.consoleRing();
        for (0..console.len()) |i| std.debug.print("  console  {s}\n", .{console.get(i).?.message});
        failed = true;
    };
    try testing.expect(!failed);
}

test "a form goes to the frame that its target names" {
    try expectAll(.{}, &.{
        .{ "add({name: 'f'}, f => { watch(f, 'f'); form({action: '/x', target: 'f'}).submit() })", "f /x?a=1", "GET https://site.example/x?a=1" },
        // The name counts at the moment of the submission.
        .{ "add({name: 'old'}, f => { watch(f, 'f'); f.name = 'new'; form({action: '/x', target: 'new'}).submit() })", "f /x?a=1", "GET https://site.example/x?a=1" },
        .{ "add({name: 'old'}, f => { watch(f, 'f'); f.contentWindow.name = 'new'; form({action: '/x', target: 'new'}).submit() })", "f /x?a=1", "GET https://site.example/x?a=1" },
        // One around the own frame, and one inside a sibling.
        .{ "add({name: 'a'}, a => add({name: 'b'}, b => { watch(a, 'a'); form({action: '/x', target: 'a'}, '', b.contentDocument.body).submit() }))", "a /x?", "GET https://site.example/x?" },
        .{ "add({name: 'a'}, a => add({name: 'b'}, b => { watch(b, 'b'); form({action: '/x', target: 'b'}, '', a.contentDocument.body).submit() }, a.contentDocument.body))", "b /x?", "GET https://site.example/x?" },
        .{ "add({name: 'f'}, f => { watch(f, 'f'); form({action: '/x', target: '_SELF'}, '', f.contentDocument.body).submit() })", "f /x?", "GET https://site.example/x?" },
        .{ "add({name: 'a'}, a => add({name: 'b'}, b => { watch(a, 'a'); form({action: '/x', target: '_parent'}, '', b.contentDocument.body).submit() }, a.contentDocument.body))", "a /x?", "GET https://site.example/x?" },
        .{ "add({name: 'f'}, f => { document.head.innerHTML = '<base target=f>'; watch(f, 'f'); form({action: '/x'}).submit() })", "f /x?a=1", "GET https://site.example/x?a=1" },
        // A button says it better than its form.
        .{ "add({name: 'f'}, f => { watch(f, 'f'); form({action: '/x', target: 'none'}, '<input name=a value=1><button formtarget=f formaction=/y formmethod=post name=b value=2>').lastChild.click() })", "f /y", "POST https://site.example/y application/x-www-form-urlencoded a=1&b=2" },
    });
}

test "a link goes to its window without a place in the page, but not out of a document that has none" {
    const link = "a.href = '/x'; a.target = 'f'; a.click() })";
    try expectAll(.{}, &.{
        .{ "add({name: 'f'}, f => { watch(f, 'f'); const a = document.createElement('a'); " ++ link, "f /x", "GET https://site.example/x" },
        .{ "add({name: 'f'}, f => { watch(f, 'f'); const a = document.implementation.createDocument('', '').createElementNS('http://www.w3.org/1999/xhtml', 'a'); " ++ link, "", "" },
        .{ "add({name: 'f'}, f => { watch(f, 'f'); const a = document.implementation.createHTMLDocument('').createElement('a'); " ++ link, "", "" },
    });
}

test "a form in a frame is sent the way that it says" {
    try expectAll(.{}, &.{
        .{ "add({name: 'f'}, f => { watch(f, 'f'); form({action: '/x?old#end', target: 'f'}, '<input name=a value=\"\u{e4} &\">').submit() })", "f /x?a=%C3%A4+%26#end", "GET https://site.example/x?a=%C3%A4+%26" },
        .{ "add({name: 'f'}, f => { watch(f, 'f'); form({action: '/x', target: 'f', method: 'post', enctype: 'text/plain'}).submit() })", "f /x", "POST https://site.example/x text/plain a=1\r" },
        .{ "add({name: 'f'}, f => { watch(f, 'f'); form({action: '/x', target: 'f', 'accept-charset': 'windows-1252'}, '<input name=a value=\"\u{e4}\u{263a}\"><input type=hidden name=_charset_>').submit() })", "f /x?a=%E4%26%239786%3B&_charset_=windows-1252", "GET https://site.example/x?a=%E4%26%239786%3B&_charset_=windows-1252" },
        // Only the first legend of a disabled fieldset is not disabled, and a control can be elsewhere.
        .{ "add({name: 'f'}, f => { watch(f, 'f'); const s = form({id: 's', action: '/x', target: 'f'}, '<fieldset disabled><legend><input name=a value=1></legend><legend><input name=b value=2></legend><input name=c value=3></fieldset><select name=d><option disabled selected>4</select><datalist><input name=g value=6></datalist><select name=h multiple><option selected>7<option>8<option selected disabled>9<option selected>10</select>'); form({}, '<input form=s name=e value=5>'); s.submit() })", "f /x?a=1&h=7&h=10&e=5", "GET https://site.example/x?a=1&h=7&h=10&e=5" },
        .{ "add({name: 'f'}, f => { watch(f, 'f'); form({action: 'about:blank', target: 'f'}).submit() })", "f about:blank", "" },
        .{ "add({name: 'f'}, f => { watch(f, 'f'); form({action: '/x', target: 'f', method: 'dialog'}).submit() })", "", "" },
    });
}

test "listeners decide about a form" {
    try expectAll(.{}, &.{
        .{ "add({name: 'f'}, f => { watch(f, 'f'); const s = form({action: '/x', target: 'f'}); s.onsubmit = e => { note(e.submitter, e.composed); s.submit() }; s.requestSubmit() })", "null,true,f /x?a=1", "GET https://site.example/x?a=1" },
        .{ "add({name: 'f'}, f => { watch(f, 'f'); const s = form({action: '/x', target: 'f'}); s.onsubmit = e => { s.requestSubmit(); s.remove() }; s.requestSubmit() })", "", "" },
        .{ "add({name: 'f'}, f => { watch(f, 'f'); const s = form({action: '/x', target: 'f'}); document.addEventListener('formdata', e => { note(e.target === s, e.bubbles, e.cancelable, [...e.formData].join('/')); e.formData.append('b', 2); e.formData.delete('a'); s.submit() }); s.submit() })", "true,true,false,a,1,f /x?b=2", "GET https://site.example/x?b=2" },
        .{ "add({name: 'f'}, f => { watch(f, 'f'); const s = form({action: '/x', target: 'f'}); s.onformdata = () => s.remove(); s.submit() })", "", "" },
        .{ "const s = form({}, '<input name=a value=1><button name=b value=2>'); s.onformdata = () => note(thrown(() => new FormData(s))); note([...new FormData(s, s.lastChild).keys()], thrown(() => new FormData(s, s.firstChild)), thrown(() => new FormData(document.body)))", "InvalidStateError DOM,a,b,TypeError,TypeError", "" },
        .{ "const s = form({}, '<button>'), b = document.body.appendChild(document.createElement('button')); note(thrown(() => s.requestSubmit(s)), thrown(() => s.requestSubmit(b)))", "TypeError,NotFoundError DOM", "" },
    });
}

test "a policy holds for forms that go to frames" {
    try expectAll(.{ .content_security_policy = "form-action 'self'" }, &.{
        .{ "add({name: 'f'}, f => { watch(f, 'f'); form({action: '/x', target: 'f'}).submit() })", "f /x?a=1", "GET https://site.example/x?a=1" },
        .{ "add({name: 'f'}, f => { f.onload = () => note('loaded'); form({action: 'https://other.example/x', target: 'f'}).submit() })", "", "" },
        // What a redirect leads to is asked about as well, also when the document has gone since.
        .{ "add({name: 'f'}, f => { form({action: '/moved', target: 'f'}).submit() })", "", "GET https://site.example/moved?a=1\nrefused" },
        .{ "add({name: 'f'}, f => add({name: 'g'}, g => { form({action: '/moved', target: 'f'}, '', g.contentDocument.body).submit(); g.remove(); f.onload = () => note(thrown(() => f.contentDocument.title)) }))", "TypeError", "GET https://site.example/moved?\nrefused" },
    });
}

test "a sandbox holds for forms that go to frames" {
    try expectAll(.{}, &.{
        .{ "add({name: 'f'}, f => { f.onload = () => note(f.contentDocument); form({action: '/moved', target: 'f'}).submit() })", "null", "GET https://site.example/moved?a=1" },
        .{ "add({name: 'f'}); add({sandbox: 'allow-scripts allow-same-origin'}, b => { form({action: '/x'}, '', b.contentDocument.body).submit() })", "", "" },
        // It may go on alone, and nowhere else.
        .{ "add({name: 'f'}); add({sandbox: 'allow-forms allow-same-origin'}, b => { watch(b, 'b'); form({action: '/x', target: 'f'}, '', b.contentDocument.body).submit(); form({action: '/x', target: '_top'}, '', b.contentDocument.body).submit(); form({action: '/x', target: '_blank'}, '', b.contentDocument.body).submit(); form({action: '/y'}, '', b.contentDocument.body).submit() })", "b /y?", "GET https://site.example/y?" },
    });
}

test "a document without a server is of the one whose form went there" {
    // The page allows all, and the frame that sends the form no pictures of others.
    const start = "add({srcdoc: '<meta http-equiv=content-security-policy content=\"img-src https://site.example\">'}, a => add({name: 'f'}, f => { ";
    const end = " }))";
    const pictures = "<img src=https://other.example/1><img src=https://site.example/2>";
    try expectAll(.{}, &.{
        .{ start ++ "form({action: 'data:text/html," ++ pictures ++ "', method: 'post', target: 'f'}, '', a.contentDocument.body).submit()" ++ end, "", "GET https://site.example/2" },
        // The one that sent it is gone when the frame goes there.
        .{ start ++ "form({action: 'data:text/html," ++ pictures ++ "', method: 'post', target: 'f'}, '', a.contentDocument.body).submit(); a.remove()" ++ end, "", "GET https://site.example/2" },
        .{ start ++ "f.onload = () => { f.contentDocument.body.innerHTML = '" ++ pictures ++ "' }; form({action: 'about:blank', target: 'f'}, '', a.contentDocument.body).submit()" ++ end, "", "GET https://site.example/2" },
        // Nor does it get rid of them by itself.
        .{ start ++ "let n = 0; f.onload = () => { if (++n === 1) f.contentWindow.location.reload(); else f.contentDocument.body.innerHTML = '" ++ pictures ++ "' }; form({action: 'about:blank', target: 'f'}, '', a.contentDocument.body).submit()" ++ end, "", "GET https://site.example/2" },
    });
}

test "a frame keeps its document when the server has no other" {
    try expectAll(.{}, &.{
        .{ "add({name: 'f'}, f => { const old = f.contentDocument; watch(f, 'f'); form({action: '/nothing', target: 'f'}).submit(); setTimeout(() => note(f.contentDocument === old), 60) })", "true", "GET https://site.example/nothing?a=1" },
        .{ "add({srcdoc: '<title>s</title>'}, f => { f.onload = () => note(f.contentDocument.title, f.contentDocument.URL); f.contentWindow.location.reload() })", "s,about:srcdoc", "" },
        .{ "add({src: '/x'}, f => { watch(f, 'f'); f.contentWindow.location.reload() })", "f /x", "GET https://site.example/x\nGET https://site.example/x" },
    });
}

test "a frame that never answers does not keep the page from loading once it is gone" {
    try expectAll(.{}, &.{
        .{ "onload = () => note('page'); const f = add({src: '/never'}); setTimeout(() => { note(document.readyState); f.remove() }, 60)", "interactive,page", "GET https://site.example/never" },
        .{ "add({name: 'f'}, f => { watch(f, 'f'); form({action: '/never', target: 'f'}).submit(); setTimeout(() => form({action: '/x', target: 'f'}).submit(), 60) })", "f /x?a=1", "GET https://site.example/never?a=1\nGET https://site.example/x?a=1" },
    });
    // The page goes while a form is still on its way.
    var site: Site = .{};
    defer site.deinit();
    var engine = try site.open("add({name: 'f'}, f => form({action: '/never', target: 'f', method: 'post'}).submit())", .{}, false);
    defer engine.deinit();
    try engine.navigateHtml("https://site.example/next.html", "<p>");
    try engine.finishLoad(site.waiting, .{ .url = "https://site.example/never", .body = "" });
}
