//! Explicitly installed document host for a single sealed classic script.
//! No network, source lookup or event synthesis. The owner validates the
//! document and effects; this module only retains same-realm listeners.
const std = @import("std");
const vm = @import("vm.zig");
const event = @import("owned_event_route.zig");
pub const Route = event.Route;
pub const Target = event.Target;
const Phase = @import("owned_click_event.zig").Phase;
pub const ClickResult = struct { invoked: usize = 0, canceled: bool = false };

pub const Properties = struct {
    // The ParserDom context owns node identities and staged writes.
    text: *const fn (*anyopaque, u16) anyerror![]const u8,
    set_text: *const fn (*anyopaque, u16, []const u8) anyerror!void,
    // Must reject non-anchors and unsupported values. This changes the
    // attribute, not the location, and does not authorize any navigation.
    set_href: *const fn (*anyopaque, u16, []const u8) anyerror!void,
    click_events: bool = false,
};

pub const Listeners = struct {
    const Entry = struct { target: Target, callback: vm.CallableRef, capture: bool };
    entries: [16]Entry = undefined,
    count: usize = 0,

    pub fn add(self: *Listeners, target: Target, callback: vm.CallableRef, capture: bool) vm.Error!void {
        for (self.entries[0..self.count]) |entry| {
            if (std.meta.eql(entry.target, target) and std.meta.eql(entry.callback, callback) and entry.capture == capture) return;
        }
        if (self.count == self.entries.len) return error.CallableLimit;
        self.entries[self.count] = .{ .target = target, .callback = callback, .capture = capture };
        self.count += 1;
    }
};

/// Heap ownership is required: cursors borrow script bytes and templates,
/// and closure cells borrow their parser. Nothing escapes into State.run.
pub fn Realm(comptime Engine: type) type {
    return struct {
        const Self = @This();
        allocator: std.mem.Allocator,
        engine: Engine,
        source: [vm.max_source]u8 = undefined,
        properties: Properties,
        listeners: Listeners = .{},
        status: enum { busy, ready, failed } = .busy,

        /// Called only after the host has authenticated the document,
        /// origin and stylesheet set. The script digest must come from that
        /// admission, not an attribute controlled by the script.
        pub fn create(a: std.mem.Allocator, source: []const u8, digest: [32]u8, dom: vm.ParserDom, properties: Properties) !*Self {
            if (source.len > vm.max_source) return error.SourceLimit;
            var actual: [32]u8 = undefined;
            std.crypto.hash.sha2.Sha256.hash(source, &actual, .{});
            if (!std.mem.eql(u8, &actual, &digest)) return error.ScriptIntegrityMismatch;
            const self = try a.create(Self);
            errdefer a.destroy(self);
            self.* = .{ .allocator = a, .engine = .{}, .properties = properties };
            const owned = self.source[0..source.len];
            @memcpy(owned, source);
            try self.engine.start(owned, dom, &self.properties, &self.listeners);
            self.status = .ready;
            return self;
        }

        pub fn deinit(self: *Self) void {
            self.allocator.destroy(self);
        }

        /// Only the owner of a validated activation may call this.
        /// Event objects, cancellation and explicit propagation controls are
        /// not modeled; only phase ordering for admitted zero-arg callbacks.
        /// A failed turn invalidates the realm. Effects are staged by the host;
        /// it must discard failed writes, never publish a partial document.
        pub fn dispatchClick(self: *Self, target: u16) vm.Error!usize {
            var route: Route = .{};
            route.add(.{ .element = target }) catch unreachable;
            return (try self.dispatchClickRoute(&route)).invoked;
        }

        pub fn dispatchClickRoute(self: *Self, route: *const Route) vm.Error!ClickResult {
            if (self.status != .ready or !route.valid()) return error.HostRejected;
            self.status = .busy;
            errdefer self.status = .failed;
            var result: ClickResult = .{};
            try self.engine.beginClick(route.slice()[0]);
            defer self.engine.endClick();
            // Clone each invocation's list length separately, as DOM dispatch
            // does before each target/phase. A newly added listener cannot
            // join this invocation but may run in a later phase or target.
            var i = route.count;
            while (i > 0) {
                i -= 1;
                result.invoked += try self.invokePhase(route.slice()[i], true, if (i == 0) .at_target else .capturing);
            }
            for (route.slice(), 0..) |target, j| result.invoked += try self.invokePhase(target, false, if (j == 0) .at_target else .bubbling);
            result.canceled = self.engine.clickCanceled();
            self.status = .ready;
            return result;
        }

        fn invokePhase(self: *Self, target: Target, capture: bool, phase: Phase) vm.Error!usize {
            const limit = self.listeners.count;
            var invoked: usize = 0;
            for (0..limit) |i| {
                const entry = self.listeners.entries[i];
                if (entry.capture != capture or !std.meta.eql(entry.target, target)) continue;
                try self.engine.invoke(entry.callback, target, phase);
                invoked += 1;
            }
            return invoked;
        }
    };
}

