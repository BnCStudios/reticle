//! Checks that need no desktop: which frame input may name, how frames are
//! copied and confirmed, the bridge's refusals, and the loopback server.
const std = @import("std");
const gate = @import("pilot_gate");
const transport = @import("transport");
const painter = @import("painter");
const loopback = @import("loopback.zig");

const testing = std.testing;
const nonce: [16]u8 = @splat(7);

fn stamp(revision: u64) gate.driver.FrameStamp {
    return .{ .version = .{ .nonce = nonce, .revision = revision }, .surface = 1, .width = gate.width, .height = gate.height };
}

test "input names the last confirmed frame until a newer one is read back" {
    const pixels = try testing.allocator.alloc(gate.Pixel, gate.pixel_count);
    defer testing.allocator.free(pixels);
    @memset(pixels, .{ 1, 2, 3, 255 });
    const covered = try testing.allocator.dupe(gate.Pixel, pixels);
    defer testing.allocator.free(covered);
    covered[gate.pixel_count - 1][1] ^= 1;

    var state: gate.Gate = .{};
    try testing.expectEqual(null, state.inputStamp(100));
    state.publish(stamp(1));
    try testing.expectEqual(null, state.inputStamp(100));
    // Equal desktop pixels prove nothing before the host painted this frame.
    try testing.expect(!state.confirm(pixels, pixels, 100));
    state.paint();
    try testing.expect(!state.confirm(pixels, covered, 100));
    try testing.expectEqual(null, state.inputStamp(100));
    try testing.expect(state.confirm(pixels, pixels, 100));
    try testing.expectEqualDeep(stamp(1), state.inputStamp(100).?);
    try testing.expect(!state.waiting());

    state.publish(stamp(2));
    try testing.expect(state.waiting());
    try testing.expectEqualDeep(stamp(1), state.inputStamp(100).?);
    state.paint();
    try testing.expectEqualDeep(stamp(1), state.inputStamp(100).?);
    try testing.expect(state.confirm(pixels, pixels, 100));
    try testing.expectEqualDeep(stamp(2), state.inputStamp(100).?);

    // Covered now: this capture fails, but the last confirmed frame stands.
    try testing.expect(!state.confirm(pixels, covered, 200));
    try testing.expectEqualDeep(stamp(2), state.inputStamp(200).?);
}

test "input made before a confirmation keeps the frame before it" {
    const pixels = try testing.allocator.alloc(gate.Pixel, gate.pixel_count);
    defer testing.allocator.free(pixels);
    @memset(pixels, .{ 1, 2, 3, 255 });
    // The second confirmation is just past the 32-bit tick wrap.
    const first: u32 = std.math.maxInt(u32) - 50;
    var state: gate.Gate = .{};
    state.publish(stamp(1));
    state.paint();
    try testing.expect(state.confirm(pixels, pixels, first));
    try testing.expectEqual(null, state.inputStamp(first - 1));
    state.publish(stamp(2));
    state.paint();
    try testing.expect(state.confirm(pixels, pixels, 10));
    try testing.expectEqualDeep(stamp(1), state.inputStamp(first + 20).?);
    try testing.expectEqualDeep(stamp(1), state.inputStamp(9).?);
    try testing.expectEqualDeep(stamp(2), state.inputStamp(10).?);
    // Seeing the same frame again does not move its confirmation time.
    try testing.expect(state.confirm(pixels, pixels, 500));
    try testing.expectEqualDeep(stamp(2), state.inputStamp(20).?);
}

test "a character is injected only right after its own injected key press" {
    const injected: gate.Origin = .{ .injected = true, .made_ms = 5 };
    const posted: gate.Origin = .{ .injected = false, .made_ms = 9 };
    var key: gate.KeyPress = .{};
    try testing.expectEqualDeep(posted, key.origin(6, posted));
    _ = key.origin(4, injected);
    try testing.expectEqualDeep(injected, key.origin(6, posted));
    // Used once.
    try testing.expectEqualDeep(posted, key.origin(6, posted));
    // A press that made no character ends with its key-up.
    _ = key.origin(4, injected);
    _ = key.origin(5, injected);
    try testing.expectEqualDeep(posted, key.origin(6, posted));
}

