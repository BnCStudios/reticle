//! Reads style sheets for scripts: every rule that is valid, with those in it. The cascade has a
//! parser of its own in `parser.zig`, which keeps only what styles elements.

const std = @import("std");
const block = @import("../specified/block.zig");
const component = @import("../specified/component.zig");
const conditions = @import("conditions.zig");
const descriptors = @import("descriptors.zig");
const grammar = @import("../properties/grammar.zig");
const rules_mod = @import("rules.zig");
const selectors = @import("selectors.zig");
const serialize = @import("../serialize.zig");
const tokenizer = @import("../tokenizer.zig");

const Allocator = std.mem.Allocator;
const Component = component.Component;
const Error = Allocator.Error;
const Head = rules_mod.Head;
const Kind = rules_mod.Kind;
const Namespaces = selectors.Namespaces;
const Place = selectors.Place;
const Rule = rules_mod.Rule;
const Tokenizer = tokenizer.Tokenizer;
const eql = std.mem.eql;
const eqlIgnoreCase = std.ascii.eqlIgnoreCase;

/// Rules deeper in other rules than this are left out.
pub const max_depth = 32;

/// The rules of a style sheet.
pub fn parseSheet(a: Allocator, text: []const u8) Error![]const Rule {
    var tokens = tokensOf(text);
    var out: std.ArrayList(Rule) = .empty;
    var namespaces: Namespaces = .{};
    var allowed: Allowed = .everything;
    while (skipTo(&tokens, .sheet)) |start| {
        tokens.pos = start;
        const raw = nextRule(&tokens, .sheet) orelse break;
        const reader: Reader = .{ .a = a, .namespaces = namespaces };
        const rule = try reader.rule(raw, .top, 0) orelse continue;
        if (!allowed.takes(rule.head.kind)) continue;
        if (rule.head.kind == .namespace) try namespaces.add(a, rule.head.name);
        try out.append(a, rule);
    }
    return out.items;
}

/// The imports of a style sheet and the `@layer a;` between them. Reads nothing behind them.
pub fn parseImports(a: Allocator, text: []const u8) Error![]const Rule {
    var tokens = tokensOf(text);
    var out: std.ArrayList(Rule) = .empty;
    var len: usize = 0;
    while (skipTo(&tokens, .sheet)) |start| {
        tokens.pos = start;
        const raw = nextRule(&tokens, .sheet) orelse break;
        // An at-rule that is not known counts for nothing, but one that is ends the imports.
        const kind = if (raw.name) |name| at_rules.get(try std.ascii.allocLowerString(a, try component.unescape(a, name))) orelse continue else break;
        if (kind != .import and (kind != .layer_block or raw.body != null)) break;
        const reader: Reader = .{ .a = a, .namespaces = .{} };
        try out.append(a, try reader.rule(raw, .top, 0) orelse continue);
        if (kind == .import) len = out.items.len;
    }
    return out.items[0..len];
}

/// The one rule that `text` is, or null when it is something else. `place` is `.top` for one of a
/// style sheet itself or of a group outside style rules. In others it can be declarations.
pub fn parseRule(a: Allocator, text: []const u8, place: Place, namespaces: Namespaces) Error!?Rule {
    const reader: Reader = .{ .a = a, .namespaces = namespaces };
    var tokens = tokensOf(text);
    tokens.pos = skipTo(&tokens, .rule) orelse return null;
    if (nextRule(&tokens, .rule)) |raw| if (try reader.rule(raw, place, 0)) |rule| {
        return if (skipTo(&tokens, .rule) == null) rule else null;
    };
    if (place == .top) return null;
    const items = try block.parse(a, text);
    return if (items.len > 0) .{ .head = .{ .kind = .declarations }, .items = items } else null;
}