const Fixture = struct {
    text: vm.String,
    href: vm.String,
    calls: usize = 0,

    fn init() !Fixture {
        return .{ .text = try vm.String.init("Next"), .href = try vm.String.init("next.html") };
    }
    fn dom(self: *Fixture) vm.ParserDom {
        return .{ .ctx = self, .root = root, .by_id = byId, .by_tag = byTag, .count = count, .attribute = attribute, .set_attribute = setAttr, .remove = refuse, .append_to_document = refuse };
    }
    const properties: Properties = .{ .text = read, .set_text = write, .set_href = hrefSet };
    fn get(ctx: *anyopaque) *Fixture {
        return @ptrCast(@alignCast(ctx));
    }
    fn root(_: *anyopaque) ?u16 {
        return 1;
    }
    fn byId(ctx: *anyopaque, key: []const u8) ?u16 {
        get(ctx).calls += 1;
        return if (std.mem.eql(u8, key, "target")) 3 else null;
    }
    fn byTag(_: *anyopaque, _: []const u8, _: u32) ?u16 {
        return null;
    }
    fn count(_: *anyopaque, _: []const u8) usize {
        return 0;
    }
    fn attribute(ctx: *anyopaque, target: u16, key: []const u8) !?[]const u8 {
        if (target == 3 and std.mem.eql(u8, key, "href")) return get(ctx).href.slice();
        return error.UnsupportedAttribute;
    }
    fn setAttr(_: *anyopaque, _: u16, _: []const u8, _: []const u8) !void {
        return error.UnsupportedAttribute;
    }
    fn refuse(_: *anyopaque, _: u16) !void {
        return error.UnsupportedEdit;
    }
    fn read(ctx: *anyopaque, target: u16) ![]const u8 {
        if (target != 3) return error.UnknownElement;
        return get(ctx).text.slice();
    }
    fn write(ctx: *anyopaque, target: u16, data: []const u8) !void {
        if (target != 3) return error.UnknownElement;
        get(ctx).text = try vm.String.init(data);
    }
    fn hrefSet(ctx: *anyopaque, target: u16, data: []const u8) !void {
        if (target != 3 or data.len == 0) return error.InvalidHref;
        get(ctx).href = try vm.String.init(data);
    }
    fn digest(source: []const u8) [32]u8 {
        var hash: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(source, &hash, .{});
        return hash;
    }
    fn start(self: *Fixture, source: []const u8) !*vm.OwnedDomRealm {
        return vm.OwnedDomRealm.create(std.testing.allocator, source, digest(source), self.dom(), properties);
    }
};

test "owned DOM startup executes exact inline source and holds the live target until click" {
    const source =
        \\const target = document.getElementById("target");
        \\target.addEventListener("click", () => { target.href = "alternate.html"; });
        \\target.textContent = "Ready";
    ;
    var input = source.*;
    var owner = try Fixture.init();
    const realm = try owner.start(&input);
    defer realm.deinit();
    @memset(&input, ' ');
    try std.testing.expectEqualStrings("Ready", owner.text.slice());
    try std.testing.expectEqualStrings("next.html", owner.href.slice());
    try std.testing.expectEqual(0, try realm.dispatchClick(4));
    try std.testing.expectEqualStrings("next.html", owner.href.slice());
    try std.testing.expectEqual(1, try realm.dispatchClick(3));
    try std.testing.expectEqualStrings("alternate.html", owner.href.slice());
    try std.testing.expectEqual(1, owner.calls);
}