test "frame copy keeps every byte" {
    const source = try testing.allocator.alloc(gate.Pixel, gate.pixel_count);
    defer testing.allocator.free(source);
    for (source, 0..) |*pixel, i| pixel.* = .{ @truncate(i), @truncate(i >> 8), @truncate(i *% 7 +% 1), 255 };
    const copied = try testing.allocator.alloc(gate.Pixel, gate.pixel_count);
    defer testing.allocator.free(copied);
    try gate.copyFrame(copied, source);
    try testing.expectEqualSlices(gate.Pixel, source, copied);
    try testing.expectError(error.UnsupportedWindowSurface, gate.copyFrame(copied[1..], source));
}

test "only 100% display scale is admitted" {
    try gate.admitScale(96, 1.0);
    try testing.expectError(error.UnsupportedDisplayScale, gate.admitScale(120, 1.25));
    try testing.expectError(error.UnsupportedDisplayScale, gate.admitScale(96, 1.25));
    try testing.expectError(error.UnsupportedDisplayScale, gate.admitScale(144, 1.0));
}

test "host input maps to bridge events and nothing else" {
    const Event = gate.driver.Event;
    try testing.expectEqualDeep(Event{ .pointer_down = .{ .x = 3, .y = 4 } }, gate.translate(.{ .kind = 1, .button_or_mods = 1, .x = 3, .y = 4 }).?);
    try testing.expectEqualDeep(Event{ .pointer_up = .{ .x = 3, .y = 4 } }, gate.translate(.{ .kind = 2, .button_or_mods = 1, .x = 3, .y = 4 }).?);
    try testing.expectEqual(Event.cancel_pointer, gate.translate(.{ .kind = 1, .button_or_mods = 2 }).?);
    try testing.expectEqual(null, gate.translate(.{ .kind = 0, .button_or_mods = 0, .x = 3 }));
    try testing.expectEqual(Event.focus_next, gate.translate(.{ .kind = 4, .button_or_mods = 0, .key = 9 }).?);
    try testing.expectEqual(Event.enter, gate.translate(.{ .kind = 4, .button_or_mods = 0, .key = 13 }).?);
    try testing.expectEqual(Event.backspace, gate.translate(.{ .kind = 4, .button_or_mods = 0, .key = 8 }).?);
    try testing.expectEqual(Event.back, gate.translate(.{ .kind = 4, .button_or_mods = 4, .key = 0x25 }).?);
    try testing.expectEqual(Event.forward, gate.translate(.{ .kind = 4, .button_or_mods = 4, .key = 0x27 }).?);
    try testing.expectEqual(null, gate.translate(.{ .kind = 4, .button_or_mods = 0, .key = 0x25 }));
    try testing.expectEqual(null, gate.translate(.{ .kind = 4, .button_or_mods = 2, .key = 8 }));
    try testing.expectEqualStrings("&", gate.translate(.{ .kind = 6, .button_or_mods = 0, .text = "&" }).?.text.slice());
    // The Tab character that follows the Tab key, and pasted text.
    try testing.expectEqual(null, gate.translate(.{ .kind = 6, .button_or_mods = 0, .text = "\t" }));
    try testing.expectEqual(null, gate.translate(.{ .kind = 6, .button_or_mods = 2, .text = "paste" }));
}