pub fn parseKeyframe(a: Allocator, text: []const u8) Error!?Rule {
    var tokens = tokensOf(text);
    tokens.pos = skipTo(&tokens, .rule) orelse return null;
    const raw = nextRule(&tokens, .rule) orelse return null;
    const reader: Reader = .{ .a = a, .namespaces = .{} };
    const rule = try reader.keyframe(raw) orelse return null;
    return if (skipTo(&tokens, .rule) == null) rule else null;
}

/// What the block of a rule of `kind` declares when it says `text`.
pub fn parseItems(a: Allocator, kind: Kind, text: []const u8) Error![]const block.Item {
    const reader: Reader = .{ .a = a, .namespaces = .{} };
    return switch (kind) {
        .keyframe => keyframeItems(a, text),
        .style, .declarations, .margin => block.parse(a, text),
        else => (try reader.declared(text, kind)).items,
    };
}

/// How many rules are around the deepest one in `rule`.
pub fn depthOf(rule: Rule) usize {
    var depth: usize = 0;
    for (rule.rules) |inner| depth = @max(depth, 1 + depthOf(inner));
    return depth;
}

/// Which rules can still come in a style sheet, as imports and namespaces have to be first.
const Allowed = enum {
    everything,
    imports,
    namespaces,
    others,

    fn takes(self: *Allowed, kind: Kind) bool {
        const next: Allowed = switch (kind) {
            .layer_statement => switch (self.*) {
                .everything => .everything,
                .imports, .namespaces => .namespaces,
                .others => .others,
            },
            .import => if (self.* == .everything or self.* == .imports) .imports else return false,
            .namespace => if (self.* != .others) .namespaces else return false,
            else => .others,
        };
        self.* = next;
        return true;
    }
};

fn tokensOf(text: []const u8) Tokenizer {
    return .{ .input = text, .max_tokens = std.math.maxInt(usize) };
}

/// What ends or separates rules where they stand.
const Around = enum {
    sheet,
    rule,
    /// Between braces, where `;` also ends what is no rule.
    block,
};

/// The start of what comes next, or null at the end.
fn skipTo(tokens: *Tokenizer, around: Around) ?usize {
    while (true) {
        if (around == .sheet) for ([_][]const u8{ "<!--", "-->" }) |mark| {
            if (std.mem.startsWith(u8, tokens.input[tokens.pos..], mark)) tokens.pos += mark.len;
        };
        const token = tokens.next() catch unreachable;
        switch (token.kind) {
            .whitespace, .comment => {},
            .semicolon => if (around != .block) return token.start,
            .eof => return null,
            else => return token.start,
        }
    }
}

const Raw = struct {
    /// Of an at-rule, without `@`.
    name: ?[]const u8,
    prelude: []const u8,
    /// Between the braces, or null without any.
    body: ?[]const u8,
};

/// Takes the next rule, and what is broken as one. Null when there is no end of one. A rule without
/// a block has to be an at-rule.
fn nextRule(tokens: *Tokenizer, around: Around) ?Raw {
    var out: Raw = .{ .name = null, .prelude = "", .body = null };
    const text = tokens.input;
    var start = tokens.pos;
    const first = tokens.next() catch unreachable;
    if (first.kind == .at_keyword) {
        out.name = first.text[1..];
        start = first.end;
    } else tokens.pos = start;
    var depth: usize = 0;
    while (true) {
        const token = tokens.next() catch unreachable;
        switch (token.kind) {
            .eof => {
                out.prelude = text[start..];
                return if (out.name == null) null else out;
            },
            .function, .lparen, .lbracket => depth += 1,
            .rparen, .rbracket => depth -|= 1,
            .rbrace => if (depth > 0) {
                depth -= 1;
            },
            .semicolon => if (depth == 0 and (out.name != null or around == .block)) {
                out.prelude = text[start..token.start];
                return out;
            },
            .lbrace => {
                if (depth > 0) {
                    depth += 1;
                    continue;
                }
                out.prelude = text[start..token.start];
                out.body = text[token.end..blockEnd(tokens)];
                return out;
            },
            else => {},
        }
    }
}

