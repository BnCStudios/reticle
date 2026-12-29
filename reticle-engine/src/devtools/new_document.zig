//! Scripts of the client that run in every new document, before those of the page.

const std = @import("std");
const BrowserEngine = @import("../engine.zig").BrowserEngine;
const bindings = @import("bindings.zig");
const contexts = @import("contexts.zig");
const Request = @import("request.zig").Request;
const scripts = @import("../engine/scripts.zig");

const max_scripts = 256;
const max_bytes = 16 << 20;

pub const Script = struct {
    id: u64,
    source: []u8,
    /// The number of the isolated world that it runs in, or null for that of the page.
    world: ?u32,

    fn deinit(self: *Script, allocator: std.mem.Allocator) void {
        allocator.free(self.source);
    }
};

pub const Scripts = struct {
    items: std.ArrayList(Script) = .empty,
    next_id: u64 = 1,

    pub fn deinit(self: *Scripts, allocator: std.mem.Allocator) void {
        for (self.items.items) |*script| script.deinit(allocator);
        self.items.deinit(allocator);
    }
};

pub fn add(it: Request) ![]u8 {
    const devtools = it.engine.state.devtools;
    const allocator = devtools.allocator;
    const list = &devtools.new_document_scripts;
    const source = it.string("source") orelse return it.invalid("source: a string is required");
    var bytes = source.len;
    for (list.items.items) |script| bytes += script.source.len;
    if (list.items.items.len >= max_scripts or bytes > max_bytes) return it.refuse("Too many scripts for new documents");

    const name = it.string("worldName") orelse "";
    const world = if (name.len > 0) try contexts.worldNamed(devtools, name) orelse return it.refuse("Too many isolated worlds, or too long a name") else null;
    const id = list.next_id;
    {
        try list.items.ensureUnusedCapacity(allocator, 1);
        const copy = try allocator.dupe(u8, source);
        errdefer allocator.free(copy);
        list.items.appendAssumeCapacity(.{ .id = id, .source = copy, .world = world });
        list.next_id += 1;
    }
    if (it.boolean("runImmediately") orelse false) {
        const bridges = &it.engine.state.page.bridge.shared.bridges;
        var i: usize = 0;
        while (i < bridges.items.len) : (i += 1) {
            if (bridges.items[i].dom.is_closed) continue;
            var window: BrowserEngine = .{ .state = .of(bridges.items[i]) };
            try runOne(&window, &list.items.items[list.items.items.len - 1]);
        }
    }
    var text: [20]u8 = undefined;
    return it.answer(.{ .identifier = std.fmt.bufPrint(&text, "{d}", .{id}) catch unreachable });
}

pub fn remove(it: Request) ![]u8 {
    const devtools = it.engine.state.devtools;
    const name = it.string("identifier") orelse return it.invalid("identifier: a string is required");
    const id = std.fmt.parseInt(u64, name, 10) catch 0;
    const list = &devtools.new_document_scripts.items;
    for (list.items, 0..) |*script, i| if (script.id == id) {
        script.deinit(devtools.allocator);
        _ = list.orderedRemove(i);
        return it.done();
    };
    return it.invalid("Script not found");
}

/// Gives a new document what the client has for it. The window may be closed after that.
pub fn run(engine: *BrowserEngine) !void {
    const st = engine.state;
    try bindings.install(&st.bridge);
    for (st.devtools.new_document_scripts.items.items) |*script| {
        if (st.dom.is_closed) return;
        try runOne(engine, script);
    }
}

fn runOne(engine: *BrowserEngine, script: *const Script) !void {
    const st = engine.state;
    const bridge = if (script.world) |number| contexts.enterWorld(st, number) catch |err| return engine.noteScriptFailure("client script", err) else &st.bridge;
    if (script.source.len == 0) return;
    const before = bridge.enter();
    defer bridge.leave(before);
    _ = scripts.runScript(engine, script.source, .{}) catch |err| {
        if (err == error.JsException) try bridge.reportException(err) else try engine.noteScriptFailure("client script", err);
    };
}
