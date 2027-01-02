//! Adapt the pinned Sluice client and HTTP/1 encoder together. Refuse a
//! changed source layout so an upgrade cannot silently restore one limit.
const std = @import("std");

pub fn main(init: std.process.Init) !void {
    const a = init.arena.allocator();
    const args = try init.minimal.args.toSlice(a);
    const cwd = std.Io.Dir.cwd();
    const client = try cwd.readFileAlloc(init.io, args[1], a, .unlimited);
    const wire = try cwd.readFileAlloc(init.io, args[3], a, .unlimited);
    const budget = "2 * 1024 * 1024";
    const updated = try apply(a, args[1], client, &.{
        // HttpConnection sizes its stack buffers from the public constant.
        .{ "/// Longest URL accepted by `fetch`.\npub const url_bytes_max = 8192;", "pub const url_bytes_max = 8192;\nconst fetch_url_bytes_max = " ++ budget ++ ";" },
        .{ "if (text.len > url_bytes_max)", "if (text.len > fetch_url_bytes_max)" },
        // Reticle always supplies a slash after the authority. Only an implicit
        // slash needs storage in Url.parse, even for an otherwise very long URL.
        .{ "var path_buf: [url_bytes_max + 1]u8 = undefined;", "var path_buf: [1]u8 = undefined;" },
        .{ "scratch: [scratch_bytes]u8,", "scratch: []u8," },
        .{
            "exchange.url = target;",
            \\exchange.url = target;
            \\    exchange.scratch = try gpa.alloc(u8, scratch_bytes + target.target.len);
            \\    defer {
            \\        std.crypto.secureZero(u8, exchange.scratch);
            \\        gpa.free(exchange.scratch);
            \\    }
        },
        .{ "}, &self.scratch, self.response_buf);", "}, self.scratch, self.response_buf);" },
    });
    const encoder = try apply(a, args[3], wire, &.{
        .{ "const target_bytes_max = 8192;", "const target_bytes_max = " ++ budget ++ ";" },
    });
    try cwd.writeFile(init.io, .{ .sub_path = args[2], .data = updated });
    try cwd.writeFile(init.io, .{ .sub_path = args[4], .data = encoder });
}

fn apply(a: std.mem.Allocator, path: []const u8, input: []const u8, edits: []const [2][]const u8) ![]const u8 {
    var text = input;
    for (edits) |edit| {
        const matches = std.mem.count(u8, text, edit[0]);
        if (matches != 1) {
            std.log.err("{s}: expected one match for '{s}', found {d}", .{ path, edit[0], matches });
            return error.UnexpectedSluiceSource;
        }
        text = try std.mem.replaceOwned(u8, a, text, edit[0], edit[1]);
    }
    return text;
}
