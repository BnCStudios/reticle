//! What a program with agents needs to know to start `reticle mcp`.

const std = @import("std");
const command = @import("command.zig");

const Allocator = std.mem.Allocator;
const Writer = std.Io.Writer;

/// Writes the settings of `client` to `out`, as the JSON of its file, and to `notes` where they belong and the link
/// or the command that does the same. `program` is what the client starts.
pub fn write(arena: Allocator, client: command.Client, program: []const u8, options: command.Agents, out: *Writer, notes: *Writer) !void {
    if (!std.unicode.utf8ValidateSlice(program)) return error.PathIsNotUtf8;
    const args = try argsOf(arena, options);
    try writeSettings(client, program, args, out);
    switch (client) {
        .cursor => try notes.print("Put this into .cursor/mcp.json of a project or into ~/.cursor/mcp.json, or open this link:\n{s}\n", .{try link(arena, client, program, args)}),
        .vscode => try notes.print("Put this into .vscode/mcp.json of a project, or open this link:\n{s}\n", .{try link(arena, client, program, args)}),
        .@"claude-code" => {
            try notes.writeAll("Put this into .mcp.json of a project, or run this command:\nclaude mcp add --transport stdio reticle -- ");
            try writeQuoted(program, notes);
            for (args) |arg| {
                try notes.writeByte(' ');
                try writeQuoted(arg, notes);
            }
            try notes.writeByte('\n');
        },
    }
}

fn forwarding(field: std.meta.FieldEnum(command.Agents)) enum { local, flag, list, number, choice } {
    return switch (field) {
        .@"print-config" => .local,
        .private, .files => .flag,
        .@"allow-tool", .@"deny-tool" => .list,
        .@"max-page-loads", .@"calls-per-minute", .@"max-json-depth", .width, .height => .number,
        .profile => .choice,
    };
}

fn argsOf(arena: Allocator, options: command.Agents) ![]const []const u8 {
    const usual: command.Agents = .{};
    var args: std.ArrayList([]const u8) = .empty;
    try args.append(arena, "mcp");
    inline for (@typeInfo(command.Agents).@"struct".field_names) |name| {
        const value = @field(options, name);
        switch (comptime forwarding(@field(std.meta.FieldEnum(command.Agents), name))) {
            .local => {},
            .flag => if (value) try args.append(arena, "--" ++ name),
            .list => for (value) |tool| try args.append(arena, try std.fmt.allocPrint(arena, "--" ++ name ++ "={s}", .{tool})),
            .number => if (value != @field(usual, name)) try args.append(arena, try std.fmt.allocPrint(arena, "--" ++ name ++ "={d}", .{value})),
            .choice => if (value != @field(usual, name)) try args.append(arena, try std.fmt.allocPrint(arena, "--" ++ name ++ "={t}", .{value})),
        }
    }
    return args.items;
}

fn writeSettings(client: command.Client, program: []const u8, args: []const []const u8, out: *Writer) !void {
    var json: std.json.Stringify = .{ .writer = out, .options = .{ .whitespace = .indent_2 } };
    try json.beginObject();
    try json.objectField(if (client == .vscode) "servers" else "mcpServers");
    try json.beginObject();
    try json.objectField("reticle");
    switch (client) {
        .cursor => try json.write(.{ .command = program, .args = args }),
        .vscode, .@"claude-code" => try json.write(.{ .type = "stdio", .command = program, .args = args }),
    }
    try json.endObject();
    try json.endObject();
    try out.writeByte('\n');
}

/// The link that the program itself opens.
fn link(arena: Allocator, client: command.Client, program: []const u8, args: []const []const u8) ![]const u8 {
    const start, const value = switch (client) {
        .cursor => .{ "cursor://anysphere.cursor-deeplink/mcp/install?name=reticle&config=", value: {
            const json = try std.json.Stringify.valueAlloc(arena, .{ .command = program, .args = args }, .{});
            const encoder = std.base64.standard.Encoder;
            break :value @as([]const u8, encoder.encode(try arena.alloc(u8, encoder.calcSize(json.len)), json));
        } },
        .vscode => .{ "vscode:mcp/install?", @as([]const u8, try std.json.Stringify.valueAlloc(arena, .{ .name = "reticle", .command = program, .args = args }, .{})) },
        .@"claude-code" => unreachable,
    };
    var out: Writer.Allocating = .init(arena);
    try out.writer.writeAll(start);
    try std.Uri.Component.percentEncode(&out.writer, value, isPlain);
    return out.written();
}

fn isPlain(byte: u8) bool {
    return std.ascii.isAlphanumeric(byte) or std.mem.findScalar(u8, "-._~", byte) != null;
}