/// Focus and hit testing never render or fetch, so the session needs real
/// control boxes but no fonts, frame or server.
fn formSession() !gate.core.Session {
    var facts: painter.OwnedFormSubmitSurface = .{
        .action = .{},
        .field_name = .{},
        .required = true,
        .submit_name = null,
        .submit_value = .{},
        .submit_id = .{},
        .input_box = .{ .x = 10, .y = 10, .width = 90, .height = 25 },
        .submit_box = .{ .x = 105, .y = 10, .width = 50, .height = 25 },
    };
    facts.submit_id.bytes[0..2].* = "go".*;
    facts.submit_id.len = 2;
    var options = painter.default_options;
    options.width = gate.width;
    options.height = gate.height;
    return .{
        .host = .{
            .gpa = testing.failing_allocator,
            .io = testing.io,
            .port = 1,
            .start = try gate.journey.Path.absolute("/start"),
            .sheet_path = "",
            .sheet_sha256 = @splat(0),
            .options = options,
            .prefs = .{ .owned_form_value = .{ .document_sha256 = @splat(3), .input_id = "query", .value = "" } },
            .fonts = undefined,
            .result = .{ .target = "", .body_sha256 = @splat(0) },
            .native_nonce = nonce,
        },
        .state = .{ .frame_bytes = &.{}, .bgra = null, .facts = facts },
        .original_html = "",
        .original_css = "",
    };
}

test "pointer activates a control only when pressed and released on it" {
    var session = try formSession();
    var bridge: gate.driver.Bridge = .{ .session = &session, .nonce = nonce };
    const field: gate.driver.Event = .{ .pointer_down = .{ .x = 20, .y = 20 } };
    try bridge.window(.{ .confirmed = stamp(1), .kind = field });
    try bridge.window(.{ .confirmed = stamp(1), .kind = .{ .pointer_up = .{ .x = 120, .y = 20 } } });
    try testing.expectEqual(@as(u64, 1), session.observe().revision);
    try testing.expect(!session.observe().focused);
    try bridge.window(.{ .confirmed = stamp(1), .kind = field });
    try bridge.window(.{ .confirmed = stamp(1), .kind = .{ .pointer_up = .{ .x = 21, .y = 21 } } });
    try testing.expectEqual(@as(u64, 2), session.observe().revision);
    try testing.expect(session.observe().focused);
}

test "window input for a replaced frame changes nothing" {
    var session = try formSession();
    var bridge: gate.driver.Bridge = .{ .session = &session, .nonce = nonce };
    try testing.expectError(error.StaleReference, bridge.window(.{ .confirmed = stamp(2), .kind = .focus_next }));
    try testing.expectError(error.StaleReference, bridge.window(.{ .confirmed = stamp(2), .kind = .{ .pointer_down = .{ .x = 20, .y = 20 } } }));
    try testing.expectEqual(null, bridge.pointer.armed);
    var resized = stamp(1);
    resized.width += 1;
    try testing.expectError(error.StaleReference, bridge.window(.{ .confirmed = resized, .kind = .focus_next }));
    try testing.expectEqual(@as(u64, 1), session.observe().revision);
    try bridge.window(.{ .confirmed = stamp(1), .kind = .focus_next });
    try testing.expect(session.observe().focused);
    try testing.expectError(error.UnsupportedWindowKey, bridge.window(.{ .confirmed = stamp(2), .kind = .focus_next }));
}

test "agent command from an earlier revision changes nothing" {
    var session = try formSession();
    var bridge: gate.driver.Bridge = .{ .session = &session, .nonce = nonce };
    const old = (try bridge.observe()).submitter.?;
    try bridge.agent(.{ .focus = (try bridge.observe()).field.? });
    try testing.expectError(error.StaleReference, bridge.agent(.{ .submit = old }));
    try testing.expectEqual(@as(u64, 2), session.observe().revision);
}

const Desktop = struct {
    source: *const [gate.pixel_count]gate.Pixel,
    state: enum { shown, covered, hidden, gone, resized, broken } = .shown,

    pub fn capture(self: *const Desktop, out: []gate.Pixel) error{ WindowHidden, CaptureSize, WindowGone, CaptureFailed }!void {
        switch (self.state) {
            .shown => @memcpy(out, self.source),
            .covered => @memset(out, .{ 9, 9, 9, 255 }),
            .hidden => return error.WindowHidden,
            .gone => return error.WindowGone,
            .resized => return error.CaptureSize,
            .broken => return error.CaptureFailed,
        }
    }

    pub fn now(_: *const Desktop) u32 {
        return 100;
    }
};

