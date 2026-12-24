const std = @import("std");
const stylesheet = @import("stylesheet.zig");
const tokenizer = @import("tokenizer.zig");
const source_text = @import("source_text.zig");

const isIdentLike = source_text.isIdentLike;
const findMatchingParen = source_text.findMatchingParen;
const findTopLevelComma = source_text.findTopLevelComma;

pub const VarError = error{
    VarCycle,
    VarDepthExceeded,
    VarOutputTooLarge,
    VarNotFound,
    InvalidVarSyntax,
    OutOfMemory,
};

pub fn resolveVars(
    allocator: std.mem.Allocator,
    raw: []const u8,
    custom_props: *const std.StringHashMap([]const u8),
    limits: stylesheet.Limits,
) VarError![]u8 {
    var visited: [32][]const u8 = undefined;
    var hit_root_cycle = false;
    return resolveVarsInner(allocator, raw, custom_props, &visited, 0, 0, false, &hit_root_cycle, limits);
}

pub fn resolveCustomProp(
    allocator: std.mem.Allocator,
    prop_name: []const u8,
    raw: []const u8,
    custom_props: *const std.StringHashMap([]const u8),
    limits: stylesheet.Limits,
) VarError![]u8 {
    var visited: [32][]const u8 = undefined;
    visited[0] = prop_name;
    var hit_root_cycle = false;
    return resolveVarsInner(allocator, raw, custom_props, &visited, 1, 0, true, &hit_root_cycle, limits);
}

fn isValidCustomPropName(name: []const u8) bool {
    if (!std.mem.startsWith(u8, name, "--") or name.len <= 2) return false;
    for (name[2..]) |c| {
        if (tokenizer.isWhitespace(c)) return false;
        if (c == '(' or c == ')' or c == ',' or c == ';' or c == ':' or c == '"' or c == '\'' or c == '{' or c == '}') {
            return false;
        }
        if (c < 0x20 or c == 0x7f) return false;
    }
    return true;
}

fn resolveVarsInner(
    allocator: std.mem.Allocator,
    raw: []const u8,
    custom_props: *const std.StringHashMap([]const u8),
    visited: *[32][]const u8,
    visited_len: usize,
    depth: u8,
    strict_cycle: bool,
    hit_root_cycle: *bool,
    limits: stylesheet.Limits,
) VarError![]u8 {
    if (depth > limits.max_var_depth or visited_len >= visited.len) return error.VarDepthExceeded;

    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);

    var i: usize = 0;
    while (i < raw.len) {
        if (i + 4 <= raw.len and std.ascii.eqlIgnoreCase(raw[i .. i + 4], "var(") and
            (i == 0 or !isIdentLike(raw[i - 1])))
        {
            const close = findMatchingParen(raw, i + 3) orelse return error.InvalidVarSyntax;
            const inner = source_text.trimCss(raw[i + 4 .. close]);
            i = close + 1;

            const comma = findTopLevelComma(inner);
            const var_name = source_text.trimCss(if (comma) |ci| inner[0..ci] else inner);
            const fallback: ?[]const u8 = if (comma) |ci| source_text.trimCss(inner[ci + 1 ..]) else null;

            if (!isValidCustomPropName(var_name)) {
                return error.InvalidVarSyntax;
            }

            var is_cycle = false;
            for (visited[0..visited_len]) |v| {
                if (std.mem.eql(u8, v, var_name)) {
                    is_cycle = true;
                    break;
                }
            }

            if (is_cycle) {
                if (strict_cycle and visited_len > 0 and std.mem.eql(u8, visited[0], var_name)) {
                    hit_root_cycle.* = true;
                    return error.VarCycle;
                }
                if (!strict_cycle) {
                    if (fallback) |fb| {
                        const resolved_fb = try resolveVarsInner(allocator, fb, custom_props, visited, visited_len, depth + 1, strict_cycle, hit_root_cycle, limits);
                        defer allocator.free(resolved_fb);
                        if (out.items.len + resolved_fb.len > limits.max_var_bytes) return error.VarOutputTooLarge;
                        try out.appendSlice(allocator, resolved_fb);
                        continue;
                    }
                }
                return error.VarCycle;
            }

            if (custom_props.get(var_name)) |val| {
                visited[visited_len] = var_name;
                const resolved_val = resolveVarsInner(allocator, val, custom_props, visited, visited_len + 1, depth + 1, strict_cycle, hit_root_cycle, limits) catch |err| {
                    if (err == error.VarCycle and hit_root_cycle.*) return error.VarCycle;
                    if (err == error.VarNotFound or err == error.VarCycle) {
                        if (fallback) |fb| {
                            const rfb = try resolveVarsInner(allocator, fb, custom_props, visited, visited_len, depth + 1, strict_cycle, hit_root_cycle, limits);
                            defer allocator.free(rfb);
                            if (out.items.len + rfb.len > limits.max_var_bytes) return error.VarOutputTooLarge;
                            try out.appendSlice(allocator, rfb);
                            continue;
                        }
                    }
                    return err;
                };
                defer allocator.free(resolved_val);
                if (out.items.len + resolved_val.len > limits.max_var_bytes) return error.VarOutputTooLarge;
                try out.appendSlice(allocator, resolved_val);
            } else if (fallback) |fb| {
                const resolved_fb = try resolveVarsInner(allocator, fb, custom_props, visited, visited_len, depth + 1, strict_cycle, hit_root_cycle, limits);
                defer allocator.free(resolved_fb);
                if (out.items.len + resolved_fb.len > limits.max_var_bytes) return error.VarOutputTooLarge;
                try out.appendSlice(allocator, resolved_fb);
            } else {
                return error.VarNotFound;
            }
        } else {
            if (out.items.len + 1 > limits.max_var_bytes) return error.VarOutputTooLarge;
            try out.append(allocator, raw[i]);
            i += 1;
        }
    }

    return out.toOwnedSlice(allocator);
}