test "owned DOM listener identity, insertion order and mutations during dispatch" {
    const source =
        \\const node = document.getElementById("target");
        \\const add = () => { node.textContent += "C"; };
        \\const first = () => { node.textContent += "A"; node.addEventListener("click", add); };
        \\node.addEventListener("click", first);
        \\node.addEventListener("click", first);
        \\node.addEventListener("click", () => { node.textContent += "B"; });
        \\node.textContent = null;
    ;
    var owner = try Fixture.init();
    const realm = try owner.start(source);
    defer realm.deinit();
    try std.testing.expectEqualStrings("", owner.text.slice());
    try std.testing.expectEqual(2, try realm.dispatchClick(3));
    try std.testing.expectEqualStrings("AB", owner.text.slice());
    try std.testing.expectEqual(3, try realm.dispatchClick(3));
    try std.testing.expectEqualStrings("ABABC", owner.text.slice());
}

test "owned DOM rejects bad digest and syntax before effects; ordinary parser has no implicit capabilities" {
    var owner = try Fixture.init();
    const source = "document.getElementById('target').textContent='Other';";
    try std.testing.expectError(error.ScriptIntegrityMismatch, vm.OwnedDomRealm.create(std.testing.allocator, source, Fixture.digest("other"), owner.dom(), Fixture.properties));
    try std.testing.expectError(error.InvalidSyntax, owner.start(source ++ "if ("));
    try std.testing.expectEqual(0, owner.calls);
    const state = try std.testing.allocator.create(vm.State);
    defer std.testing.allocator.destroy(state);
    state.* = .{};
    try std.testing.expectError(error.HostRejected, state.run(source, .{ .ctx = &owner, .parser_dom = owner.dom() }));
    try std.testing.expectEqualStrings("Next", owner.text.slice());
}

test "owned DOM rejects unmodeled events and poisons a failed listener turn" {
    var owner = try Fixture.init();
    const prefix = "const e = document.getElementById('target');";
    for ([_][]const u8{
        prefix ++ "e.addEventListener('click', event=>event.preventDefault());",
        prefix ++ "e.addEventListener('focus', ()=>{});",
        prefix ++ "e.addEventListener('click', ()=>{}, {capture:true});",
        prefix ++ "e.addEventListener('click', e.getAttribute);",
        prefix ++ "e.href;",
    }) |source| try std.testing.expectError(error.HostRejected, owner.start(source));
    const realm = try owner.start(prefix ++ "e.addEventListener('click', ()=>{e.href='';});");
    defer realm.deinit();
    try std.testing.expectError(error.HostRejected, realm.dispatchClick(3));
    try std.testing.expectError(error.HostRejected, realm.dispatchClick(4));
}

test "owned DOM retained realm survives 100+ clicks with event objects, BigInt state, and rejects stale handles" {
    var owner = try Fixture.init();
    var click_props = Fixture.properties;
    click_props.click_events = true;
    const source =
        \\const target = document.getElementById("target");
        \\let count = 0n;
        \\let first_event = null;
        \\let same_identity = false;
        \\target.addEventListener("click", (ev) => {
        \\    count = count + 1n;
        \\    if (first_event === null) first_event = ev;
        \\    else if (ev === first_event) same_identity = true;
        \\    if (ev.type === "click" && ev.target === target && ev.currentTarget === target) {
        \\        ev.preventDefault();
        \\    }
        \\    target.textContent = String(count) + (same_identity ? ":same" : ":distinct");
        \\});
    ;
    const realm = try vm.OwnedDomRealm.create(std.testing.allocator, source, Fixture.digest(source), owner.dom(), click_props);
    defer realm.deinit();
    var route: Route = .{};
    try route.add(.{ .element = 3 });
    for (0..120) |_| {
        const res = try realm.dispatchClickRoute(&route);
        try std.testing.expectEqual(@as(usize, 1), res.invoked);
        try std.testing.expect(res.canceled);
    }
    try std.testing.expectEqualStrings("120:distinct", owner.text.slice());

    // A saved event handle from a prior click must be rejected on a later click.
    var stale_owner = try Fixture.init();
    const stale_source =
        \\const target = document.getElementById("target");
        \\let saved = null;
        \\target.addEventListener("click", (ev) => {
        \\    if (saved === null) { saved = ev; return; }
        \\    saved.preventDefault();
        \\});
    ;
    const stale_realm = try vm.OwnedDomRealm.create(std.testing.allocator, stale_source, Fixture.digest(stale_source), stale_owner.dom(), click_props);
    defer stale_realm.deinit();
    _ = try stale_realm.dispatchClickRoute(&route);
    try std.testing.expectError(error.HostRejected, stale_realm.dispatchClickRoute(&route));
}