test "an agent command for a frame that is not shown is refused, and works once it is shown" {
    const io = testing.io;
    var session = try formSession();
    var bridge: gate.driver.Bridge = .{ .session = &session, .nonce = nonce };
    const shown = try testing.allocator.create(gate.Presentation);
    defer testing.allocator.destroy(shown);
    shown.* = .{};
    @memset(&shown.pixels, .{ 1, 2, 3, 255 });
    shown.gate.publish(stamp(1));
    var desktop: Desktop = .{ .source = &shown.pixels };
    // The host has not painted the frame yet.
    try testing.expect(!(try shown.look(io, &desktop)).matched);
    shown.gate.paint();
    // Hidden before its first confirmation: it keeps waiting.
    desktop.state = .hidden;
    try testing.expectEqualDeep(gate.Presentation.Sight{ .matched = false }, shown.look(io, &desktop));
    try testing.expect(shown.waiting(io));
    desktop.state = .shown;
    try testing.expectEqualDeep(gate.Presentation.Sight{ .matched = true, .confirmed = stamp(1) }, shown.look(io, &desktop));
    try testing.expectEqualDeep(gate.Presentation.Sight{ .matched = true }, shown.look(io, &desktop));

    const field = (try bridge.observe()).field.?;
    var buffer: [512]u8 = undefined;
    const line = try std.fmt.bufPrint(&buffer, "{{\"command\":\"focus\",\"revision\":1,\"nonce\":\"{s}\",\"stable_id\":\"{s}\"}}", .{
        std.fmt.bytesToHex(nonce, .lower), std.fmt.bytesToHex(field.stable_id, .lower),
    });
    const before = shown.gate;
    for ([_]@TypeOf(desktop.state){ .hidden, .covered }) |state| {
        desktop.state = state;
        const seen = shown.look(io, &desktop);
        try testing.expectEqualDeep(gate.Presentation.Sight{ .matched = false }, seen);
        const outcome = gate.agentLine(testing.allocator, &bridge, (try seen).matched, line);
        try testing.expectError(error.FrameNotVisible, outcome);
        try testing.expectEqualDeep(before, shown.gate);
        try testing.expectEqual(@as(u64, 1), session.observe().revision);
        try testing.expect(!session.observe().focused);
    }
    try testing.expect(gate.refused(error.FrameNotVisible));
    desktop.state = .shown;
    try gate.agentLine(testing.allocator, &bridge, (try shown.look(io, &desktop)).matched, line);
    try testing.expectEqual(@as(u64, 2), session.observe().revision);
    try testing.expect(session.observe().focused);
}

test "a desktop that cannot be read ends the pilot" {
    const shown = try testing.allocator.create(gate.Presentation);
    defer testing.allocator.destroy(shown);
    shown.* = .{};
    shown.gate.publish(stamp(1));
    shown.gate.paint();
    var desktop: Desktop = .{ .source = &shown.pixels };
    for ([_]@TypeOf(desktop.state){ .gone, .resized, .broken }, [_]anyerror{ error.WindowGone, error.CaptureSize, error.CaptureFailed }) |state, failure| {
        desktop.state = state;
        try testing.expectError(failure, shown.look(testing.io, &desktop));
        try testing.expect(!gate.refused(failure));
    }
    try testing.expect(gate.refused(error.NoConfirmedFrame) and gate.refused(error.StaleReference));
}

