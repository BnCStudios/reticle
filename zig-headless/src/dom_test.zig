const std = @import("std");
const dom = @import("dom");
const sinebar = @import("sinebar");

fn allocationCase(a: std.mem.Allocator) !void {
    const doc = try dom.parse(a, "<html><body><p>hello</p></body></html>", .{});
    defer doc.deinit(a);
    doc.assertInvariants();
}

test "Sinebar covers every allocation failure in DOM construction" {
    try sinebar.checkAllAllocationFailures(std.testing.allocator, allocationCase, .{});
}

test "Sinebar seed replays identical outcomes for valid and invalid inputs" {
    var env = sinebar.Env.initSeeded(0x6d_31);
    var serialized_a: [4096]u8 = undefined;
    var serialized_b: [4096]u8 = undefined;
    for (0..256) |_| {
        const len = @as(usize, @intCast(env.prng.next() % 64));
        var input: [160]u8 = undefined;
        @memcpy(input[0..3], "<p>");
        for (input[3..][0..len]) |*b| {
            const alphabet = "abc <>/!-_'\"0123456789\r\n";
            b.* = alphabet[@as(usize, @intCast(env.prng.next() % alphabet.len))];
        }
        @memcpy(input[len + 3 ..][0..4], "</p>");
        const src = input[0 .. len + 7];
        const a = dom.parse(std.testing.allocator, src, .{});
        const b = dom.parse(std.testing.allocator, src, .{});
        if (a) |d| {
            defer d.deinit(std.testing.allocator);
            const mirror = try b;
            defer mirror.deinit(std.testing.allocator);
            d.assertInvariants();
            mirror.assertInvariants();
            var w1 = std.Io.Writer.fixed(&serialized_a);
            var w2 = std.Io.Writer.fixed(&serialized_b);
            try std.json.Stringify.value(d.nodes, .{}, &w1);
            try std.json.Stringify.value(mirror.nodes, .{}, &w2);
            try std.testing.expectEqualSlices(u8, w1.buffered(), w2.buffered());
        } else |err| {
            if (b) |unexpected| {
                unexpected.deinit(std.testing.allocator);
                return error.UnexpectedSuccess;
            } else |other_err| {
                try std.testing.expectEqual(err, other_err);
            }
        }
    }
}