/// Goes behind the block that `tokens` is in, and says where it ends.
fn blockEnd(tokens: *Tokenizer) usize {
    var depth: usize = 0;
    while (true) {
        const token = tokens.next() catch unreachable;
        switch (token.kind) {
            .eof => return tokens.input.len,
            .function, .lparen, .lbracket, .lbrace => depth += 1,
            .rparen, .rbracket => depth -|= 1,
            .rbrace => {
                if (depth == 0) return token.start;
                depth -= 1;
            },
            else => {},
        }
    }
}

const Block = struct { items: []const block.Item, rules: []const Rule };

const at_rules = std.StaticStringMap(Kind).initComptime(.{
    .{ "import", .import },
    .{ "namespace", .namespace },
    .{ "media", .media },
    .{ "supports", .supports },
    .{ "container", .container },
    .{ "layer", .layer_block },
    .{ "scope", .scope },
    .{ "starting-style", .starting_style },
    .{ "keyframes", .keyframes },
    .{ "-webkit-keyframes", .keyframes },
    .{ "font-face", .font_face },
    .{ "font-feature-values", .font_feature_values },
    .{ "font-palette-values", .font_palette_values },
    .{ "page", .page },
    .{ "property", .property },
    .{ "counter-style", .counter_style },
    .{ "position-try", .position_try },
    .{ "view-transition", .view_transition },
});

