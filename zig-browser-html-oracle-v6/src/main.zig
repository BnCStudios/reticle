const std = @import("std");
const dom = @import("dom");
const browser = @import("browser_tree.zig");
const serializer = @import("serialize.zig");
const html_bytes = @import("html_bytes.zig");
const parser_writes = @import("parser_writes.zig");
const parser_dom = @import("parser_dom.zig");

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
    if (std.mem.eql(u8, args[1], "snapshot-form-owners")) return formOwners(init, args);
    const byte_command = std.meta.stringToEnum(ByteCommand, args[1]);
    if (byte_command) |command| return bytesCli(init, args, command);
    const serialize_command: ?SerializeCommand = std.meta.stringToEnum(SerializeCommand, args[1]);
    if (serialize_command) |command| return serializeCli(init, args, command);
    const include_template_contents = std.mem.eql(u8, args[1], "snapshot-fragment-template-contents");
    const chrome_fragment = std.mem.eql(u8, args[1], "snapshot-chromium-fragment");
    const fragment = chrome_fragment or include_template_contents or std.mem.eql(u8, args[1], "snapshot-fragment");
    if (args.len != @as(usize, if (fragment) 4 else 2)) return error.ExpectedSnapshot;
    const context: ?browser.FragmentContext = if (fragment) .{
        .namespace = std.meta.stringToEnum(browser.Namespace, args[2]) orelse return error.InvalidFragmentContext,
        .local_name = args[3],
    } else null;
    const strict = std.mem.eql(u8, args[1], "snapshot-strict");
    const chrome_document = std.mem.eql(u8, args[1], "snapshot-chromium-dom");
    const detailed = chrome_document or fragment or std.mem.eql(u8, args[1], "snapshot-dom");
    const scripting_enabled = std.mem.eql(u8, args[1], "snapshot-parse-scripting-enabled");
    const execute_writes = std.mem.eql(u8, args[1], "snapshot-parser-writes");
    const locate_writes = std.mem.eql(u8, args[1], "snapshot-parser-write-origins");
    const execute_dom = std.mem.eql(u8, args[1], "snapshot-parser-dom");
    const observe_document = execute_dom or execute_writes or scripting_enabled or std.mem.eql(u8, args[1], "snapshot-parse-inert");
    if (!strict and !detailed and !observe_document and !locate_writes and !std.mem.eql(u8, args[1], "snapshot")) return error.ExpectedSnapshot;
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
    if (locate_writes) {
        const rows = parser_writes.locate(allocator, bytes, limits) catch |err| {
            if (err == error.OutOfMemory) return err;
            return writeParseError(init.io, false, err);
        };
        try std.json.Stringify.value(.{ .schema = 1, .located = rows }, .{}, out);
        try out.writeByte('\n');
        return out.flush();
    }
    if (observe_document) {
        const scripting: browser.ParserScripting = if (scripting_enabled) .enabled else .disabled;
        const observed = (if (execute_writes)
            parser_writes.observe(allocator, bytes, limits)
        else if (execute_dom)
            parser_dom.observe(allocator, bytes, limits)
        else
            browser.observeDocumentWithParserScripting(allocator, bytes, limits, scripting)) catch |err| {
            if (err == error.OutOfMemory) return err;
            return writeParseError(init.io, false, err);
        };
        try std.json.Stringify.value(.{ .schema = 1, .observation = observed }, .{}, out);
        try out.writeByte('\n');
        return out.flush();
    }
    if (detailed) {
        const nodes = (if (context) |ctx|
            if (chrome_fragment)
                browser.fragmentProjectionWithPolicy(allocator, bytes, limits, ctx, false, .chromium)
            else if (include_template_contents)
                browser.parseFragmentDomIncludingTemplateContents(allocator, bytes, limits, ctx)
            else
                browser.parseFragmentDom(allocator, bytes, limits, ctx)
        else if (chrome_document)
            browser.parseChromiumDom(allocator, bytes, limits)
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

fn formOwners(init: std.process.Init, args: []const []const u8) !void {
    if (args.len < 3) return error.ExpectedSnapshot;
    const mode: browser.FormObservationMode = if (args.len == 3 and std.mem.eql(u8, args[2], "navigable"))
        .navigable
    else if (args.len == 3 and std.mem.eql(u8, args[2], "dom-parser"))
        .dom_parser
    else if (args.len == 5 and std.mem.eql(u8, args[2], "detached-fragment"))
        .{ .detached_fragment = .{
            .namespace = std.meta.stringToEnum(browser.Namespace, args[3]) orelse return error.InvalidFragmentContext,
            .local_name = args[4],
        } }
    else
        return error.ExpectedSnapshot;
    const allocator = init.arena.allocator();
    var input: [4096]u8 = undefined;
    var stdin = std.Io.File.stdin().reader(init.io, &input);
    const bytes = stdin.interface.allocRemaining(allocator, .limited(limits.bytes + 1)) catch |err| switch (err) {
        error.StreamTooLong => return writeParseError(init.io, true, error.InputTooLarge),
        else => return err,
    };
    const result = browser.observeFormOwners(allocator, bytes, limits, mode) catch |err| {
        if (err == error.OutOfMemory) return err;
        return writeParseError(init.io, true, err);
    };
    var buffer: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &buffer);
    try std.json.Stringify.value(.{ .schema = 2, .rows = result.rows, .owners = result.owners }, .{}, &stdout.interface);
    try stdout.interface.writeByte('\n');
    return stdout.interface.flush();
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

const SerializeCommand = enum { @"serialize-fragment", @"serialize-element", @"serialize-tree" };
const TreeInput = struct { rows: []const serializer.Row, root: u16 };

fn serializeCli(init: std.process.Init, args: []const [:0]const u8, command: SerializeCommand) !void {
    const want_len: usize = switch (command) {
        .@"serialize-fragment" => 5,
        .@"serialize-element" => if (args.len == 6) 6 else 5,
        .@"serialize-tree" => 4,
    };
    if (args.len != want_len) return error.InvalidSerializationArguments;
    const scripting = std.meta.stringToEnum(browser.ParserScripting, args[args.len - 1]) orelse return error.InvalidSerializationArguments;
    const a = init.arena.allocator();
    var in_buffer: [4096]u8 = undefined;
    var in = std.Io.File.stdin().reader(init.io, &in_buffer);
    const bytes = in.interface.allocRemaining(a, .limited(limits.bytes + 1)) catch |err| switch (err) {
        error.StreamTooLong => return error.InputTooLarge,
        else => return err,
    };
    if (bytes.len > limits.bytes) return error.InputTooLarge;
    if (!std.unicode.utf8ValidateSlice(bytes)) return error.InvalidUtf8;
    var options: serializer.Options = .{ .scripting = scripting, .depth_limit = limits.depth, .node_limit = limits.nodes };
    const rows = switch (command) {
        .@"serialize-fragment" => rows: {
            const ns = std.meta.stringToEnum(browser.Namespace, args[2]) orelse return error.InvalidFragmentContext;
            const context: browser.FragmentContext = .{ .namespace = ns, .local_name = args[3] };
            options.context = context;
            break :rows try serializer.fromDiagnostic(a, try browser.observeFragment(a, bytes, limits, context, scripting));
        },
        .@"serialize-element" => rows: {
            options.mode = std.meta.stringToEnum(serializer.Mode, args[2]) orelse return error.InvalidSerializationArguments;
            const doc = try browser.observeDocumentWithParserScripting(a, bytes, limits, scripting);
            for (doc.rows, 0..) |row, i| {
                if (row.kind != .element) continue;
                if (std.mem.eql(u8, args[3], "@body") and
                    std.mem.eql(u8, row.value, "body") and row.namespace != null and
                    std.mem.eql(u8, row.namespace.?, "http://www.w3.org/1999/xhtml"))
                {
                    options.root = @intCast(i);
                    break;
                }
                for (row.attributes) |attr| {
                    if (attr.namespace == null and std.mem.eql(u8, attr.name, "id") and std.mem.eql(u8, attr.value, args[3])) {
                        options.root = @intCast(i);
                        break;
                    }
                }
                if (options.root != null) break;
            }
            const anchor = options.root orelse return error.SerializationElementNotFound;
            if (args.len == 6) {
                const child_index = std.fmt.parseInt(usize, args[4], 10) catch return error.InvalidSerializationArguments;
                var element_index: usize = 0;
                options.root = null;
                for (doc.rows, 0..) |row, i| {
                    if (row.kind != .element or row.parent != anchor) continue;
                    if (element_index == child_index) {
                        options.root = @intCast(i);
                        break;
                    }
                    element_index += 1;
                }
                if (options.root == null) return error.SerializationElementNotFound;
            }
            break :rows try serializer.fromDiagnostic(a, doc.rows);
        },
        .@"serialize-tree" => rows: {
            options.mode = std.meta.stringToEnum(serializer.Mode, args[2]) orelse return error.InvalidSerializationArguments;
            const decoded = try std.json.parseFromSliceLeaky(TreeInput, a, bytes, .{});
            options.root = decoded.root;
            break :rows decoded.rows;
        },
    };
    const output = try serializer.serialize(a, rows, options);
    var elements: u32 = 0;
    for (rows) |row| {
        if (row.kind == .element) elements += 1;
    }
    var buf: [4096]u8 = undefined;
    var out = std.Io.File.stdout().writer(init.io, &buf);
    try std.json.Stringify.value(.{ .html = output, .elements = elements }, .{}, &out.interface);
    try out.interface.writeByte('\n');
    try out.interface.flush();
}

const ByteCommand = enum { @"charset-decode", @"charset-label", @"snapshot-html-bytes" };
fn bytesCli(init: std.process.Init, args: []const [:0]const u8, command: ByteCommand) !void {
    const expected: usize = switch (command) {
        .@"charset-label" => 3,
        .@"charset-decode", .@"snapshot-html-bytes" => 5,
    };
    if (args.len != expected) return error.InvalidByteInputArguments;
    const a = init.arena.allocator();
    var buffer: [4096]u8 = undefined;
    var writer = std.Io.File.stdout().writer(init.io, &buffer);
    const out = &writer.interface;
    if (command == .@"charset-label") {
        const encoding = html_bytes.resolveLabel(args[2]);
        try std.json.Stringify.value(.{ .encoding = encoding, .decodable = if (encoding) |enc| html_bytes.canDecode(enc) else false }, .{}, out);
        try out.writeByte('\n');
        return out.flush();
    }
    var reader_buffer: [4096]u8 = undefined;
    var reader = std.Io.File.stdin().reader(init.io, &reader_buffer);
    const bytes = reader.interface.allocRemaining(a, .limited(limits.bytes + 1)) catch |err| switch (err) {
        error.StreamTooLong => return error.InputTooLarge,
        else => return err,
    };
    if (bytes.len > limits.bytes) return error.InputTooLarge;
    switch (command) {
        .@"charset-label" => unreachable,
        .@"charset-decode" => {
            const encoding = html_bytes.resolveLabel(args[2]) orelse return error.UnknownEncodingLabel;
            const keep_bom = if (std.mem.eql(u8, args[3], "keep")) true else if (std.mem.eql(u8, args[3], "strip")) false else return error.InvalidByteInputArguments;
            const invalid = std.meta.stringToEnum(html_bytes.InvalidMode, args[4]) orelse return error.InvalidByteInputArguments;
            const text = try html_bytes.decode(a, bytes, encoding, keep_bom, invalid, limits.bytes);
            try std.json.Stringify.value(.{ .encoding = encoding, .text = text }, .{}, out);
        },
        .@"snapshot-html-bytes" => {
            const transport = if (std.mem.eql(u8, args[2], "-")) null else args[2];
            const fallback = html_bytes.resolveLabel(args[3]) orelse return error.UnknownEncodingLabel;
            const scripting = std.meta.stringToEnum(browser.ParserScripting, args[4]) orelse return error.InvalidByteInputArguments;
            const decoded = try html_bytes.decodeDocument(a, bytes, .{ .transport_label = transport, .fallback = fallback, .max_decoded_bytes = limits.bytes });
            const observed = try browser.observeDocumentWithParserScripting(a, decoded.utf8, limits, scripting);
            try std.json.Stringify.value(.{ .schema = 1, .encoding = decoded.encoding, .provenance = decoded.provenance, .observation = observed }, .{}, out);
        },
    }
    try out.writeByte('\n');
    try out.flush();
}