test "owned DOM compaction remaps BigInt values held in captured block-scoped cells" {
    var owner = try Fixture.init();
    const source =
        \\const target = document.getElementById("target");
        \\{
        \\    let count = 0n;
        \\    target.addEventListener("click", () => {
        \\        count = count + 1n;
        \\        target.textContent = String(count);
        \\    });
        \\}
    ;
    const realm = try vm.OwnedDomRealm.create(std.testing.allocator, source, Fixture.digest(source), owner.dom(), Fixture.properties);
    defer realm.deinit();
    for (0..120) |_| try std.testing.expectEqual(@as(usize, 1), try realm.dispatchClick(3));
    try std.testing.expectEqualStrings("120", owner.text.slice());
}

test "owned DOM listeners reclaim BigInts during a turn and keep cells and event state" {
    var owner = try Fixture.init();
    var click_props = Fixture.properties;
    click_props.click_events = true;
    // One turn makes several times more limbs than BigInt storage holds.
    const source =
        \\const target = document.getElementById("target");
        \\const wide = 1n << 512n;
        \\{
        \\    let total = 1n, last = 0n;
        \\    const work = (seed) => {
        \\        let t = seed + wide;
        \\        for (let i = 0; i < 150; i++) { t = t * 3n + 1n; t = t % wide; }
        \\        return t;
        \\    };
        \\    target.addEventListener("click", (ev) => {
        \\        const before = total;
        \\        last = work(total);
        \\        ev.preventDefault();
        \\        total = before + 1n;
        \\        target.textContent = String(total) + ":" + String(last % 1000n) + ":" + ev.type;
        \\    });
        \\}
    ;
    const realm = try vm.OwnedDomRealm.create(std.testing.allocator, source, Fixture.digest(source), owner.dom(), click_props);
    defer realm.deinit();
    var route: Route = .{};
    try route.add(.{ .element = 3 });
    for (1..21) |turn| {
        var expected: u512 = @intCast(turn);
        for (0..150) |_| expected = expected *% 3 +% 1;
        const result = try realm.dispatchClickRoute(&route);
        try std.testing.expect(result.canceled);
        var buffer: [64]u8 = undefined;
        const text = try std.fmt.bufPrint(&buffer, "{d}:{d}:click", .{ turn + 1, expected % 1000 });
        try std.testing.expectEqualStrings(text, owner.text.slice());
    }
}

test "owned DOM turns do not retain a caught BigInt exception" {
    const start_sources = [_][]const u8{
        "try { throw 1n<<4095n; } catch(e) {}",
        "try { try { throw 1n<<4095n; } catch(e) { throw e; } } catch(e) {}",
        "try { try { throw 1n<<4095n; } finally { 1; } } catch(e) {}",
        "try { throw 1n<<4095n; } catch(e) { try { throw 1n<<4094n; } catch(e) {} }",
    };
    for (start_sources) |source| {
        var owner = try Fixture.init();
        const realm = try owner.start(source);
        defer realm.deinit();
        try std.testing.expectEqual(0, realm.engine.state.bigints.len);
    }
    var owner = try Fixture.init();
    const realm = try owner.start(
        \\const target = document.getElementById("target");
        \\target.addEventListener("click", () => {
        \\    try { throw 1n << 4095n; } catch (e) { target.textContent = String(e % 1000n); }
        \\});
    );
    defer realm.deinit();
    for (0..3) |_| {
        try std.testing.expectEqual(1, try realm.dispatchClick(3));
        try std.testing.expectEqual(0, realm.engine.state.bigints.len);
    }
    var wanted: [8]u8 = undefined;
    const rest = comptime @as(u4096, 1 << 4095) % 1000;
    try std.testing.expectEqualStrings(try std.fmt.bufPrint(&wanted, "{d}", .{rest}), owner.text.slice());
}
