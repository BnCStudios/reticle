const std = @import("std");
const dom = @import("dom");
const browser = @import("browser_tree.zig");

const limits: dom.Limits = .{ .nodes = 4096, .depth = 128 };
const Row = struct { kind: dom.Kind, parent: ?u16, value: []const u8 };

pub fn main(init: std.process.Init) u8 {
    run(init) catch |err| {
        var stderr_buffer: [256]u8 = undefined;
        var err_file = std.Io.File.stderr().writer(init.io, &stderr_buffer);
        err_file.interface.print("zig-html-tree: {s}\n", .{@errorName(err)}) catch {};
        err_file.interface.flush() catch {};
        return 1;
    };
    return 0;
}

fn run(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len < 2) return error.ExpectedSnapshot;
    const include_template_contents = std.mem.eql(u8, args[1], "snapshot-fragment-template-contents");
    const fragment = include_template_contents or std.mem.eql(u8, args[1], "snapshot-fragment");
    if (args.len != @as(usize, if (fragment) 4 else 2)) return error.ExpectedSnapshot;
    const context: ?browser.FragmentContext = if (fragment) .{
        .namespace = std.meta.stringToEnum(browser.Namespace, args[2]) orelse return error.InvalidFragmentContext,
        .local_name = args[3],
    } else null;
    const strict = std.mem.eql(u8, args[1], "snapshot-strict");
    const detailed = fragment or std.mem.eql(u8, args[1], "snapshot-dom");
    const scripting_enabled = std.mem.eql(u8, args[1], "snapshot-parse-scripting-enabled");
    const observe_document = scripting_enabled or std.mem.eql(u8, args[1], "snapshot-parse-inert");
    if (!strict and !detailed and !observe_document and !std.mem.eql(u8, args[1], "snapshot")) return error.ExpectedSnapshot;
    const allocator = init.arena.allocator();
    var in_buffer: [4096]u8 = undefined;
    var in = std.Io.File.stdin().reader(init.io, &in_buffer);
    const bytes = in.interface.allocRemaining(allocator, .limited(limits.bytes + 1)) catch |err| switch (err) {
        error.StreamTooLong => return writeParseError(init.io, detailed, error.InputTooLarge),
        else => return err,
    };

    var out_buffer: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &out_buffer);
    const out = &stdout.interface;
    if (observe_document) {
        const scripting: browser.ParserScripting = if (scripting_enabled) .enabled else .disabled;
        const observed = browser.observeDocumentWithParserScripting(allocator, bytes, limits, scripting) catch |err| {
            if (err == error.OutOfMemory) return err;
            return writeParseError(init.io, false, err);
        };
        try std.json.Stringify.value(.{ .schema = 1, .observation = observed }, .{}, out);
        try out.writeByte('\n');
        return out.flush();
    }
    if (detailed) {
        const nodes = (if (context) |ctx|
            if (include_template_contents)
                browser.parseFragmentDomIncludingTemplateContents(allocator, bytes, limits, ctx)
            else
                browser.parseFragmentDom(allocator, bytes, limits, ctx)
        else
            browser.parseDom(allocator, bytes, limits)) catch |err| {
            if (err == error.OutOfMemory) return err;
            try std.json.Stringify.value(.{ .schema = 2, .parse_error = @errorName(err) }, .{}, out);
            try out.writeByte('\n');
            return out.flush();
        };
        try std.json.Stringify.value(.{ .schema = 2, .nodes = nodes }, .{}, out);
        try out.writeByte('\n');
        return out.flush();
    }
    const doc = (if (strict) dom.parse(allocator, bytes, limits) else browser.parse(allocator, bytes, limits)) catch |err| {
        if (err == error.OutOfMemory) return err;
        try std.json.Stringify.value(.{ .schema = 1, .parse_error = @errorName(err) }, .{}, out);
        try out.writeByte('\n');
        return out.flush();
    };
    defer doc.deinit(allocator);

    const rows = try allocator.alloc(Row, doc.nodes.len);
    for (doc.nodes, rows) |node, *row| {
        row.* = .{
            .kind = node.kind,
            .parent = node.parent,
            .value = if (strict and node.kind == .element) try std.ascii.allocLowerString(allocator, node.value) else node.value,
        };
    }
    try std.json.Stringify.value(.{ .schema = 1, .nodes = rows }, .{}, out);
    try out.writeByte('\n');
    try out.flush();
}

fn writeParseError(io: std.Io, detailed: bool, err: anyerror) !void {
    var buffer: [256]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(io, &buffer);
    try std.json.Stringify.value(.{
        .schema = @as(u8, if (detailed) 2 else 1),
        .parse_error = @errorName(err),
    }, .{}, &stdout.interface);
    try stdout.interface.writeByte('\n');
    try stdout.interface.flush();
}
