const std = @import("std");
const api = @import("session.zig");

fn readArg(args: *std.mem.TokenIterator(u8, .scalar)) ![]const u8 {
    return args.next() orelse error.MissingArgument;
}

fn parseId(args: *std.mem.TokenIterator(u8, .scalar)) !u32 {
    return std.fmt.parseInt(u32, try readArg(args), 10) catch error.InvalidTab;
}

fn parsePage(args: *std.mem.TokenIterator(u8, .scalar)) !api.Page {
    return std.meta.stringToEnum(api.Page, try readArg(args)) orelse error.UnknownFixture;
}

fn end(args: *std.mem.TokenIterator(u8, .scalar)) !void {
    if (args.next() != null) return error.UnexpectedArgument;
}

fn emit(w: *std.Io.Writer, value: anytype) !void {
    try std.json.Stringify.value(value, .{}, w);
    try w.writeByte('\n');
}

fn dispatch(session: *api.Session, w: *std.Io.Writer, line: []const u8) !void {
    var args = std.mem.tokenizeScalar(u8, line, ' ');
    const command = args.next() orelse return;
    if (std.mem.eql(u8, command, "open")) {
        const page = try parsePage(&args);
        try end(&args);
        try emit(w, .{ .opened = try session.open(page) });
        return;
    }
    const id = try parseId(&args);
    if (std.mem.eql(u8, command, "goto")) {
        const page = try parsePage(&args);
        try end(&args);
        try session.navigate(id, page);
    } else if (std.mem.eql(u8, command, "store")) {
        const key = try readArg(&args);
        const value = try readArg(&args);
        try end(&args);
        try session.setStorage(id, key, value);
    } else if (std.mem.eql(u8, command, "read")) {
        const key = try readArg(&args);
        try end(&args);
        return emit(w, .{ .value = try session.getStorage(id, key) });
    } else if (std.mem.eql(u8, command, "act")) {
        const token = api.Token{
            .tab = try parseId(&args),
            .revision = std.fmt.parseInt(u64, try readArg(&args), 10) catch return error.InvalidRevision,
            .action = std.fmt.parseInt(u32, try readArg(&args), 10) catch return error.InvalidAction,
        };
        try end(&args);
        try session.act(id, token);
    } else {
        try end(&args);
        if (std.mem.eql(u8, command, "back")) {
            try session.travel(id, .back);
        } else if (std.mem.eql(u8, command, "forward")) {
            try session.travel(id, .forward);
        } else if (std.mem.eql(u8, command, "close")) {
            try session.close(id);
        } else if (std.mem.eql(u8, command, "view")) {
            var actions: [8]api.Session.Action = undefined;
            return emit(w, try session.view(id, &actions));
        } else return error.UnknownCommand;
    }
    try emit(w, .{ .ok = true });
}

fn run(init: std.process.Init) !void {
    const session = try init.gpa.create(api.Session);
    defer init.gpa.destroy(session);
    session.init();
    var read_buffer: [4096]u8 = undefined;
    var reader = std.Io.File.stdin().reader(init.io, &read_buffer);
    var write_buffer: [4096]u8 = undefined;
    var w = std.Io.File.stdout().writer(init.io, &write_buffer);
    while (reader.interface.takeDelimiter('\n') catch |err| switch (err) {
        error.StreamTooLong => return error.CommandTooLong,
        else => return err,
    }) |line| {
        dispatch(session, &w.interface, std.mem.trimEnd(u8, line, "\r")) catch |err| {
            if (err == error.WriteFailed) return err;
            try emit(&w.interface, .{ .@"error" = @errorName(err) });
        };
        try w.interface.flush();
    }
}

pub fn main(init: std.process.Init) u8 {
    run(init) catch |err| {
        var buffer: [256]u8 = undefined;
        var stderr = std.Io.File.stderr().writer(init.io, &buffer);
        stderr.interface.print("zig-browser-session: {s}\n", .{@errorName(err)}) catch {};
        stderr.interface.flush() catch {};
        return 1;
    };
    return 0;
}