const Reader = struct {
    a: Allocator,
    namespaces: Namespaces,

    fn rule(self: Reader, raw: Raw, place: Place, depth: usize) Error!?Rule {
        if (depth > max_depth) return null;
        const name = raw.name orelse {
            const body = raw.body orelse return null;
            const text = try selectors.parse(self.a, raw.prelude, place, self.namespaces) orelse return null;
            const inner = try self.contents(body, .nested, true, depth + 1);
            return .{ .head = .{ .kind = .style, .text = text }, .items = inner.items, .rules = inner.rules };
        };
        const lower = try std.ascii.allocLowerString(self.a, try component.unescape(self.a, name));
        const kind = at_rules.get(lower) orelse return null;
        var out: Rule = .{ .head = .{ .kind = kind } };
        if (kind == .import or kind == .namespace or (kind == .layer_block and raw.body == null)) {
            if (kind == .layer_block) out.head.kind = .layer_statement;
            if (raw.body != null or place != .top) return null;
            const items = try component.parse(self.a, raw.prelude) orelse return null;
            const is_valid = switch (kind) {
                .import => try self.import(&out.head, items, raw.prelude),
                .namespace => try self.namespace(&out.head, items),
                else => try self.layers(&out.head, items),
            };
            return if (is_valid) out else null;
        }
        const body = raw.body orelse return null;
        if (!try self.prelude(&out.head, raw.prelude, place)) return null;
        if (kind.isGroup()) {
            if (place == .top and kind != .scope) {
                out.rules = try self.ruleList(body, depth + 1);
            } else out.rules = (try self.contents(body, if (kind == .scope) .scoped else place, false, depth + 1)).rules;
            return out;
        }
        if (place != .top) return null;
        switch (kind) {
            .keyframes => {
                out.head.has_vendor_name = lower[0] == '-';
                out.rules = try self.each(body, keyframe);
            },
            .font_feature_values => out.rules = try self.each(body, featureNames),
            .page => {
                const inner = try self.declared(body, .page);
                out.items = inner.items;
                out.rules = inner.rules;
            },
            else => out.items = (try self.declared(body, kind)).items,
        }
        if (kind == .property and !isDefined(out.items)) return null;
        return out;
    }

    /// Reads what stands before the block of an at-rule.
    fn prelude(self: Reader, head: *Head, text: []const u8, place: Place) Error!bool {
        const a = self.a;
        switch (head.kind) {
            .media => head.list = try conditions.mediaList(a, text),
            .supports => head.text = try conditions.supports(a, text) orelse return false,
            .container => {
                const read = try conditions.container(a, text) orelse return false;
                head.name = read.name;
                head.text = read.query;
            },
            .scope => return self.scope(head, text, place),
            else => {
                const items = try component.parse(a, text) orelse return false;
                switch (head.kind) {
                    .layer_block => {
                        if (items.len == 0) return true;
                        if (!try self.layers(head, items) or head.list.len != 1) return false;
                        head.text = head.list[0];
                        head.list = &.{};
                    },
                    .starting_style, .font_face, .view_transition => return items.len == 0,
                    .page => head.text = try pageSelector(a, items) orelse return false,
                    .font_feature_values => head.text = try syntaxOfFamilies(a, items) orelse return false,
                    .keyframes => {
                        if (items.len != 1) return false;
                        const is_name = items[0].kind == .ident and !items[0].is("none") and !isReserved(items[0].text);
                        if (!is_name and (items[0].kind != .string or items[0].text.len == 0)) return false;
                        head.text = items[0].text;
                    },
                    .property, .position_try, .font_palette_values => {
                        if (items.len != 1 or items[0].kind != .ident) return false;
                        head.text = items[0].text;
                        return head.text.len > 2 and std.mem.startsWith(u8, head.text, "--");
                    },
                    .counter_style => {
                        if (items.len != 1 or items[0].kind != .ident or isReserved(items[0].text)) return false;
                        head.text = items[0].text;
                        return !items[0].isAny(&.{ "none", "decimal", "disc", "square", "circle", "disclosure-open", "disclosure-closed" });
                    },
                    else => unreachable,
                }
            },
        }
        return true;
    }

    fn import(self: Reader, head: *Head, items: []const Component, text: []const u8) Error!bool {
        if (items.len == 0 or (items[0].kind != .string and items[0].kind != .url)) return false;
        head.text = items[0].text;
        var i: usize = 1;
        if (i < items.len and items[i].is("layer")) {
            head.layer = "";
            i += 1;
        } else if (i < items.len and items[i].isFunction("layer")) {
            var named: Head = .{ .kind = .layer_statement };
            if (try self.layers(&named, items[i].children) and named.list.len == 1) {
                head.layer = named.list[0];
                i += 1;
            }
        }
        if (i < items.len and items[i].isFunction("supports")) {
            const source = items[i].source;
            const open = std.mem.findScalar(u8, source, '(').? + 1;
            const close = if (std.mem.endsWith(u8, source, ")")) source.len - 1 else source.len;
            head.supports = conditions.trimmed(source[open..close]);
            i += 1;
        }
        if (i == items.len) return true;
        const at = @intFromPtr(items[i].source.ptr) - @intFromPtr(text.ptr);
        head.list = try conditions.mediaList(self.a, text[at..]);
        return true;
    }

    fn namespace(_: Reader, head: *Head, items: []const Component) Error!bool {
        const has_prefix = items.len == 2 and items[0].kind == .ident;
        if (items.len != 1 and !has_prefix) return false;
        const url = items[items.len - 1];
        if (url.kind != .string and url.kind != .url) return false;
        if (has_prefix) head.name = items[0].text;
        head.text = url.text;
        return true;
    }

    /// Reads names of layers.
    fn layers(self: Reader, head: *Head, items: []const Component) Error!bool {
        var names: std.ArrayList([]const u8) = .empty;
        var name: std.ArrayList(u8) = .empty;
        var needs_word = true;
        for (items) |item| {
            const is_near = name.items.len > 0 and !item.space_before;
            if (needs_word) {
                if (item.kind != .ident or grammar.isCssWideKeyword(item.text) or (name.items.len > 0 and !is_near)) return false;
                try component.appendIdent(self.a, &name, item.text);
                needs_word = false;
                continue;
            }
            needs_word = true;
            if (item.kind == .comma) {
                try names.append(self.a, name.items);
                name = .empty;
            } else if (item.isDelim('.') and is_near) try name.append(self.a, '.') else return false;
        }
        if (needs_word) return false;
        try names.append(self.a, name.items);
        head.list = names.items;
        return true;
    }

    fn scope(self: Reader, head: *Head, text: []const u8, place: Place) Error!bool {
        const items = try component.parse(self.a, text) orelse return false;
        var i: usize = 0;
        if (i < items.len and items[i].kind == .parens) {
            head.scope_start = try selectors.parseItems(self.a, items[i].children, place, self.namespaces) orelse return false;
            i += 1;
        }
        if (i < items.len) {
            if (!items[i].is("to") or i + 1 == items.len or items[i + 1].kind != .parens) return false;
            head.scope_end = try selectors.parseItems(self.a, items[i + 1].children, .scoped, self.namespaces) orelse return false;
            i += 2;
        }
        return i == items.len;
    }

    /// The rules of a group outside style rules.
    fn ruleList(self: Reader, body: []const u8, depth: usize) Error![]const Rule {
        var out: std.ArrayList(Rule) = .empty;
        var tokens = tokensOf(body);
        while (skipTo(&tokens, .rule)) |start| {
            tokens.pos = start;
            const raw = nextRule(&tokens, .rule) orelse break;
            const inner = try self.rule(raw, .top, depth) orelse continue;
            if (inner.head.kind != .import and inner.head.kind != .namespace) try out.append(self.a, inner);
        }
        return out.items;
    }

    /// Declarations and rules. Those before the first rule are the block's own in a style rule, but
    /// not in groups in one or in `@scope`.
    fn contents(self: Reader, body: []const u8, place: Place, has_own: bool, depth: usize) Error!Block {
        var rules: std.ArrayList(Rule) = .empty;
        var own: []const block.Item = &.{};
        var builder: block.Builder = .{ .a = self.a };
        var tokens = tokensOf(body);
        var is_own = has_own;
        while (skipTo(&tokens, .block)) |start| {
            if (try nextDeclaration(self.a, &tokens, start)) |items| {
                try builder.add(items);
                continue;
            }
            tokens.pos = start;
            const raw = nextRule(&tokens, .block) orelse break;
            const inner = try self.rule(raw, place, depth) orelse continue;
            try split(&builder, &own, &is_own, &rules);
            try rules.append(self.a, inner);
        }
        try split(&builder, &own, &is_own, &rules);
        return .{ .items = own, .rules = rules.items };
    }

    fn split(builder: *block.Builder, own: *[]const block.Item, is_own: *bool, rules: *std.ArrayList(Rule)) Error!void {
        const items = builder.finish();
        if (is_own.*) own.* = items else if (items.len > 0) try rules.append(builder.a, .{ .head = .{ .kind = .declarations }, .items = items });
        is_own.* = false;
    }

    fn each(self: Reader, body: []const u8, comptime read: fn (Reader, Raw) Error!?Rule) Error![]const Rule {
        var out: std.ArrayList(Rule) = .empty;
        var tokens = tokensOf(body);
        while (skipTo(&tokens, .rule)) |start| {
            tokens.pos = start;
            const raw = nextRule(&tokens, .rule) orelse break;
            try out.append(self.a, try read(self, raw) orelse continue);
        }
        return out.items;
    }

    fn keyframe(self: Reader, raw: Raw) Error!?Rule {
        if (raw.name != null) return null;
        const body = raw.body orelse return null;
        const keys = try keyframeKeys(self.a, raw.prelude) orelse return null;
        return .{ .head = .{ .kind = .keyframe, .text = keys }, .items = try keyframeItems(self.a, body) };
    }

    fn featureNames(self: Reader, raw: Raw) Error!?Rule {
        const body = raw.body orelse return null;
        const name = try std.ascii.allocLowerString(self.a, raw.name orelse return null);
        for ([_][]const u8{ "stylistic", "styleset", "character-variant", "swash", "ornaments", "annotation" }) |known| {
            if (!eql(u8, name, known)) continue;
            return .{ .head = .{ .kind = .feature_names, .text = known }, .items = (try self.declared(body, .feature_names)).items };
        }
        return null;
    }

    /// The descriptors of a rule, and for `@page` also properties and the boxes in the margins.
    fn declared(self: Reader, body: []const u8, kind: Kind) Error!Block {
        var rules: std.ArrayList(Rule) = .empty;
        var builder: block.Builder = .{ .a = self.a };
        var tokens = tokensOf(body);
        while (skipTo(&tokens, .block)) |start| {
            tokens.pos = start;
            if (body[start] != '@') {
                const end = start + block.declarationEnd(body[start..]);
                tokens.pos = @min(end + 1, body.len);
                try builder.add(try declaration(self.a, kind, body[start..end]) orelse continue);
                continue;
            }
            const raw = nextRule(&tokens, .block) orelse break;
            const inside = raw.body orelse continue;
            const name = marginName(raw.name orelse continue) orelse continue;
            if (kind != .page or try hasContent(self.a, raw.prelude)) continue;
            try rules.append(self.a, .{ .head = .{ .kind = .margin, .text = name }, .items = try block.parse(self.a, inside) });
        }
        return .{ .items = builder.finish(), .rules = rules.items };
    }
};

