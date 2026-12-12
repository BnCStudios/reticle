//! Inventory for linked @container and @starting-style guards. Its
//! ASCII-folded names and negative evidence are not a general CSS selector
//! index. The host checks document and capture eligibility before calling.
const std = @import("std");
const dom = @import("dom");
const cascade = @import("cascade");
const attrs = @import("source_attributes.zig");
const indexed_source = @import("indexed_source.zig");
const NodeInfo = indexed_source.NodeInfo;
const AttributeBuffer = attrs.AttributeBuffer;
const asciiEntity = attrs.asciiEntity;
const styleTag = indexed_source.styleTag;

pub const CaptureClassInventory = struct {
    names: std.StringHashMapUnmanaged(void) = .empty,
    attr_names: std.StringHashMapUnmanaged(void) = .empty,
    attrs_verified: bool = false,

    pub fn hasAttribute(ptr: *const anyopaque, name: []const u8) bool {
        const self: *const CaptureClassInventory = @ptrCast(@alignCast(ptr));
        if (!self.attrs_verified or name.len > 64) return true;
        var folded: [64]u8 = undefined;
        return self.attr_names.contains(std.ascii.lowerString(&folded, name));
    }

    pub fn contains(ptr: *const anyopaque, name: []const u8) bool {
        const self: *const CaptureClassInventory = @ptrCast(@alignCast(ptr));
        return self.names.contains(name);
    }
};

pub fn hasScopedGuardText(sheets: []const []const u8) bool {
    for (sheets) |sheet| if (std.ascii.findIgnoreCase(sheet, "@container") != null or
        std.ascii.findIgnoreCase(sheet, "@starting-style") != null) return true;
    return false;
}

// In the legacy UTF-8 capture lane, exact semicolon-terminated ASCII
// entities may be decoded for the negative class certificate alone. Any
// unknown or ambiguous entity suppresses the entire absence capability.
fn decodeLinkedGuardClasses(scratch: std.mem.Allocator, raw: []const u8) ![]const u8 {
    const out = try scratch.alloc(u8, raw.len);
    var count: usize = 0;
    var at: usize = 0;
    while (at < raw.len) {
        if (raw[at] == '&') {
            const entity = try asciiEntity(raw[at..]) orelse return error.UnsupportedAttributeSyntax;
            out[count] = entity.byte;
            at += entity.consumed;
        } else {
            out[count] = raw[at];
            at += 1;
        }
        count += 1;
    }
    return out[0..count];
}

pub fn captureClassInventory(scratch: std.mem.Allocator, source: []const u8, doc: dom.Document, parsed: ?[]const NodeInfo, decoded: ?*AttributeBuffer, starting_state: bool) !?CaptureClassInventory {
    var result: CaptureClassInventory = .{ .attrs_verified = starting_state };
    var storage: [128]cascade.Attribute = undefined;
    var scan: AttributeBuffer = .{ .storage = &storage, .decoded = &.{}, .raw_name_inventory = true };
    for (doc.nodes, 0..) |node, i| {
        if (node.kind != .element) continue;
        if (result.attrs_verified) scan.used = 0;
        const sink = if (result.attrs_verified) &scan else decoded;
        const tag = styleTag(source, doc, parsed, i, sink) catch inventory: {
            // Attribute state is additive. Bounded raw proof failures must
            // not alter availability of the existing class-only inventory.
            if (!result.attrs_verified) return null;
            result.attrs_verified = false;
            break :inventory styleTag(source, doc, parsed, i, decoded) catch return null;
        };
        if (result.attrs_verified) for (storage[0..scan.used]) |attr| {
            if (attr.name.len > 64) continue; // no bounded selector refers to it
            var folded: [64]u8 = undefined;
            const key = std.ascii.lowerString(&folded, attr.name);
            if (result.attr_names.contains(key)) continue;
            if (result.attr_names.count() >= 1024) {
                result.attrs_verified = false;
                break;
            }
            try result.attr_names.put(scratch, try scratch.dupe(u8, key), {});
        };
        const raw_classes = tag.attrs.classes orelse continue;
        const classes = if ((decoded == null or result.attrs_verified) and std.mem.indexOfScalar(u8, raw_classes, '&') != null)
            (decodeLinkedGuardClasses(scratch, raw_classes) catch return null)
        else
            raw_classes;
        var words = std.mem.tokenizeAny(u8, classes, " \t\r\n\x0c");
        while (words.next()) |name| {
            if (name.len > 160) continue; // no admitted selector can spell it
            var folded: [160]u8 = undefined;
            const key = std.ascii.lowerString(&folded, name);
            if (result.names.contains(key)) continue;
            if (result.names.count() >= 8192) return null;
            try result.names.put(scratch, try scratch.dupe(u8, key), {});
        }
    }
    return result;
}

test "linked guard inventory decodes bounded classes and verifies initial attribute state" {
    const source = "<div class='ReAl&#32;SAFE' OpEn><span CLASS=child></span></div>";
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const doc = try dom.parse(alloc, source, .{});
    var roster = (try captureClassInventory(alloc, source, doc, null, null, true)).?;
    try std.testing.expect(roster.attrs_verified);
    try std.testing.expect(CaptureClassInventory.contains(&roster, "real"));
    try std.testing.expect(CaptureClassInventory.contains(&roster, "safe"));
    try std.testing.expect(CaptureClassInventory.contains(&roster, "child"));
    try std.testing.expect(!CaptureClassInventory.contains(&roster, "not-here"));
    try std.testing.expect(CaptureClassInventory.hasAttribute(&roster, "open"));
    try std.testing.expect(!CaptureClassInventory.hasAttribute(&roster, "popover"));
}

test "ambiguous linked class suppresses the complete absence inventory" {
    const source = "<div class='one&unknown;'>X</div>";
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const doc = try dom.parse(alloc, source, .{});
    try std.testing.expect((try captureClassInventory(alloc, source, doc, null, null, true)) == null);
    try std.testing.expect(hasScopedGuardText(&.{"@STARTING-STYLE { .m{ opacity:0 } }"}));
    try std.testing.expect(!hasScopedGuardText(&.{".m{ opacity:0 }"}));
}
