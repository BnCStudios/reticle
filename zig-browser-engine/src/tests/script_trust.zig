//! What a script may do because of how it came into the page, and where that ends.

const std = @import("std");
const engine_mod = @import("engine");

const BrowserEngine = engine_mod.BrowserEngine;
const loads = engine_mod.loads;
const testing = std.testing;

const page_url = "https://site.example/dir/page";

const File = struct {
    []const u8,
    []const u8,
    /// Where a redirect leads, or "".
    []const u8,
};

/// Serves `files` by address and shares none with another origin. With `is_late` those that nobody waits
/// for come when `bring` is called.
const Host = struct {
    files: []const File,
    is_late: bool = false,
    waiting: std.ArrayList(u64) = .empty,
    /// The addresses that it was asked for.
    asked: std.ArrayList(u8) = .empty,
    answers: std.ArrayList(loads.Reply) = .empty,

    fn load(ctx: ?*anyopaque, request: loads.Request) anyerror!loads.Reply {
        const self: *Host = @ptrCast(@alignCast(ctx.?));
        try self.asked.print(testing.allocator, "{s} ", .{request.url});
        const reply: loads.Reply = for (self.files) |file| {
            if (!std.mem.eql(u8, file[0], request.url)) continue;
            break .{ .answer = .{ .body = file[1], .url = if (file[2].len > 0) file[2] else null, .headers = &.{.{ .name = "content-type", .value = "text/javascript" }} } };
        } else .failed;
        if (!self.is_late or request.is_blocking) return reply;
        try self.waiting.append(testing.allocator, request.id);
        try self.answers.append(testing.allocator, reply);
        return .later;
    }

    fn open(self: *Host, html: []const u8, policy: ?[]const u8) !BrowserEngine {
        var limits: engine_mod.EngineLimits = .{};
        limits.js.heap.stress = true;
        var engine = try BrowserEngine.init(testing.allocator, .{ .limits = limits, .ssrf_mode = .public_web, .loader = .{ .ctx = self, .load = load } });
        errdefer engine.deinit();
        const text = try std.mem.concat(testing.allocator, u8, &.{ "<!doctype html>", html });
        defer testing.allocator.free(text);
        try engine.navigateHtmlWithHeaders(page_url, text, .{ .content_security_policy = policy });
        return engine;
    }

    /// Everything that is late comes, with what follows from it.
    fn bring(self: *Host, engine: *BrowserEngine) !void {
        for (0..8) |_| {
            while (self.waiting.items.len > 0) {
                const reply = self.answers.orderedRemove(0);
                try engine.finishLoad(self.waiting.orderedRemove(0), if (reply == .answer) reply.answer else null);
            }
            _ = try engine.tickTimers(1);
        }
    }

    fn expectAsked(self: *Host, expected: []const u8) !void {
        try testing.expectEqualStrings(expected, std.mem.trimEnd(u8, self.asked.items, " "));
        self.asked.clearRetainingCapacity();
    }

    fn deinit(self: *Host) void {
        self.waiting.deinit(testing.allocator);
        self.asked.deinit(testing.allocator);
        self.answers.deinit(testing.allocator);
    }
};

fn expectSeen(engine: *BrowserEngine, expected: []const u8) !void {
    try testing.expectEqualStrings(expected, (try engine.evalJs("seen.splice(0).join()")).string.bytes);
}

