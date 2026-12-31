const std = @import("std");
const stylesheet = @import("stylesheet.zig");
const source_text = @import("source_text.zig");
const tokenizer = @import("tokenizer.zig");
const logical = @import("logical.zig");
const property_table = @import("property_table.zig");
const specified = @import("specified/specified.zig");

const grammar = @import("properties/grammar.zig");

const Limits = stylesheet.Limits;
const ParseError = stylesheet.ParseError;
const Declaration = stylesheet.Declaration;
const trimCss = source_text.trimCss;
const stripCommentsInline = source_text.stripCommentsInline;
const isWhitespace = tokenizer.isWhitespace;
const Setting = stylesheet.Setting;

pub fn parseInlineDeclarations(allocator: std.mem.Allocator, input: []const u8, limits: Limits) ParseError![]Declaration {
    if (input.len > limits.max_input_bytes) return error.InputTooLarge;
    return parseDeclarations(allocator, input, limits.max_declarations_per_rule);
}

pub fn parseDeclarations(allocator: std.mem.Allocator, raw: []const u8, max_decls: usize) ![]Declaration {
    var decls: std.ArrayList(Declaration) = .empty;
    errdefer decls.deinit(allocator);

    var i: usize = 0;
    var decl_start: usize = 0;
    var paren_depth: usize = 0;
    var bracket_depth: usize = 0;
    var quote: u8 = 0;

    while (i <= raw.len) : (i += 1) {
        const at_end = (i == raw.len);
        if (!at_end) {
            const c = raw[i];
            if (c == '\\' and i + 1 < raw.len) {
                i += 1;
                continue;
            }
            if (quote != 0) {
                if (c == quote) quote = 0;
                continue;
            }
            if (c == '/' and i + 1 < raw.len and raw[i + 1] == '*') {
                i += 2;
                while (i + 1 < raw.len and !(raw[i] == '*' and raw[i + 1] == '/')) : (i += 1) {}
                if (i + 1 < raw.len) i += 1;
                continue;
            }
            if (c == '"' or c == '\'') {
                quote = c;
                continue;
            }
            if (c == '(') {
                paren_depth += 1;
                continue;
            }
            if (c == ')' and paren_depth > 0) {
                paren_depth -= 1;
                continue;
            }
            if (c == '[') {
                bracket_depth += 1;
                continue;
            }
            if (c == ']' and bracket_depth > 0) {
                bracket_depth -= 1;
                continue;
            }
            if (c == '{') {
                i = source_text.findBalancedBrace(raw, i) orelse raw.len - 1;
                continue;
            }
            if (c != ';' or paren_depth > 0 or bracket_depth > 0) continue;
        }

        const chunk = trimCss(raw[decl_start..i]);
        decl_start = i + 1;
        if (chunk.len == 0) continue;
        if (decls.items.len >= max_decls) break;

        if (parseSingleDeclaration(chunk)) |decl| {
            try decls.append(allocator, decl);
        }
    }
    return decls.toOwnedSlice(allocator);
}

/// What the valid ones of the declarations set, longhand by longhand. `answers` may be shared by
/// blocks whose text stays. The values point into those of `decls`.
pub fn settingsOf(allocator: std.mem.Allocator, decls: []const Declaration, answers: ?*specified.Answers) std.mem.Allocator.Error![]const Setting {
    var out: std.ArrayList(Setting) = .empty;
    try out.ensureTotalCapacity(allocator, decls.len);
    for (decls) |written| {
        var decl = written;
        const custom = std.mem.startsWith(u8, decl.property, "--");
        if (!custom) decl.value = trimCss(try source_text.withoutComments(allocator, decl.value, " "));
        const has_var = containsVarCall(decl.value);
        const known = if (custom) null else property_table.find(decl.property);
        // The parser of fonts tells both at once.
        if (known) |p| if (!has_var and !isFont(p)) {
            const counts = if (answers) |all| all.accepts(allocator, p, decl.value) else specified.accepts(allocator, p.name, decl.value);
            if (!try counts) continue;
        };
        if (std.ascii.eqlIgnoreCase(decl.property, "all")) {
            if (!has_var and !grammar.isCssWideKeyword(decl.value)) continue;
            for (property_table.longhands) |name| {
                // The logical ones are the same sides under other names.
                if (std.mem.eql(u8, name, "direction") or std.mem.eql(u8, name, "unicode-bidi") or logical.find(name) != null) continue;
                try out.append(allocator, .{ .property = name, .value = decl.value, .important = decl.important, .has_var = has_var, .shorthand = if (has_var) "all" else null });
            }
            continue;
        }
        if (known != null and !has_var) {
            if (try longhandsOf(allocator, known.?, decl.value)) |parts| {
                for (parts) |part| try out.append(allocator, .{
                    .property = part.property,
                    .value = try part.text(allocator),
                    .important = decl.important,
                    .has_var = false,
                });
                continue;
            }
            if (isFont(known.?)) continue;
        }
        if (known) |p| if (has_var and p.expand != null) {
            for (p.longhands) |name| try out.append(allocator, .{
                .property = name,
                .value = decl.value,
                .important = decl.important,
                .has_var = true,
                .shorthand = p.name,
            });
            continue;
        };
        try out.append(allocator, .{
            .property = if (custom)
                decl.property
            else if (known) |p|
                p.name
            else
                try std.ascii.allocLowerString(allocator, decl.property),
            .value = decl.value,
            .important = decl.important,
            .has_var = has_var,
        });
    }
    for (out.items) |*setting| setting.is_logical = logical.find(setting.property) != null;
    return out.toOwnedSlice(allocator);
}

