const std = @import("std");
const parser = @import("parser.zig");
const stylesheet = @import("stylesheet.zig");
const animation = @import("animation.zig");
const source_text = @import("source_text.zig");
const declarations = @import("declarations.zig");

const isValidLayerIdent = parser.isValidLayerIdent;
const Limits = stylesheet.Limits;
const ParseError = stylesheet.ParseError;
const skipWsAndComments = source_text.skipWsAndComments;
const findBalancedBrace = source_text.findBalancedBrace;
const stripCommentsInline = source_text.stripCommentsInline;
const trimCss = source_text.trimCss;
const parseDeclarations = declarations.parseDeclarations;
const Declaration = stylesheet.Declaration;

pub fn parseKeyframeName(raw: []const u8) ?[]const u8 {
    if (raw.len == 0) return null;
    if (raw.len >= 2 and ((raw[0] == '"' and raw[raw.len - 1] == '"') or (raw[0] == '\'' and raw[raw.len - 1] == '\''))) {
        const inner = raw[1 .. raw.len - 1];
        return if (inner.len > 0) inner else null;
    }
    if (std.ascii.eqlIgnoreCase(raw, "none")) return null;
    if (!isValidLayerIdent(raw)) return null;
    return raw;
}

pub fn parseKeyframeStops(aa: std.mem.Allocator, raw_body: []const u8, limits: Limits) ParseError![]animation.KeyframeStop {
    var stops: std.ArrayList(animation.KeyframeStop) = .empty;
    var i: usize = 0;

    while (i < raw_body.len) {
        i = skipWsAndComments(raw_body, i);
        if (i >= raw_body.len) break;

        const sel_start = i;
        var lbrace_pos: ?usize = null;
        while (i < raw_body.len) : (i += 1) {
            if (raw_body[i] == '{') {
                lbrace_pos = i;
                break;
            }
        }
        const open = lbrace_pos orelse break;
        const close = findBalancedBrace(raw_body, open) orelse raw_body.len;
        i = if (close < raw_body.len) close + 1 else raw_body.len;

        const stop_sel = stripCommentsInline(trimCss(raw_body[sel_start..open]));
        if (stop_sel.len == 0) continue;

        const all_decls = try parseDeclarations(aa, raw_body[open + 1 .. close], limits.max_declarations_per_rule);
        // Per CSS Animations Level 1, `!important` declarations inside `@keyframes` are ignored.
        var filtered: std.ArrayList(Declaration) = .empty;
        for (all_decls) |d| {
            if (!d.important) try filtered.append(aa, d);
        }
        const decls = try filtered.toOwnedSlice(aa);

        var it = std.mem.splitScalar(u8, stop_sel, ',');
        while (it.next()) |raw_part| {
            if (stops.items.len >= limits.max_keyframe_stops) break;
            const part = stripCommentsInline(trimCss(raw_part));
            const offset = parseKeyframeOffset(part) orelse continue;
            try stops.append(aa, .{
                .offset = offset,
                .declarations = decls,
            });
        }
    }

    return stops.toOwnedSlice(aa);
}

fn parseKeyframeOffset(s: []const u8) ?f32 {
    if (s.len == 0) return null;
    if (std.ascii.eqlIgnoreCase(s, "from")) return 0.0;
    if (std.ascii.eqlIgnoreCase(s, "to")) return 1.0;
    if (s[s.len - 1] != '%') return null;
    const v = std.fmt.parseFloat(f32, trimCss(s[0 .. s.len - 1])) catch return null;
    if (!std.math.isFinite(v) or v < 0.0 or v > 100.0) return null;
    return v / 100.0;
}