test "what 'strict-dynamic' lets in gives no trust to the handlers that it sets" {
    const arm =
        \\seen.push('ran'); {
        \\const text = "seen.push('handler')", own = document.createElement('p'), node = document.createAttribute('onclick');
        \\document.body.setAttribute('onclick', text); node.value = text; document.documentElement.setAttributeNode(node);
        \\own.innerHTML = '<b onclick="' + text + '">'; document.body.append(own); click(own.firstChild);
        \\setTimeout(() => { document.body.setAttribute('onclick', text); node.value = text; click(document.body); });
        \\Promise.resolve().then(() => { document.body.setAttribute('onclick', text); click(document.body); });
        \\click(document.body); }
    ;
    const add = "const made = document.createElement('script'); ";
    const files = [_]File{.{ "https://site.example/dir/arm.js", arm, "" }};
    for ([_][]const u8{
        "<script nonce=n>" ++ add ++ "made.text = document.querySelector('textarea').value; document.body.append(made)</script>",
        "<script nonce=n>" ++ add ++ "made.src = 'arm.js'; document.body.append(made)</script>",
        "<script nonce=n>" ++ add ++ "made.src = 'arm.js'; made.async = false; document.body.append(made)</script>",
        "<script nonce=n>" ++ add ++ "made.src = 'arm.js'; made.type = 'module'; document.body.append(made)</script>",
        "<script nonce=n>import('./arm.js')</script>",
        "<script nonce=n src=arm.js></script>",
        "<script nonce=n defer src=arm.js></script>",
        "<script nonce=n async src=arm.js></script>",
        "<script nonce=n type=module src=arm.js></script>",
    }) |html| for ([_]bool{ false, true }) |is_late| for ([_][]const u8{ "script-src 'nonce-n' 'strict-dynamic'", "script-src-elem 'nonce-n' 'strict-dynamic'; script-src-attr 'unsafe-inline'" }, [_]bool{ false, true }) |policy, has_handlers| {
        errdefer std.debug.print("{s} with {s}, late: {}\n", .{ html, policy, is_late });
        var host: Host = .{ .files = &files, .is_late = is_late };
        defer host.deinit();
        const whole = try std.mem.concat(testing.allocator, u8, &.{ "<body><script nonce=n>var seen = [], click = (at) => at.dispatchEvent(new Event('click', { bubbles: true }))</script><textarea>", arm, "</textarea>", html });
        defer testing.allocator.free(whole);
        var engine = try host.open(whole, policy);
        defer engine.deinit();
        try host.bring(&engine);
        const seen = (try engine.evalJs("[...new Set(seen)].join()")).string.bytes;
        try testing.expectEqualStrings(if (has_handlers) "ran,handler" else "ran", seen);
        _ = try engine.evalJs("seen = []; click(document.body); click(document.querySelector('b'))");
        try testing.expectEqualStrings(if (has_handlers) "handler" else "", (try engine.evalJs("[...new Set(seen)].join()")).string.bytes);
    };
}

test "a policy in the document decides on what script sets from then on, wherever the element is" {
    var host: Host = .{ .files = &.{} };
    defer host.deinit();
    var engine = try host.open(
        \\<html onclick="seen.push('markup')"><head><script nonce=n>
        \\var seen = [], click = (at) => at.dispatchEvent(new Event('click', { bubbles: true })); document.body.setAttribute('onclick', "seen.push('early')");
        \\</script><meta http-equiv=content-security-policy content="script-src 'nonce-n'"></head>
        \\<body><p onclick="seen.push('blocked')"><script nonce=n>
        \\click(document.body); seen.push('/');
        \\const text = "seen.push('late')", h = document.head, p = document.querySelector('p'); click(p); seen.push('/'); h.setAttribute('onclick', text); click(h); p.setAttribute('onclick', text); click(p); seen.push('/');
        \\const node = document.createAttribute('ondblclick'); node.value = text; document.documentElement.setAttributeNode(node);
        \\document.documentElement.dispatchEvent(new Event('dblclick'));
        \\</script>
    , null);
    defer engine.deinit();
    try expectSeen(&engine, "early,markup,/,early,markup,/,markup,early,markup,/");
    _ = try engine.evalJs("document.documentElement.setAttribute('onkeyup', \"seen.push('late')\"); document.documentElement.dispatchEvent(new Event('keyup')); click(document.head)");
    try expectSeen(&engine, "markup");
    try testing.expectEqual(5, engine.cspViolations().len);
}

test "a policy that allows data: allows it at any length" {
    const long = "data:image/svg+xml,<svg xmlns='http://www.w3.org/2000/svg' width='30' height='20'><!--" ++ @as([20000]u8, @splat('x')) ++ "--></svg>";
    for ([_][]const u8{ "img-src 'self' data:", "img-src 'self'", "img-src *" }, [_][]const u8{ "load", "error", "error" }) |policy, expected| {
        var host: Host = .{ .files = &.{} };
        defer host.deinit();
        var engine = try host.open("<script>var seen = []</script><img src=\"" ++ long ++ "\" onload=\"seen.push('load')\" onerror=\"seen.push('error')\">", policy);
        defer engine.deinit();
        try expectSeen(&engine, expected);
        try host.expectAsked("");
    }
}

