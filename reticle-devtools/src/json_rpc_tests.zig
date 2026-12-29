const std = @import("std");
const json_rpc = @import("devtools").json_rpc;

const testing = std.testing;

test "a JSON string escapes what it must and copies the rest" {
    const gpa = testing.allocator;
    var w: json_rpc.JsonWriter = .init(gpa);
    defer w.deinit();
    try w.string("");
    try w.string("plain \u{e9}\u{1f600}\x7f");
    try w.string("\"a\\b\n\r\t\x08\x0c\x00\x1f\"");
    try testing.expectEqualStrings("\"\"" ++ "\"plain \u{e9}\u{1f600}\x7f\"" ++
        "\"\\\"a\\\\b\\n\\r\\t\\b\\f\\u0000\\u001f\\\"\"", w.buf.items);

    // Every character, alone and between others, reads back as it was.
    for (0..0x80) |c| {
        const text = [_]u8{ @intCast(c), 'x', @intCast(c), @intCast(c) };
        w.buf.clearRetainingCapacity();
        try w.string(&text);
        const back = try std.json.parseFromSlice([]const u8, gpa, w.buf.items, .{});
        defer back.deinit();
        try testing.expectEqualStrings(&text, back.value);
    }
}

fn dataResponse(gpa: std.mem.Allocator, id: ?i64, bytes: []const u8) !void {
    const reply = try json_rpc.formatDataResponse(gpa, id, bytes);
    defer gpa.free(reply);
    const back = try std.json.parseFromSlice(struct { id: ?i64, result: struct { data: []const u8 } }, testing.allocator, reply, .{});
    defer back.deinit();
    try testing.expectEqual(id, back.value.id);
    var decoded: [64]u8 = undefined;
    const decoder = std.base64.standard.Decoder;
    const len = try decoder.calcSizeForSlice(back.value.result.data);
    try decoder.decode(decoded[0..len], back.value.result.data);
    try testing.expectEqualSlices(u8, bytes, decoded[0..len]);
}

test "a reply with data holds the bytes in base64" {
    const bytes = "\x00\xff\x10 picture \xfe\xed";
    for (0..bytes.len + 1) |len| try dataResponse(testing.allocator, @intCast(len), bytes[0..len]);
    // The longest id there is.
    try testing.checkAllAllocationFailures(testing.allocator, dataResponse, .{ @as(?i64, std.math.minInt(i64)), bytes });
    const reply = try json_rpc.formatDataResponse(testing.allocator, null, "abcd");
    defer testing.allocator.free(reply);
    try testing.expectEqualStrings("{\"id\":null,\"result\":{\"data\":\"YWJjZA==\"}}", reply);
}

test "numbers of any size are written in full" {
    var w: json_rpc.JsonWriter = .init(testing.allocator);
    defer w.deinit();
    try w.float(-std.math.floatMax(f64));
    try testing.expectEqual(-std.math.floatMax(f64), try std.fmt.parseFloat(f64, w.buf.items));
}

test "a full queue gives up spare events first, and never an answer" {
    var queue = json_rpc.EventQueue.init(std.testing.allocator, 3);
    defer queue.deinit();
    try queue.push("first", "{}");
    try queue.pushAnswer(try std.testing.allocator.dupe(u8, "answer"));
    try queue.pushSpare("spare", "{}");
    try queue.push("second", "{}");
    try queue.push("third", "{}");
    for ([_][]const u8{ "answer", "{\"method\":\"second\",\"params\":{}}", "{\"method\":\"third\",\"params\":{}}" }) |expected| {
        const item = queue.popFront() orelse "nothing";
        defer if (!std.mem.eql(u8, item, "nothing")) std.testing.allocator.free(item);
        try std.testing.expectEqualStrings(expected, item);
    }
    try std.testing.expectEqual(0, queue.len());
}

test "numbers are written as script writes them" {
    var w = json_rpc.JsonWriter.init(std.testing.allocator);
    defer w.deinit();
    for ([_]f64{ 0.1, 81.875, 5, 1e21, 5e-324 }) |v| {
        try w.number(v);
        try w.byte(' ');
    }
    try std.testing.expectEqualStrings("0.1 81.875 5 1e+21 5e-324 ", w.buf.items);
}

test "an event for one client stays, says for whom it is, and keeps its place" {
    var queue = json_rpc.EventQueue.init(std.testing.allocator, 4);
    defer queue.deinit();
    var expected: usize = 0;
    var pushed: usize = 0;
    for (0..40) |round| {
        for (0..3) |_| {
            var name: [8]u8 = undefined;
            try queue.pushFor(pushed % 5, try std.fmt.bufPrint(&name, "N.{d}", .{pushed}), "{}");
            pushed += 1;
        }
        for (0..if (round < 20) 2 else 4) |_| {
            const event = queue.next().?;
            defer std.testing.allocator.free(event.text);
            try std.testing.expectEqual(expected % 5, event.client.?);
            var text: [40]u8 = undefined;
            try std.testing.expectEqualStrings(try std.fmt.bufPrint(&text, "{{\"method\":\"N.{d}\",\"params\":{{}}}}", .{expected}), std.mem.trimEnd(u8, event.text, "\n"));
            expected += 1;
        }
        try std.testing.expectEqual(pushed - expected, queue.len());
    }
    try std.testing.expectEqual(null, queue.next());
    try queue.push("N.all", "{}");
    const last = queue.next().?;
    defer std.testing.allocator.free(last.text);
    try std.testing.expectEqual(null, last.client);
}
