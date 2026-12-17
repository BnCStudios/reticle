const std = @import("std");
const api = @import("loopback_session.zig");

fn readArg(args: *std.mem.TokenIterator(u8, .scalar)) ![]const u8 {
    return args.next() orelse error.MissingArgument;
}

fn parseU32(args: *std.mem.TokenIterator(u8, .scalar), err_val: anyerror) !u32 {
    return std.fmt.parseInt(u32, try readArg(args), 10) catch err_val;
}

fn parsePort(args: *std.mem.TokenIterator(u8, .scalar)) !u16 {
    const port = std.fmt.parseInt(u16, try readArg(args), 10) catch return error.InvalidPort;
    if (port == 0) return error.InvalidPort;
    return port;
}

fn end(args: *std.mem.TokenIterator(u8, .scalar)) !void {
    if (args.next() != null) return error.UnexpectedArgument;
}

fn emit(w: *std.Io.Writer, value: anytype) !void {
    try std.json.Stringify.value(value, .{}, w);
    try w.writeByte('\n');
}

fn dispatch(pool: *api.SessionPool, io: std.Io, w: *std.Io.Writer, line: []const u8) !void {
    var args = std.mem.tokenizeScalar(u8, line, ' ');
    const command = args.next() orelse return;

    if (std.mem.eql(u8, command, "session_new")) {
        try end(&args);
        const id = try pool.createSession();
        return emit(w, .{ .mode = "live_loopback", .session = id });
    }
    if (std.mem.eql(u8, command, "session_use")) {
        const sid = try parseU32(&args, error.InvalidSession);
        try end(&args);
        const id = try pool.selectSession(sid);
        return emit(w, .{ .mode = "live_loopback", .session = id });
    }

    const session = pool.active();

    if (std.mem.eql(u8, command, "open")) {
        const port = try parsePort(&args);
        const path = try readArg(&args);
        try end(&args);
        const nav = try session.open(io, port, path, pool.bounds, &pool.scratch);
        return emit(w, .{
            .mode = "live_loopback",
            .session = nav.session,
            .opened = nav.tab,
            .revision = nav.revision,
            .origin_port = nav.origin_port,
            .final_path = nav.final_path,
            .status = nav.status,
            .redirects_followed = nav.redirects_followed,
        });
    }

    const tab_id = try parseU32(&args, error.InvalidTab);

    if (std.mem.eql(u8, command, "goto")) {
        const port = try parsePort(&args);
        const path = try readArg(&args);
        try end(&args);
        const nav = try session.navigate(io, tab_id, port, path, pool.bounds, &pool.scratch);
        return emit(w, .{
            .mode = "live_loopback",
            .ok = true,
            .session = nav.session,
            .tab = nav.tab,
            .revision = nav.revision,
            .origin_port = nav.origin_port,
            .final_path = nav.final_path,
            .status = nav.status,
            .redirects_followed = nav.redirects_followed,
        });
    } else if (std.mem.eql(u8, command, "store")) {
        const key = try readArg(&args);
        const value = try readArg(&args);
        try end(&args);
        try session.setStorage(tab_id, key, value);
        return emit(w, .{ .mode = "live_loopback", .ok = true, .session = session.id });
    } else if (std.mem.eql(u8, command, "read")) {
        const key = try readArg(&args);
        try end(&args);
        return emit(w, .{
            .mode = "live_loopback",
            .session = session.id,
            .value = try session.getStorage(tab_id, key),
        });
    } else if (std.mem.eql(u8, command, "act")) {
        const token = api.Token{
            .session = try parseU32(&args, error.InvalidSession),
            .tab = try parseU32(&args, error.InvalidTab),
            .revision = std.fmt.parseInt(u64, try readArg(&args), 10) catch return error.InvalidRevision,
            .action = std.fmt.parseInt(u32, try readArg(&args), 10) catch return error.InvalidAction,
        };
        try end(&args);
        try session.act(tab_id, token);
        return emit(w, .{ .mode = "live_loopback", .ok = true, .session = session.id });
    } else {
        try end(&args);
        if (std.mem.eql(u8, command, "back")) {
            const nav = try session.travel(tab_id, .back);
            return emit(w, .{
                .mode = "live_loopback",
                .ok = true,
                .session = nav.session,
                .tab = nav.tab,
                .revision = nav.revision,
                .origin_port = nav.origin_port,
                .final_path = nav.final_path,
                .status = nav.status,
                .redirects_followed = nav.redirects_followed,
            });
        } else if (std.mem.eql(u8, command, "forward")) {
            const nav = try session.travel(tab_id, .forward);
            return emit(w, .{
                .mode = "live_loopback",
                .ok = true,
                .session = nav.session,
                .tab = nav.tab,
                .revision = nav.revision,
                .origin_port = nav.origin_port,
                .final_path = nav.final_path,
                .status = nav.status,
                .redirects_followed = nav.redirects_followed,
            });
        } else if (std.mem.eql(u8, command, "close")) {
            try session.close(tab_id);
            return emit(w, .{ .mode = "live_loopback", .ok = true, .session = session.id });
        } else if (std.mem.eql(u8, command, "view")) {
            var actions: [8]api.LoopbackSession.Action = undefined;
            return emit(w, try session.view(tab_id, &actions));
        } else {
            return error.UnknownCommand;
        }
    }
}

fn run(init: std.process.Init) !void {
    const pool = try init.gpa.create(api.SessionPool);
    defer init.gpa.destroy(pool);
    pool.init();

    var read_buffer: [4096]u8 = undefined;
    var reader = std.Io.File.stdin().reader(init.io, &read_buffer);
    var write_buffer: [4096]u8 = undefined;
    var w = std.Io.File.stdout().writer(init.io, &write_buffer);

    while (reader.interface.takeDelimiter('\n') catch |err| switch (err) {
        error.StreamTooLong => return error.CommandTooLong,
        else => return err,
    }) |line| {
        dispatch(pool, init.io, &w.interface, std.mem.trimEnd(u8, line, "\r")) catch |err| {
            if (err == error.WriteFailed) return err;
            try emit(&w.interface, .{ .mode = "live_loopback", .@"error" = @errorName(err) });
        };
        try w.interface.flush();
    }
}

pub fn main(init: std.process.Init) u8 {
    run(init) catch |err| {
        var buffer: [256]u8 = undefined;
        var stderr = std.Io.File.stderr().writer(init.io, &buffer);
        stderr.interface.print("zig-browser-session-loopback: {s}\n", .{@errorName(err)}) catch {};
        stderr.interface.flush() catch {};
        return 1;
    };
    return 0;
}