fn keyframeItems(a: Allocator, text: []const u8) Error![]const block.Item {
    var kept: std.ArrayList(block.Item) = .empty;
    for (try block.parse(a, text)) |item| if (!item.important) try kept.append(a, item);
    return kept.items;
}

fn hasContent(a: Allocator, text: []const u8) Error!bool {
    const items = try component.parse(a, text) orelse return true;
    return items.len > 0;
}

/// Whether a custom property has all that it needs.
fn isDefined(items: []const block.Item) bool {
    var syntax: ?[]const u8 = null;
    var has_inherits = false;
    var has_initial = false;
    for (items) |item| {
        if (eql(u8, item.name, "syntax")) syntax = item.value;
        has_inherits = has_inherits or eql(u8, item.name, "inherits");
        has_initial = has_initial or eql(u8, item.name, "initial-value");
    }
    return has_inherits and (has_initial or eql(u8, syntax orelse return false, "\"*\""));
}

/// One declaration of a rule. Of those with descriptors only these are valid.
fn declaration(a: Allocator, kind: Kind, text: []const u8) Error!?[]const block.Item {
    var tokens = tokensOf(text);
    const name = nextSolid(&tokens);
    const colon = nextSolid(&tokens);
    if (name.kind != .ident or colon.kind != .colon) return null;
    if (try descriptors.parse(a, kind, try component.unescape(a, name.text), text[colon.end..])) |item| return try a.dupe(block.Item, &.{item});
    if (kind.hasDescriptors()) return null;
    const items = try block.parseDeclaration(a, text) orelse return null;
    if (kind != .position_try) return items;
    for (items) |item| if (item.important or !canPlace(item.name)) return null;
    return items;
}