test "import() in a classic script starts from the address of that script" {
    const code = "import('./b.js'); setTimeout(() => import('./b.js?timer')); Promise.resolve().then(() => import('./b.js?promise'));";
    const files = [_]File{
        .{ "https://site.example/lib/a.js", code, "" },
        .{ "https://site.example/dir/moved.js", code, "https://site.example/new/a.js" },
        .{ "https://other.example/lib/a.js", "import('./b.js').catch((e) => seen.push(e.name)); import('https://other.example/c.js').catch((e) => seen.push('gone'))", "" },
    };
    for ([_]struct { []const u8, []const u8, []const u8 }{
        .{ "<script src=/lib/a.js></script>", "https://site.example/lib/a.js https://site.example/lib/b.js https://site.example/lib/b.js?promise https://site.example/lib/b.js?timer", "" },
        .{ "<script defer src=/lib/a.js></script>", "https://site.example/lib/a.js https://site.example/lib/b.js https://site.example/lib/b.js?promise https://site.example/lib/b.js?timer", "" },
        .{ "<script src=moved.js></script>", "https://site.example/dir/moved.js https://site.example/new/b.js https://site.example/new/b.js?promise https://site.example/new/b.js?timer", "" },
        .{ "<script>" ++ code ++ "</script>", "https://site.example/dir/b.js https://site.example/dir/b.js?promise https://site.example/dir/b.js?timer", "" },
        // The page must not learn where a file of another origin came from.
        .{ "<script src=https://other.example/lib/a.js></script>", "https://other.example/lib/a.js https://other.example/c.js", "TypeError,gone" },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        var host: Host = .{ .files = &files };
        defer host.deinit();
        const whole = try std.mem.concat(testing.allocator, u8, &.{ "<script>var seen = []</script>", case[0] });
        defer testing.allocator.free(whole);
        var engine = try host.open(whole, null);
        defer engine.deinit();
        try host.bring(&engine);
        try host.expectAsked(case[1]);
        try expectSeen(&engine, case[2]);
    }
}

test "import() has the nonce of its script, whenever it runs" {
    const later = "https://site.example/dir/later";
    const file = "https://site.example/dir/f.js";
    var host: Host = .{ .files = &.{.{ file, "var fromFile = () => import('./later');", "" }} };
    defer host.deinit();
    var engine = try host.open(
        \\<script nonce=n src=f.js></script><script nonce=n>
        \\var seen = [], run = (what) => what().catch((e) => { seen.push(e.name); }), own = () => import('./later'), text = "import('./later')";
        \\setTimeout(() => run(own)); document.currentScript.nonce = 'other';
        \\</script>
    , "script-src 'nonce-n' 'unsafe-eval'");
    defer engine.deinit();
    try host.bring(&engine);
    try host.expectAsked(file ++ " " ++ later);
    for ([_][]const u8{ "run(own)", "run(fromFile)", "Promise.resolve().then(own)" }) |source| {
        _ = try engine.evalJs(source);
        try host.bring(&engine);
        try host.expectAsked(later);
    }
    _ = try engine.evalJs("seen = []");
    // What belongs to no script has none.
    _ = try engine.evalJs("import('./later').catch((e) => { seen.push(e.name); })");
    try host.bring(&engine);
    try host.expectAsked("");
    try expectSeen(&engine, "TypeError");
}

test "'strict-dynamic' trusts the imports of a script only as far as the script" {
    const text = "import('./later')";
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(text, &digest, .{});
    var encoded: [44]u8 = undefined;
    const policy = try std.fmt.allocPrint(testing.allocator, "script-src 'nonce-n' 'sha256-{s}' 'strict-dynamic'", .{std.base64.standard.Encoder.encode(&encoded, &digest)});
    defer testing.allocator.free(policy);
    const later = "https://site.example/dir/later";
    for ([_][2][]const u8{
        .{ "<script>" ++ text ++ "</script>", "" },
        .{ "<script nonce=n>" ++ text ++ "</script>", later },
        .{ "<script nonce=n>document.head.append(Object.assign(document.createElement('script'), { text: \"" ++ text ++ "\" }))</script>", later },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        var host: Host = .{ .files = &.{} };
        defer host.deinit();
        var engine = try host.open(case[0], policy);
        defer engine.deinit();
        try host.bring(&engine);
        try host.expectAsked(case[1]);
    }
}
