//! `window.open`, `close` and `opener`. What script gets of a window of another page is a view as of a
//! window of another origin; `cross_origin.zig`.

const std = @import("std");
const js_mod = @import("js");
const Bridge = @import("../bridge.zig").Bridge;
const cross_origin = @import("cross_origin.zig");
const documents = @import("documents.zig");
const members = @import("members.zig");
const popups = @import("../engine/popups.zig");
const shared = @import("shared.zig");
const BrowserEngine = @import("../engine.zig").BrowserEngine;

const Call = members.Call;
const Value = js_mod.Value;

const window: []const members.Member = &.{
    members.method("open", 0, open),
    members.method("close", 0, close),
};

pub fn install(self: *Bridge) !void {
    try members.add(self, self.window_obj.?, .Window, window);
}

fn textOr(it: *Call, i: usize, default: []const u8) ![]const u8 {
    if (it.arg(i) == .undefined) return default;
    const text = (try it.vm.toUsvString(it.args[i])).bytes;
    try it.vm.chargeBytes(text.len);
    return text;
}

fn open(it: *Call) !Value {
    const raw = std.mem.trim(u8, try textOr(it, 0, ""), " \t\r\n\x0c");
    const target = try textOr(it, 1, "_blank");
    const features = try textOr(it, 2, "");
    const own = it.bridge.main();
    if (own.dom.is_closed) return .null_val;
    const entry = shared.entry(it.bridge);
    var engine: BrowserEngine = .{ .state = .of(own) };
    const st = engine.state;

    const url: ?[]u8 = if (raw.len == 0) null else url: {
        const base = try documents.baseOf(entry, entry.dom.root);
        defer st.allocator.free(base);
        break :url try documents.resolve(entry, base, raw, entry.encoding) orelse return it.fail("SyntaxError", "Unable to open a window with invalid URL '{s}'.", .{raw});
    };
    defer if (url) |text| st.allocator.free(text);
    const wish: Features = .parse(features);
    const name = if (target.len == 0) "_blank" else target;
    var wanted: popups.Wanted = .{
        .name = name,
        .features = features,
        .width = wish.width,
        .height = wish.height,
        .has_opener = !wish.is_closed and !wish.is_secret,
        .has_referrer = !wish.is_secret,
    };
    // Scripts in addresses are not supported, and such a window stays empty.
    if (url) |text| if (!std.ascii.startsWithIgnoreCase(text, "javascript:")) {
        wanted.url = text;
    };
    const chosen: Value = switch (popups.choose(own, name)) {
        .refused => return .null_val,
        .window => |known| known: {
            // Without a host for windows it would be the own one.
            if (known == own and popups.hostOf(own) == null and !isOwn(name)) return .null_val;
            if (url) |text| if (!try cross_origin.sendTo(it.vm, own, known, text)) return .null_val;
            break :known .{ .object = try cross_origin.seenBy(it.bridge, known) };
        },
        .popup => |number| known: {
            if (url != null) {
                engine.checkUrlAllowed(wanted.url) catch |err| return it.bridge.refused(err, .null_val);
                popups.send(st, number, &wanted) catch |err| if (err != error.SecurityError) return err;
            }
            break :known .{ .object = try cross_origin.seenPopup(it.bridge, number) };
        },
        .new => made: {
            engine.checkUrlAllowed(wanted.url) catch |err| return it.bridge.refused(err, .null_val);
            const number = try popups.open(st, &wanted) orelse return .null_val;
            break :made if (wanted.has_opener) .{ .object = try cross_origin.seenPopup(it.bridge, number) } else .null_val;
        },
    };
    return if (wanted.has_opener) chosen else .null_val;
}

fn isOwn(name: []const u8) bool {
    for ([_][]const u8{ "_self", "_parent", "_top" }) |known| if (std.ascii.eqlIgnoreCase(name, known)) return true;
    return false;
}

/// HTML, "tokenize the features argument", as far as anything follows from them.
const Features = struct {
    width: ?u32 = null,
    height: ?u32 = null,
    is_closed: bool = false,
    is_secret: bool = false,

    /// As in Chrome.
    const min_side = 100;
    const max_side = 16_384;

    fn parse(text: []const u8) Features {
        var self: Features = .{};
        var words = std.mem.tokenizeAny(u8, text, ", \t\r\n\x0c");
        while (words.next()) |word| {
            const at = std.mem.indexOfScalar(u8, word, '=') orelse word.len;
            const name, const value = .{ word[0..at], if (at < word.len) word[at + 1 ..] else "" };
            if (std.ascii.eqlIgnoreCase(name, "noopener")) self.is_closed = isSet(value);
            if (std.ascii.eqlIgnoreCase(name, "noreferrer")) self.is_secret = isSet(value);
            if (std.ascii.eqlIgnoreCase(name, "width") or std.ascii.eqlIgnoreCase(name, "innerwidth")) self.width = side(value);
            if (std.ascii.eqlIgnoreCase(name, "height") or std.ascii.eqlIgnoreCase(name, "innerheight")) self.height = side(value);
        }
        return self;
    }

    fn isSet(value: []const u8) bool {
        return value.len == 0 or std.ascii.eqlIgnoreCase(value, "yes") or std.ascii.eqlIgnoreCase(value, "true") or number(value) != 0;
    }

    fn side(value: []const u8) ?u32 {
        const wanted = number(value);
        return if (wanted == 0) null else std.math.clamp(wanted, min_side, max_side);
    }

    /// The digits that it begins with.
    fn number(value: []const u8) u32 {
        var end: usize = 0;
        while (end < value.len and std.ascii.isDigit(value[end])) end += 1;
        return std.fmt.parseInt(u32, value[0..end], 10) catch if (end == 0) 0 else max_side;
    }
};

/// A frame closes with its element.
fn close(it: *Call) !Value {
    const own = it.bridge.main();
    if (own.dom.is_closed or own.parent != null) return .undefined;
    if (popups.hostOf(own)) |host| try host.close(host.ctx);
    return .undefined;
}

test "features say how large a window is and what it has of its opener" {
    const testing = std.testing;
    try testing.expectEqual(Features{ .width = 300, .height = 100 }, Features.parse("popup, width=300.5,innerHeight=5"));
    try testing.expectEqual(Features{ .width = Features.max_side, .is_closed = true }, Features.parse("noopener width=99999999999,height=x"));
    try testing.expectEqual(Features{ .is_secret = true }, Features.parse("NoReferrer=yes,noopener=0"));
}
