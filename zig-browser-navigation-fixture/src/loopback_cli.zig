const std = @import("std");
const nav = @import("navigation.zig");
const loopback = @import("loopback_nav.zig");

const State = struct {
    markers: nav.MarkerStore = .{},
    marker_bufs: [2][2][64]u8 = undefined,
    storage: nav.OriginStorage = .{},
    sessions: [2]loopback.LiveNavigator = undefined,

    fn initInPlace(self: *State, io: std.Io, ports: loopback.OriginPorts) !void {
        self.markers = .{};
        self.storage = .{};
        try self.sessions[0].initInPlace(io, ports, .a, &self.markers, &self.storage);
        try self.sessions[1].initInPlace(io, ports, .b, &self.markers, &self.storage);
    }

    fn session(self: *State, which: nav.Session) *loopback.LiveNavigator {
        return &self.sessions[@backingInt(which)];
    }

    fn seedMarker(self: *State, which: nav.Session, origin: nav.Origin, value: []const u8) !void {
        if (value.len == 0 or value.len > 64 or !std.unicode.utf8ValidateSlice(value))
            return error.InvalidMarker;
        const slot = &self.marker_bufs[@backingInt(which)][@backingInt(origin)];
        @memcpy(slot[0..value.len], value);
        try self.markers.seed(which, origin, slot[0..value.len]);
    }
};

fn parsePort(raw: []const u8) !u16 {
    if (raw.len == 0) return error.InvalidPort;
    for (raw) |byte| if (byte < '0' or byte > '9') return error.InvalidPort;
    const port = std.fmt.parseInt(u16, raw, 10) catch return error.InvalidPort;
    if (port < 1024) return error.InvalidPort;
    return port;
}

fn emit(w: *std.Io.Writer, value: anytype) !void {
    try std.json.Stringify.value(value, .{}, w);
    try w.writeByte('\n');
}

fn emitSnapshot(
    w: *std.Io.Writer,
    snap: loopback.LiveSnapshot,
    trace: ?*const loopback.LiveTrace,
) !void {
    var req_slices: [nav.max_redirects + 1][]const u8 = undefined;
    var req_len: usize = 0;
    var io_ops: usize = 0;
    var cred_calls: usize = 0;
    if (trace) |t| {
        req_len = t.len;
        for (0..t.len) |i| req_slices[i] = t.requestUrl(i);
        io_ops = t.io_operations;
        cred_calls = t.credential_provider_calls;
    }
    try emit(w, .{
        .url = snap.page.url(),
        .origin = snap.page.origin.url(),
        .title = snap.page.doc.title,
        .visible_marker = snap.visible_marker,
        .storage_count = snap.storage_count,
        .history_index = snap.history_index,
        .history_len = snap.history_len,
        .can_back = snap.can_back,
        .can_forward = snap.can_forward,
        .requests = req_slices[0..req_len],
        .io_operations = io_ops,
        .credential_provider_calls = cred_calls,
    });
}

fn readArg(args: *std.mem.TokenIterator(u8, .scalar)) ![]const u8 {
    return args.next() orelse error.MissingArgument;
}

fn expectEnd(args: *std.mem.TokenIterator(u8, .scalar)) !void {
    if (args.next() != null) return error.UnexpectedArgument;
}

fn dispatch(state: *State, w: *std.Io.Writer, line: []const u8) !void {
    var args = std.mem.tokenizeScalar(u8, line, ' ');
    const command = args.next() orelse return;
    const session_id = try nav.Session.fromText(try readArg(&args));
    const browser = state.session(session_id);

    if (std.mem.eql(u8, command, "seed")) {
        const origin = try nav.Origin.fromName(try readArg(&args));
        const marker = try readArg(&args);
        try expectEnd(&args);
        try state.seedMarker(session_id, origin, marker);
        try emit(w, .{ .ok = true });
    } else if (std.mem.eql(u8, command, "store_set")) {
        const key = try readArg(&args);
        const val = try readArg(&args);
        try expectEnd(&args);
        const origin = try browser.storageSet(key, val);
        try emit(w, .{
            .ok = true,
            .origin = origin.url(),
            .storage_count = state.storage.count(session_id, origin),
        });
    } else if (std.mem.eql(u8, command, "store_get")) {
        const key = try readArg(&args);
        try expectEnd(&args);
        const found = try browser.storageGet(key);
        try emit(w, .{
            .origin = found.origin.url(),
            .key = key,
            .value = found.value,
        });
    } else if (std.mem.eql(u8, command, "store_del")) {
        const key = try readArg(&args);
        try expectEnd(&args);
        const result = try browser.storageRemove(key);
        try emit(w, .{
            .deleted = result.deleted,
            .origin = result.origin.url(),
            .storage_count = state.storage.count(session_id, result.origin),
        });
    } else if (std.mem.eql(u8, command, "goto")) {
        const url = try readArg(&args);
        try expectEnd(&args);
        const trace = try browser.navigate(url);
        try emitSnapshot(w, try browser.current(), &trace);
    } else if (std.mem.eql(u8, command, "follow")) {
        const rest = std.mem.trim(u8, args.rest(), " ");
        if (rest.len == 0) return error.MissingArgument;
        const trace = try browser.follow(rest);
        try emitSnapshot(w, try browser.current(), &trace);
    } else if (std.mem.eql(u8, command, "back")) {
        try expectEnd(&args);
        try browser.back();
        try emitSnapshot(w, try browser.current(), null);
    } else if (std.mem.eql(u8, command, "forward")) {
        try expectEnd(&args);
        try browser.forward();
        try emitSnapshot(w, try browser.current(), null);
    } else if (std.mem.eql(u8, command, "current")) {
        try expectEnd(&args);
        try emitSnapshot(w, try browser.current(), null);
    } else return error.UnknownCommand;
}

fn run(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len != 3) return error.InvalidPort;
    const ports: loopback.OriginPorts = .{
        .alpha = try parsePort(args[1]),
        .beta = try parsePort(args[2]),
    };

    const state = try init.gpa.create(State);
    defer init.gpa.destroy(state);
    try state.initInPlace(init.io, ports);

    var read_buffer: [1024]u8 = undefined;
    var reader = std.Io.File.stdin().reader(init.io, &read_buffer);
    var write_buffer: [4096]u8 = undefined;
    var writer = std.Io.File.stdout().writer(init.io, &write_buffer);

    while (reader.interface.takeDelimiter('\n') catch |err| switch (err) {
        error.StreamTooLong => return error.CommandTooLong,
        else => return err,
    }) |line| {
        dispatch(state, &writer.interface, std.mem.trimEnd(u8, line, "\r")) catch |err| {
            if (err == error.WriteFailed) return err;
            try emit(&writer.interface, .{ .@"error" = @errorName(err) });
        };
        try writer.interface.flush();
    }
}

pub fn main(init: std.process.Init) u8 {
    run(init) catch |err| {
        var buffer: [256]u8 = undefined;
        var stderr = std.Io.File.stderr().writer(init.io, &buffer);
        if (err == error.InvalidPort) {
            stderr.interface.writeAll("usage: navigation-loopback ALPHA_PORT BETA_PORT\n") catch {};
        } else {
            stderr.interface.print("navigation-loopback: {s}\n", .{@errorName(err)}) catch {};
        }
        stderr.interface.flush() catch {};
        return if (err == error.InvalidPort) 2 else 1;
    };
    return 0;
}