/// Whether `@position-try` can set the property.
fn canPlace(name: []const u8) bool {
    for ([_][]const u8{ "margin-", "min-", "max-", "inset-" }) |start| if (std.mem.startsWith(u8, name, start)) return true;
    for ([_][]const u8{ "top", "right", "bottom", "left", "width", "height", "align-self", "justify-self", "position-anchor", "position-area" }) |known| {
        if (eql(u8, known, name)) return true;
    }
    return false;
}

fn nextSolid(tokens: *Tokenizer) tokenizer.Token {
    while (true) {
        const token = tokens.next() catch unreachable;
        if (token.kind != .whitespace and token.kind != .comment) return token;
    }
}

/// Takes a declaration that starts at `start`, or null when there is a rule or something broken. The
/// value of a property has no braces, so that rules without `;` are not read again and again.
fn nextDeclaration(a: Allocator, tokens: *Tokenizer, start: usize) Error!?[]const block.Item {
    const text = tokens.input;
    tokens.pos = start;
    const name = nextSolid(tokens);
    if (name.kind != .ident) return null;
    if (nextSolid(tokens).kind != .colon) return null;
    const is_custom = std.mem.startsWith(u8, name.text, "--");
    var depth: usize = 0;
    const end = while (true) {
        const token = tokens.next() catch unreachable;
        switch (token.kind) {
            .eof => break text.len,
            .lbrace => {
                if (!is_custom) return null;
                depth += 1;
            },
            .function, .lparen, .lbracket => depth += 1,
            .rparen, .rbracket, .rbrace => depth -|= 1,
            .semicolon => if (depth == 0) break token.start,
            else => {},
        }
    };
    tokens.pos = @min(end + 1, text.len);
    const items = try block.parseDeclaration(a, text[start..end]);
    // As a rule it would be broken as well.
    return if (items == null and is_custom) &.{} else items;
}