test "loopback server returns the pinned files and records exact requests" {
    const server = try testing.allocator.create(loopback.Server);
    defer testing.allocator.destroy(server);
    try server.start(testing.io);
    {
        defer server.stop();
        const body = try testing.allocator.alloc(u8, painter.document_byte_limit);
        defer testing.allocator.free(body);
        const page = try transport.fetchDocumentWithMetadataAt(testing.io, server.port, "/start", body);
        try testing.expectEqualStrings(@embedFile("named.html"), page.body);
        try testing.expect(server.exact(1));
        const sheet = try transport.fetchStylesheetAt(testing.io, server.port, "/start", "/theme.css", body);
        try testing.expectEqualStrings(@embedFile("theme.css"), sheet);
        try testing.expect(server.exact(2) and !server.exact(1));
        try testing.expectStringStartsWith(server.requests[0].raw(), "GET /start HTTP/1.1\r\n");
        try testing.expectStringEndsWith(server.requests[0].raw(), "\r\n\r\n");
        try testing.expectError(error.UnexpectedStatus, transport.fetchDocumentAt(testing.io, server.port, "/other", body));
        try testing.expect(!server.exact(3));
        try testing.expectEqualStrings("GET /other HTTP/1.1", server.requests[2].line());
    }
}

fn stopServer(server: *loopback.Server, stopped: *std.atomic.Value(bool)) void {
    server.stop();
    stopped.store(true, .release);
}

test "an idle client cannot hold up stop" {
    const io = testing.io;
    const server = try testing.allocator.create(loopback.Server);
    defer testing.allocator.destroy(server);
    try server.start(io);
    // Accepted, then silent: the server is waiting for its first line.
    const client = try server.listener.socket.address.connect(io, .{ .mode = .stream });
    try std.Io.sleep(io, .fromMilliseconds(1000), .awake);
    var stopped: std.atomic.Value(bool) = .init(false);
    const stopper = try std.Thread.spawn(.{}, stopServer, .{ server, &stopped });
    var waited_ms: u32 = 0;
    while (!stopped.load(.acquire) and waited_ms < 5000) : (waited_ms += 10) try std.Io.sleep(io, .fromMilliseconds(10), .awake);
    const in_time = stopped.load(.acquire);
    // Hanging up frees a server that is still reading, so this test always ends.
    client.close(io);
    stopper.join();
    try testing.expect(in_time);
    // The client was being read when stop cut it off.
    try testing.expect(server.broken);
}

fn get(server: *loopback.Server, target: []const u8) !void {
    const stream = try server.listener.socket.address.connect(testing.io, .{ .mode = .stream });
    defer stream.close(testing.io);
    var buffer: [256]u8 = undefined;
    var writer = stream.writer(testing.io, &buffer);
    try writer.interface.print("GET {s} HTTP/1.1\r\nHost: 127.0.0.1:{d}\r\n\r\n", .{ target, server.port });
    try writer.interface.flush();
    var input: [256]u8 = undefined;
    var reader = stream.reader(testing.io, &input);
    _ = try reader.interface.discardRemaining();
}

test "a request after the last expected one spoils the final count" {
    const server = try testing.allocator.create(loopback.Server);
    defer testing.allocator.destroy(server);
    try server.start(testing.io);
    {
        defer server.stop();
        for (loopback.expected_targets) |target| try get(server, target);
        try testing.expect(server.exact(loopback.expected_targets.len));
        try get(server, "/start");
    }
    try testing.expect(!server.exact(loopback.expected_targets.len));
}

test "requests agree only when every byte but the Host port does" {
    const same = loopback.sameRequest;
    const a = "GET /start HTTP/1.1\r\nHost: 127.0.0.1:5000\r\nAccept: text/html\r\n\r\n";
    try testing.expect(same(a, 5000, "GET /start HTTP/1.1\r\nHost: 127.0.0.1:61234\r\nAccept: text/html\r\n\r\n", 61234));
    try testing.expect(!same(a, 5000, "GET /start HTTP/1.1\r\nHost: 127.0.0.1:61234\r\nAccept: text/css\r\n\r\n", 61234));
    try testing.expect(!same(a, 5000, "GET /start?5000 HTTP/1.1\r\nHost: 127.0.0.1:61234\r\nAccept: text/html\r\n\r\n", 61234));
    // A Host naming any port but the server's own.
    try testing.expect(!same(a, 5000, a, 61234));
}