/// What a value of a shorthand sets. Null when the property is none, and for some values that are not valid.
pub fn longhandsOf(a: std.mem.Allocator, property: *const property_table.Property, value: []const u8) std.mem.Allocator.Error!?[]const property_table.PropertyDecl {
    if (property.expand == null) return null;
    // The parser of the table is quick, but guesses at fonts and does not know all units and colours.
    if (!isFont(property) or grammar.isCssWideKeyword(value)) {
        if (try property_table.expandShorthand(a, property.name, value)) |parts| return parts;
    }
    // Little of what parsing needs stays.
    var room: [16384]u8 = undefined;
    var fixed: std.heap.FixedBufferAllocator = .init(&room);
    const whole = (specified.parse(fixed.allocator(), property.name, value) catch try specified.parse(a, property.name, value)) orelse return null;
    if (whole.pending != null) return try property_table.expandShorthand(a, property.name, value);
    var out: std.ArrayList(property_table.PropertyDecl) = try .initCapacity(a, whole.parts.len);
    for (whole.parts) |part| {
        // What a font has besides is not painted, so it is only kept when it says something.
        const is_known = for (property.longhands) |name| {
            if (std.mem.eql(u8, name, part.name)) break true;
        } else !std.mem.eql(u8, part.value, property_table.initialValue(part.name) orelse "");
        if (!is_known) continue;
        out.appendAssumeCapacity(.{ .property = part.name, .value = if (fixed.ownsSlice(@constCast(part.value))) try a.dupe(u8, part.value) else part.value });
    }
    return out.items;
}

fn isFont(property: *const property_table.Property) bool {
    return std.mem.eql(u8, property.name, "font");
}

pub fn containsVarCall(s: []const u8) bool {
    var from: usize = 0;
    while (std.mem.indexOfScalarPos(u8, s, from, '(')) |at| : (from = at + 1) {
        if (at >= 3 and std.ascii.eqlIgnoreCase(s[at - 3 .. at], "var")) return true;
    }
    return false;
}

pub fn parseSingleDeclaration(chunk: []const u8) ?Declaration {
    const colon_idx = std.mem.indexOfScalar(u8, chunk, ':') orelse return null;
    const prop = stripCommentsInline(trimCss(chunk[0..colon_idx]));
    if (prop.len == 0) return null;
    if (!isValidPropertyName(prop)) return null;

    var val = trimCss(chunk[colon_idx + 1 ..]);
    var important = false;
    if (stripImportant(val)) |stripped| {
        val = stripped;
        important = true;
    }
    // Only a custom property can be empty.
    if (val.len == 0 and !std.mem.startsWith(u8, prop, "--")) return null;
    return .{
        .property = prop,
        .value = val,
        .important = important,
    };
}

pub fn isValidPropertyName(name: []const u8) bool {
    if (name.len == 0) return false;
    if (std.mem.startsWith(u8, name, "--")) return name.len > 2;
    for (name) |c| {
        if (!(std.ascii.isAlphanumeric(c) or c == '-' or c == '_')) return false;
    }
    return true;
}

pub fn stripImportant(val: []const u8) ?[]const u8 {
    const trimmed = trimCss(val);
    if (trimmed.len < 10) return null;
    const tail = trimmed[trimmed.len - 9 ..];
    if (!std.ascii.eqlIgnoreCase(tail, "important")) return null;
    var bang = trimmed.len - 9;
    while (bang > 0 and isWhitespace(trimmed[bang - 1])) : (bang -= 1) {}
    if (bang == 0 or trimmed[bang - 1] != '!') return null;
    return trimCss(trimmed[0 .. bang - 1]);
}
