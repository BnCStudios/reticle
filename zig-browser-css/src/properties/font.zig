const std = @import("std");
const grammar = @import("grammar.zig");
const source_text = @import("../source_text.zig");
const length_value = @import("../length_value.zig");

const Property = grammar.Property;
const PropertyDecl = grammar.PropertyDecl;
const splitValueTokens = grammar.splitValueTokens;
const isCssWideKeyword = grammar.isCssWideKeyword;
const isVarRef = grammar.isVarRef;
const matchesAnyIgnoreCase = source_text.matchesAnyIgnoreCase;
const parseLength = length_value.parseLength;

pub const properties = [_]Property{
    .{ .name = "font", .supports = grammar.anyValue, .expand = expandFont },
    .{ .name = "font-family", .supports = grammar.anyValue, .inherited = true, .initial = "\"Times New Roman\"" },
    .{ .name = "font-size", .supports = grammar.lengthValue, .inherited = true, .initial = "16px" },
    .{ .name = "font-style", .supports = grammar.keywords(&.{ "normal", "italic", "oblique" }), .inherited = true, .initial = "normal" },
    .{ .name = "font-weight", .supports = supportsFontWeight, .inherited = true, .initial = "normal" },
};

fn supportsFontWeight(val: []const u8) bool {
    if (isCssWideKeyword(val) or isVarRef(val)) return true;
    if (matchesAnyIgnoreCase(val, &.{ "normal", "bold", "bolder", "lighter" })) return true;
    const n = std.fmt.parseFloat(f32, val) catch return false;
    return std.math.isFinite(n) and n >= 1.0 and n <= 1000.0;
}

fn expandFont(allocator: std.mem.Allocator, value: []const u8) std.mem.Allocator.Error!?[]PropertyDecl {
    const trimmed = source_text.trimCss(value);
    if (trimmed.len == 0) return null;

    var font_style: []const u8 = "normal";
    var font_weight: []const u8 = "normal";
    var font_size: []const u8 = "16px";
    var line_height: []const u8 = "normal";
    var font_family: []const u8 = "sans-serif";

    const toks = try splitValueTokens(allocator, trimmed);
    defer allocator.free(toks);
    if (toks.len == 0) return null;

    var size_idx: ?usize = null;
    for (toks, 0..) |t, idx| {
        if (std.mem.indexOfScalar(u8, t, '/')) |slash| {
            const left = t[0..slash];
            const right = t[slash + 1 ..];
            if (parseLength(left) != null) {
                font_size = left;
                if (right.len > 0) line_height = right;
                size_idx = idx;
                break;
            }
        }
        if (parseLength(t) != null) {
            font_size = t;
            size_idx = idx;
            break;
        }
        if (std.ascii.eqlIgnoreCase(t, "italic") or std.ascii.eqlIgnoreCase(t, "oblique")) {
            font_style = t;
        } else if (std.ascii.eqlIgnoreCase(t, "bold") or std.ascii.eqlIgnoreCase(t, "bolder") or
            std.ascii.eqlIgnoreCase(t, "lighter") or isFontWeightNumber(t))
        {
            font_weight = t;
        }
    }

    if (size_idx) |si| {
        var fam_idx = si + 1;
        if (fam_idx < toks.len and std.mem.eql(u8, toks[fam_idx], "/")) {
            if (fam_idx + 1 < toks.len) {
                line_height = toks[fam_idx + 1];
                fam_idx += 2;
            } else {
                fam_idx += 1;
            }
        }
        if (fam_idx < toks.len) {
            const first_fam = toks[fam_idx];
            if (std.mem.indexOf(u8, trimmed, first_fam)) |pos| {
                font_family = source_text.trimCss(trimmed[pos..]);
            }
        }
    }

    const out = try allocator.alloc(PropertyDecl, 5);
    out[0] = .{ .property = "font-style", .value = font_style };
    out[1] = .{ .property = "font-weight", .value = font_weight };
    out[2] = .{ .property = "font-size", .value = font_size };
    out[3] = .{ .property = "line-height", .value = line_height };
    out[4] = .{ .property = "font-family", .value = font_family };
    return out;
}

fn isFontWeightNumber(s: []const u8) bool {
    const n = std.fmt.parseInt(u16, s, 10) catch return false;
    return n >= 100 and n <= 900 and n % 100 == 0;
}