/// As one word for a shell: in quotes that PowerShell and the shells of other systems both take.
fn writeQuoted(text: []const u8, out: *Writer) !void {
    for (text) |byte| {
        if (!std.ascii.isAlphanumeric(byte) and std.mem.findScalar(u8, "-._/:=", byte) == null) break;
    } else return out.writeAll(text);
    const is_windows = @import("builtin").os.tag == .windows;
    try out.writeByte('\'');
    for (text) |byte| {
        if (byte == '\'') try out.writeAll(if (is_windows) "''" else "'\\''") else try out.writeByte(byte);
    }
    try out.writeByte('\'');
}

fn expect(client: command.Client, program: []const u8, options: command.Agents, settings: []const u8, notes: []const u8) !void {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var out: Writer.Allocating = .init(arena.allocator());
    var said: Writer.Allocating = .init(arena.allocator());
    try write(arena.allocator(), client, program, options, &out.writer, &said.writer);
    try std.testing.expectEqualStrings(settings, out.written());
    try std.testing.expectEqualStrings(notes, said.written());
}

// The README has the same links.
test "settings for each client" {
    try expect(.cursor, "reticle", .{},
        \\{
        \\  "mcpServers": {
        \\    "reticle": {
        \\      "command": "reticle",
        \\      "args": [
        \\        "mcp"
        \\      ]
        \\    }
        \\  }
        \\}
        \\
    ,
        \\Put this into .cursor/mcp.json of a project or into ~/.cursor/mcp.json, or open this link:
        \\cursor://anysphere.cursor-deeplink/mcp/install?name=reticle&config=eyJjb21tYW5kIjoicmV0aWNsZSIsImFyZ3MiOlsibWNwIl19
        \\
    );
    try expect(.vscode, "reticle", .{},
        \\{
        \\  "servers": {
        \\    "reticle": {
        \\      "type": "stdio",
        \\      "command": "reticle",
        \\      "args": [
        \\        "mcp"
        \\      ]
        \\    }
        \\  }
        \\}
        \\
    ,
        \\Put this into .vscode/mcp.json of a project, or open this link:
        \\vscode:mcp/install?%7B%22name%22%3A%22reticle%22%2C%22command%22%3A%22reticle%22%2C%22args%22%3A%5B%22mcp%22%5D%7D
        \\
    );
}

test "no limit gets lost on the way to a client" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const args = try argsOf(arena.allocator(), .{ .@"allow-tool" = &.{ "tabs.*", "read.*" }, .@"deny-tool" = &.{"read.evaluate"}, .@"max-page-loads" = 5, .@"calls-per-minute" = 6, .@"max-json-depth" = 7 });
    try std.testing.expectEqualDeep(@as([]const []const u8, &.{ "mcp", "--allow-tool=tabs.*", "--allow-tool=read.*", "--deny-tool=read.evaluate", "--max-page-loads=5", "--calls-per-minute=6", "--max-json-depth=7" }), args);
    // A shell must not look for files.
    var out: Writer.Allocating = .init(arena.allocator());
    try writeQuoted(args[1], &out.writer);
    try std.testing.expectEqualStrings("'--allow-tool=tabs.*'", out.written());
}

test "flags and a path with special characters" {
    try expect(.@"claude-code", "/home/a b/it's/reticle", .{ .private = true, .files = true, .profile = .privacy, .width = 800, .height = 600 },
        \\{
        \\  "mcpServers": {
        \\    "reticle": {
        \\      "type": "stdio",
        \\      "command": "/home/a b/it's/reticle",
        \\      "args": [
        \\        "mcp",
        \\        "--private",
        \\        "--files",
        \\        "--profile=privacy",
        \\        "--width=800",
        \\        "--height=600"
        \\      ]
        \\    }
        \\  }
        \\}
        \\
    , "Put this into .mcp.json of a project, or run this command:\nclaude mcp add --transport stdio reticle -- " ++
        (if (@import("builtin").os.tag == .windows) "'/home/a b/it''s/reticle'" else "'/home/a b/it'\\''s/reticle'") ++
        " mcp --private --files --profile=privacy --width=800 --height=600\n");

    // `+`, `/` and `=` of base64 mean something else in an address.
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const url = try link(arena.allocator(), .cursor, "C:\\Prögräm>>>\\reticle.exe", &.{"mcp"});
    const value = std.mem.cutPrefix(u8, url, "cursor://anysphere.cursor-deeplink/mcp/install?name=reticle&config=").?;
    try std.testing.expect(std.mem.findAny(u8, value, "+/=") == null);
    const base64 = std.Uri.percentDecodeInPlace(try arena.allocator().dupe(u8, value));
    const decoder = std.base64.standard.Decoder;
    const json = try arena.allocator().alloc(u8, try decoder.calcSizeForSlice(base64));
    try decoder.decode(json, base64);
    try std.testing.expectEqualStrings("{\"command\":\"C:\\\\Prögräm>>>\\\\reticle.exe\",\"args\":[\"mcp\"]}", json);
}