/// The keys of a keyframe as they are written: percentages.
pub fn keyframeKeys(a: Allocator, text: []const u8) Error!?[]const u8 {
    const items = try component.parse(a, text) orelse return null;
    if (items.len % 2 == 0) return null;
    var out: std.ArrayList(u8) = .empty;
    for (items, 0..) |item, i| {
        if (i % 2 == 1) {
            if (item.kind != .comma) return null;
            try out.appendSlice(a, ", ");
        } else if (item.is("from")) {
            try out.appendSlice(a, "0%");
        } else if (item.is("to")) {
            try out.appendSlice(a, "100%");
        } else {
            if (item.kind != .percentage or item.number < 0 or item.number > 100) return null;
            try out.appendSlice(a, try serialize.numberWith(a, @floatCast(item.number), "%"));
        }
    }
    return out.items;
}

/// The selector of `@page` as it is written, or null when it is not valid.
pub fn pageSelectorText(a: Allocator, text: []const u8) Error!?[]const u8 {
    return pageSelector(a, try component.parse(a, text) orelse return null);
}

/// A name, a pseudo-class or both.
fn pageSelector(a: Allocator, items: []const Component) Error!?[]const u8 {
    if (items.len == 0) return "";
    var out: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    if (items[0].kind == .ident) {
        if (items[0].is("auto")) return null;
        try component.appendIdent(a, &out, items[0].text);
        i = 1;
    }
    if (i == items.len) return out.items;
    if (i + 2 != items.len or !items[i].isDelim(':') or (i > 0 and items[i].space_before) or items[i + 1].space_before) return null;
    if (!items[i + 1].isAny(&.{ "first", "left", "right", "blank" })) return null;
    try out.append(a, ':');
    try out.appendSlice(a, try std.ascii.allocLowerString(a, items[i + 1].text));
    return out.items;
}

fn syntaxOfFamilies(a: Allocator, items: []const Component) Error!?[]const u8 {
    const item = try descriptors.parse(a, .font_palette_values, "font-family", if (items.len == 0) "" else spanOf(items)) orelse return null;
    return item.value;
}

/// The text from the first of `items` to the last, which are parts of one text.
fn spanOf(items: []const Component) []const u8 {
    const first = items[0].source;
    const last = items[items.len - 1].source;
    return first.ptr[0 .. @intFromPtr(last.ptr) + last.len - @intFromPtr(first.ptr)];
}

fn isReserved(name: []const u8) bool {
    return grammar.isCssWideKeyword(name) or eqlIgnoreCase(name, "default");
}

fn marginName(name: []const u8) ?[]const u8 {
    const known = [_][]const u8{
        "top-left-corner", "top-left",            "top-center", "top-right",   "top-right-corner", "bottom-left-corner", "bottom-left",  "bottom-center",
        "bottom-right",    "bottom-right-corner", "left-top",   "left-middle", "left-bottom",      "right-top",          "right-middle", "right-bottom",
    };
    for (known) |one| if (eqlIgnoreCase(one, name)) return one;
    return null;
}
