//! Bounded initial standalone HTML img selection for an offline document.
//! This entry has no resolver, transport, script executor or image decoder.
//! The returned attribute string is not a request or a currentSrc URL.
const std = @import("std");
const tree = @import("browser_tree");
const responsive = @import("painter").OfflineImageCapture.ResponsiveSizes;
const limits: tree.Limits = .{ .bytes = 64 * 1024, .nodes = 4096, .depth = 128 };
const Image = struct {
    row: usize,
    srcset: ?[]const u8,
    selected: []const u8,
    candidates: usize,
    discarded: usize,
};
const Report = struct {
    schema: []const u8 = "zig-image-sources/1",
    source_sha256: [64]u8,
    viewport: u32,
    dpr: f32,
    images: []const Image,
};

fn html(row: tree.DomRow, local: []const u8) bool {
    return row.kind == .element and std.mem.eql(u8, row.namespace orelse "", "http://www.w3.org/1999/xhtml") and
        std.mem.eql(u8, row.value, local);
}

fn attribute(row: tree.DomRow, name: []const u8) ?[]const u8 {
    for (row.attributes) |attr| {
        if (attr.namespace == null and std.mem.eql(u8, attr.name, name)) return attr.value;
    }
    return null;
}

fn inspect(a: std.mem.Allocator, source: []const u8, width: u32, dpr: f32) !Report {
    const rows = try tree.parseDom(a, source, limits);
    var images: std.ArrayList(Image) = .empty;
    for (rows, 0..) |row, index| {
        if (!html(row, "img")) continue;
        if (row.parent) |parent| {
            if (html(rows[parent], "picture")) return error.UnsupportedImageSourcePicture;
        }
        const list = attribute(row, "srcset");
        const result = try responsive.passive(list, attribute(row, "src"), attribute(row, "sizes"), width, dpr);
        try images.append(a, .{
            .row = index,
            .srcset = list,
            .selected = result.selected,
            .candidates = result.count,
            .discarded = result.discarded,
        });
    }
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(source, &digest, .{});
    return .{
        .source_sha256 = std.fmt.bytesToHex(digest, .lower),
        .viewport = width,
        .dpr = dpr,
        .images = images.items,
    };
}

pub fn run(init: std.process.Init, args: []const []const u8) !void {
    const invalid = error.InvalidImageSourceOptions;
    if (args.len != 2 or args[0].len > 4 or args[1].len > 16) return invalid;
    for (args[0]) |c| if (!std.ascii.isDigit(c)) return invalid;
    const width = std.fmt.parseInt(u32, args[0], 10) catch return invalid;
    const dpr = responsive.sources.nonNegativeNumber(args[1]) orelse return invalid;
    if (width == 0 or width > 4096 or dpr <= 0 or dpr > 16) return invalid;

    var arena = std.heap.ArenaAllocator.init(init.gpa);
    defer arena.deinit();
    const a = arena.allocator();
    var buf: [4096]u8 = undefined;
    var stdin = std.Io.File.stdin().reader(init.io, &buf);
    const source = stdin.interface.allocRemaining(a, .limited(limits.bytes + 1)) catch |err| switch (err) {
        error.StreamTooLong => return error.InputTooLarge,
        else => return err,
    };
    const result = try inspect(a, source, width, dpr);
    var out: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &out);
    try std.json.Stringify.value(result, .{}, &stdout.interface);
    try stdout.interface.writeByte('\n');
    try stdout.interface.flush();
}
