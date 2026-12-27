//! Scripts of the client that run in every new document, before those of the page.

const std = @import("std");
const BrowserEngine = @import("../engine.zig").BrowserEngine;
const Request = @import("request.zig").Request;
const scripts = @import("../engine/scripts.zig");

const max_scripts = 256;
const max_bytes = 16 << 20;

pub const Script = struct {
    id: u64,
    source: []u8,
    /// Meant for an isolated world of that name. There are none yet, so this script does not run.
    world: ?[]u8,

    fn deinit(self: *Script, allocator: std.mem.Allocator) void {
        allocator.free(self.source);
        if (self.world) |name| allocator.free(name);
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
    const devtools = &it.engine.state.devtools;
    const allocator = devtools.allocator;
    const list = &devtools.new_document_scripts;
    const source = it.string("source") orelse return it.invalid("source: a string is required");
    var bytes = source.len;
    for (list.items.items) |script| bytes += script.source.len;
    if (list.items.items.len >= max_scripts or bytes > max_bytes) return it.refuse("Too many scripts for new documents");

    const id = list.next_id;
    {
        try list.items.ensureUnusedCapacity(allocator, 1);
        const copy = try allocator.dupe(u8, source);
        errdefer allocator.free(copy);
        const name = it.string("worldName") orelse "";
        const world = if (name.len > 0) try allocator.dupe(u8, name) else null;
        list.items.appendAssumeCapacity(.{ .id = id, .source = copy, .world = world });
        list.next_id += 1;
    }
    if (it.boolean("runImmediately") orelse false) try runOne(it.engine, &list.items.items[list.items.items.len - 1]);
    var text: [20]u8 = undefined;
    return it.answer(.{ .identifier = std.fmt.bufPrint(&text, "{d}", .{id}) catch unreachable });
}

pub fn remove(it: Request) ![]u8 {
    const devtools = &it.engine.state.devtools;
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

pub fn run(engine: *BrowserEngine) !void {
    for (engine.state.devtools.new_document_scripts.items.items) |*script| try runOne(engine, script);
}

fn runOne(engine: *BrowserEngine, script: *const Script) !void {
    if (script.world != null or script.source.len == 0) return;
    _ = scripts.runScript(engine, script.source, .{}) catch |err| try engine.noteScriptFailure("client script", err);
}
