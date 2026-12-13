//! Bounded initial HTML img and picture selection for an offline document.
//! This entry has no resolver, transport, script executor or image decoder.
//! The returned attribute string is not a request or a currentSrc URL.
const std = @import("std");
const tree = @import("browser_tree");
const responsive = @import("painter").OfflineImageCapture.ResponsiveSizes;
const picture = @import("painter").OfflineImageCapture.InitialPicture;
const limits: tree.Limits = .{ .bytes = 64 * 1024, .nodes = 4096, .depth = 128 };
const Image = struct {
    row: usize,
    srcset: ?[]const u8,
    selected: []const u8,
    candidates: usize,
    discarded: usize,
    picture_source: ?usize,
};
const Report = struct {
    schema: []const u8 = "zig-image-sources/1",
    source_sha256: [64]u8,
    viewport: u32,
    viewport_height: u32,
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

const PictureState = union(enum) {
    open,
    held: anyerror,
    chosen: struct { row: usize, facts: responsive.Observation },
};

fn inspect(a: std.mem.Allocator, source: []const u8, view: picture.View) !Report {
    const rows = try tree.parseDom(a, source, limits);
    // Indexed by the actual parent, not ancestor or last SOURCE globally.
    // A chosen or held roster entry is computed once per PICTURE. Later
    // direct children are ignored until a new PICTURE starts.
    const states = try a.alloc(PictureState, rows.len);
    @memset(states, .open);
    var images: std.ArrayList(Image) = .empty;
    for (rows, 0..) |row, index| {
        const pic: ?*PictureState = if (row.parent) |parent|
            (if (html(rows[parent], "picture")) &states[parent] else null)
        else
            null;
        if (html(row, "source")) {
            if (pic) |slot| switch (slot.*) {
                .open => {
                    const selected = picture.select(.{
                        .srcset = attribute(row, "srcset"),
                        .sizes = attribute(row, "sizes"),
                        .media = attribute(row, "media"),
                        .mime = attribute(row, "type"),
                    }, view) catch |err| {
                        // No image means no observable image-source decision.
                        slot.* = .{ .held = err };
                        continue;
                    };
                    if (selected) |facts| slot.* = .{ .chosen = .{ .row = index, .facts = facts } };
                },
                else => {},
            };
            continue;
        }
        if (!html(row, "img")) continue;
        const list = attribute(row, "srcset");
        var selected_row: ?usize = null;
        const result = pick: {
            if (pic) |slot| switch (slot.*) {
                .held => |err| return err,
                .chosen => |choice| {
                    selected_row = choice.row;
                    break :pick choice.facts;
                },
                .open => {},
            };
            break :pick try responsive.passive(list, attribute(row, "src"), attribute(row, "sizes"), view.width, view.dpr);
        };
        try images.append(a, .{
            .row = index,
            .srcset = list,
            .selected = result.selected,
            .candidates = result.count,
            .discarded = result.discarded,
            .picture_source = selected_row,
        });
    }
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(source, &digest, .{});
    return .{
        .source_sha256 = std.fmt.bytesToHex(digest, .lower),
        .viewport = view.width,
        .viewport_height = view.height,
        .dpr = view.dpr,
        .images = images.items,
    };
}

fn dimension(raw: []const u8) !u32 {
    const invalid = error.InvalidImageSourceOptions;
    if (raw.len == 0 or raw.len > 4) return invalid;
    for (raw) |c| if (!std.ascii.isDigit(c)) return invalid;
    const pixels = std.fmt.parseInt(u32, raw, 10) catch return invalid;
    return if (pixels > 0 and pixels <= 4096) pixels else invalid;
}

pub fn run(init: std.process.Init, args: []const []const u8) !void {
    const invalid = error.InvalidImageSourceOptions;
    if ((args.len != 2 and args.len != 3) or args[1].len > 16) return invalid;
    const width = try dimension(args[0]);
    const height = if (args.len == 3) try dimension(args[2]) else 600;
    const dpr = responsive.sources.nonNegativeNumber(args[1]) orelse return invalid;
    if (dpr <= 0 or dpr > 16) return invalid;

    var arena = std.heap.ArenaAllocator.init(init.gpa);
    defer arena.deinit();
    const a = arena.allocator();
    var buf: [4096]u8 = undefined;
    var stdin = std.Io.File.stdin().reader(init.io, &buf);
    const source = stdin.interface.allocRemaining(a, .limited(limits.bytes + 1)) catch |err| switch (err) {
        error.StreamTooLong => return error.InputTooLarge,
        else => return err,
    };
    const result = try inspect(a, source, .{ .width = width, .height = height, .dpr = dpr });
    var out: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &out);
    try std.json.Stringify.value(result, .{}, &stdout.interface);
    try stdout.interface.writeByte('\n');
    try stdout.interface.flush();
}
