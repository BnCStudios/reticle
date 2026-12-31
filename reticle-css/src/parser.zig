const std = @import("std");
const animation = @import("animation.zig");
const stylesheet = @import("stylesheet.zig");
const media_query = @import("media_query.zig");
const container_query = @import("container_query.zig");
const tokenizer = @import("tokenizer.zig");
const source_text = @import("source_text.zig");
const supports = @import("supports.zig");
const keyframe_rules = @import("keyframe_rules.zig");
const nesting = @import("nesting.zig");
const declarations = @import("declarations.zig");
const specified = @import("specified/specified.zig");
const selector = @import("selector.zig");
const rule_parser = @import("cssom/rule_parser.zig");
const selector_parser = @import("selector_parser.zig");
const selectors_text = @import("cssom/selectors.zig");

const Registration = @import("registered_property.zig").Registration;
const Rule = stylesheet.Rule;
const MediaQuery = media_query.MediaQuery;
const ContainerQuery = container_query.ContainerQuery;
const ScopeRule = stylesheet.ScopeRule;
const Limits = stylesheet.Limits;
const ParseError = stylesheet.ParseError;
const Declaration = stylesheet.Declaration;
const StyleSheet = stylesheet.StyleSheet;
const Tokenizer = tokenizer.Tokenizer;
const trimCss = source_text.trimCss;
const parseMediaQuery = media_query.parseMediaQuery;
const evalSupportsCondition = supports.evalSupportsCondition;
const stripCommentsInline = source_text.stripCommentsInline;
const parseKeyframeName = keyframe_rules.parseKeyframeName;
const parseKeyframeStops = keyframe_rules.parseKeyframeStops;
const parseContainerQuery = container_query.parseContainerQuery;
const skipWsAndComments = source_text.skipWsAndComments;
const findBalancedBrace = source_text.findBalancedBrace;
const startsWithAtKeyword = source_text.startsWithAtKeyword;
const parseSingleDeclaration = declarations.parseSingleDeclaration;
const isIdentStart = tokenizer.isIdentStart;
const isIdentChar = tokenizer.isIdentChar;
const findBalancedParen = source_text.findBalancedParen;
const startsWithWordIgnoreCase = source_text.startsWithWordIgnoreCase;

const Selectors = struct {
    texts: []const []const u8,
    /// Those that can be matched.
    parsed: []const selector.ComplexSelector,
};

const ParseState = struct {
    aa: std.mem.Allocator,
    rules: std.ArrayList(Rule) = .empty,
    layer_decls: std.ArrayList([]const []const u8) = .empty,
    keyframes: std.ArrayList(animation.KeyframeRule) = .empty,
    registrations: std.ArrayList(Registration) = .empty,
    active_media: std.ArrayList(MediaQuery) = .empty,
    active_containers: std.ArrayList(ContainerQuery) = .empty,
    active_scopes: std.ArrayList(ScopeRule) = .empty,
    active_layer: std.ArrayList([]const u8) = .empty,
    next_order: u32 = 0,
    selectors: usize = 0,
    nested_bytes: usize = 0,
    next_anon_layer: u32 = 0,
    answers: specified.Answers,
    limits: Limits,
    namespaces: selector.Namespaces = .{},
    /// Whether a rule came that no `@namespace` can follow.
    is_past_namespaces: bool = false,

    /// A rule that is wrong or too late says nothing.
    fn declareNamespace(self: *ParseState, text: []const u8) ParseError!void {
        if (self.is_past_namespaces) return;
        const rule = try rule_parser.parseRule(self.aa, text, .top, .{}) orelse return;
        if (rule.head.kind != .namespace) return;
        if (rule.head.name.len == 0) self.namespaces.default = rule.head.text else try self.namespaces.prefixes.put(self.aa, rule.head.name, rule.head.text);
    }

    fn registerProperty(self: *ParseState, text: []const u8) ParseError!void {
        if (self.registrations.items.len >= self.limits.max_registrations) return;
        var registration = try Registration.parse(self.aa, text) orelse return;
        registration.media_queries = try self.aa.dupe(MediaQuery, self.active_media.items);
        try self.registrations.append(self.aa, registration);
    }

    fn recordLayerPath(self: *ParseState, path: []const []const u8) ParseError!void {
        if (path.len == 0) return;
        if (self.layer_decls.items.len >= self.limits.max_layers) return;
        const copy = try self.aa.dupe([]const u8, path);
        try self.layer_decls.append(self.aa, copy);
    }

    /// The selectors of a rule as they are written in `raw`, within `parents`. Null when one of them is wrong,
    /// which takes the whole rule with it. One that is right but not known here is only left out.
    fn readSelectors(self: *ParseState, raw: []const u8, parents: ?[]const []const u8) ParseError!?Selectors {
        const text = try source_text.selectorWithoutComments(self.aa, raw);
        return self.readList(text, if (parents != null) .nested else self.placeOutside(), parents, .descendant);
    }

    /// Where a selector stands that is in no style rule.
    fn placeOutside(self: *const ParseState) selectors_text.Place {
        return if (self.active_scopes.items.len > 0) .scoped else .top;
    }

    /// Outside of `parents` only what begins with a combinator is below the root of the scope, which is also what `&` is.
    fn readList(self: *ParseState, text: []const u8, place: selectors_text.Place, parents: ?[]const []const u8, implied: nesting.Implied) ParseError!?Selectors {
        const max = self.limits.max_selectors_per_rule;
        var written: std.ArrayList([]const u8) = .empty;
        var items: source_text.ListItems = .{ .text = text };
        while (items.next()) |one| {
            if (one.len == 0 or (place == .top and nesting.beginsWithCombinator(one))) return null;
            if (written.items.len < max) try written.append(self.aa, one);
        }
        const texts = if (parents) |around|
            try nesting.resolveNestedSelectors(self.aa, around, written.items, implied, &self.nested_bytes)
        else
            try nesting.resolveNestedSelectors(self.aa, &.{":where(:scope)"}, written.items, .nothing, &self.nested_bytes);
        var parsed: std.ArrayList(selector.ComplexSelector) = .empty;
        // One answer is for the whole list.
        var is_valid = false;
        for (texts) |one| {
            try parsed.append(self.aa, selector_parser.parseSelectorWith(self.aa, one, self.limits.max_not_depth, &self.namespaces) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                error.NestingLimitExceeded => continue,
                error.UnknownPrefix => return null,
                error.InvalidSelector => {
                    is_valid = is_valid or try self.isSelectorList(text, place);
                    if (is_valid) continue;
                    return null;
                },
            });
        }
        return .{ .texts = texts, .parsed = parsed.items };
    }

    fn isSelectorList(self: *ParseState, text: []const u8, place: selectors_text.Place) ParseError!bool {
        var scratch: std.heap.ArenaAllocator = .init(self.answers.a);
        defer scratch.deinit();
        var namespaces: selectors_text.Namespaces = .{ .has_default = self.namespaces.default != null };
        var prefixes = self.namespaces.prefixes.keyIterator();
        while (prefixes.next()) |prefix| try namespaces.add(scratch.allocator(), prefix.*);
        return try selectors_text.parse(scratch.allocator(), text, place, namespaces) != null;
    }

    /// `(start) to (end)`, each of which can be missing. Null when it is not valid. `parents` are those of the style
    /// rule around it, which are for the start only: the end is within the scope.
    fn readScope(self: *ParseState, raw: []const u8, parents: ?[]const []const u8) ParseError!?ScopeRule {
        var scope: ScopeRule = .{};
        var rest = trimCss(try source_text.selectorWithoutComments(self.aa, raw));
        if (rest.len > 0 and rest[0] == '(') {
            const close = findBalancedParen(rest, 0) orelse return null;
            scope.roots = try self.readBoundary(rest[1..close], if (parents != null) .nested else self.placeOutside(), parents) orelse return null;
            rest = trimCss(rest[close + 1 ..]);
        }
        if (rest.len == 0) return scope;
        if (!startsWithWordIgnoreCase(rest, "to")) return null;
        rest = trimCss(rest[2..]);
        if (rest.len == 0 or findBalancedParen(rest, 0) != rest.len - 1) return null;
        scope.limits = try self.readBoundary(rest[1 .. rest.len - 1], .scoped, null) orelse return null;
        return scope;
    }

    fn readBoundary(self: *ParseState, text: []const u8, place: selectors_text.Place, parents: ?[]const []const u8) ParseError!?[]const selector.ComplexSelector {
        const list = try self.readList(text, place, parents, .nothing) orelse return null;
        var elements: std.ArrayList(selector.ComplexSelector) = .empty;
        for (list.parsed) |one| {
            // A pseudo-element is no element that a scope can begin or end at.
            if (one.pseudoElement() == null) try elements.append(self.aa, one);
        }
        return elements.items;
    }

    fn emitRule(
        self: *ParseState,
        selectors: Selectors,
        decls: []const Declaration,
    ) ParseError!void {
        if (self.rules.items.len >= self.limits.max_rules) return error.RuleLimitExceeded;
        self.selectors += selectors.texts.len;
        if (self.selectors > self.limits.max_selectors) return error.RuleLimitExceeded;
        const media_copy = try self.aa.dupe(MediaQuery, self.active_media.items);
        const container_copy = try self.aa.dupe(ContainerQuery, self.active_containers.items);
        const scope_copy = try self.aa.dupe(ScopeRule, self.active_scopes.items);
        const layer_copy = try self.aa.dupe([]const u8, self.active_layer.items);
        try self.rules.append(self.aa, .{
            .selectors = selectors.texts,
            .parsed_selectors = selectors.parsed,
            .declarations = decls,
            .settings = try declarations.settingsOf(self.aa, decls, &self.answers),
            .media_queries = media_copy,
            .container_queries = container_copy,
            .scopes = scope_copy,
            .layer_path = layer_copy,
            .order = self.next_order,
        });
        self.next_order += 1;
    }
};

pub fn parseStylesheet(allocator: std.mem.Allocator, input: []const u8, limits: Limits) ParseError!StyleSheet {
    return parseInLayers(allocator, input, limits, null);
}

/// The style sheet as if all of it were in the layers that `layers` names, from the outermost on, with commas
/// between them. An empty name is that of a layer without one.
pub fn parseInLayers(allocator: std.mem.Allocator, input: []const u8, limits: Limits, layers: ?[]const u8) ParseError!StyleSheet {
    if (input.len > limits.max_input_bytes) return error.InputTooLarge;

    var arena = std.heap.ArenaAllocator.init(allocator);
    errdefer arena.deinit();
    const aa = arena.allocator();

    var state = ParseState{
        .aa = aa,
        .limits = limits,
        .answers = .{ .a = allocator },
    };
    defer state.answers.deinit();

    if (layers) |names| {
        const own = try aa.dupe(u8, names);
        var each = std.mem.splitScalar(u8, own, ',');
        while (each.next()) |name| if (try pushLayerBlock(&state, name) == 0) return error.RuleLimitExceeded;
    }
    var tok = try Tokenizer.init(input, limits);
    try parseBlock(&tok, input, &state, 0);

    const has_layers = state.layer_decls.items.len > 0 or for (state.rules.items) |rule| {
        if (rule.layer_path.len > 0) break true;
    } else false;
    return .{
        .has_layers = has_layers,
        .rules = try state.rules.toOwnedSlice(aa),
        .layer_declarations = try state.layer_decls.toOwnedSlice(aa),
        .keyframes = try state.keyframes.toOwnedSlice(aa),
        .registrations = state.registrations.items,
        .arena = arena,
    };
}

fn parseBlock(
    tok: *Tokenizer,
    input: []const u8,
    state: *ParseState,
    depth: u8,
) ParseError!void {
    while (true) {
        const t = try tok.next();
        switch (t.kind) {
            .eof => return,
            .rbrace => {
                if (depth > 0) return;
                continue;
            },
            .whitespace, .comment, .semicolon => continue,
            .at_keyword => {
                if (std.ascii.eqlIgnoreCase(t.text, "@namespace")) {
                    const end = while (true) {
                        const next = try tok.next();
                        if (next.kind == .eof or next.kind == .semicolon) break next.start;
                        if (next.kind != .lbrace) continue;
                        try skipBalancedBlock(tok);
                        break null;
                    };
                    if (end) |at| if (depth == 0) try state.declareNamespace(input[t.start..at]);
                    continue;
                }
                const may_precede = [_][]const u8{ "@charset", "@import", "@layer" };
                for (may_precede) |known| {
                    if (std.ascii.eqlIgnoreCase(t.text, known)) break;
                } else state.is_past_namespaces = true;
                if (std.ascii.eqlIgnoreCase(t.text, "@media")) {
                    const prelude_start = tok.pos;
                    var brace_found = false;
                    var prelude_end = tok.pos;
                    while (true) {
                        const pt = try tok.next();
                        if (pt.kind == .eof) break;
                        if (pt.kind == .semicolon) break;
                        if (pt.kind == .lbrace) {
                            prelude_end = pt.start;
                            brace_found = true;
                            break;
                        }
                    }
                    if (!brace_found) continue;
                    if (depth >= state.limits.max_media_depth) {
                        try skipBalancedBlock(tok);
                        continue;
                    }
                    const mq_text = trimCss(input[prelude_start..prelude_end]);
                    const mq = try parseMediaQuery(state.aa, mq_text);
                    try state.active_media.append(state.aa, mq);
                    try parseBlock(tok, input, state, depth + 1);
                    _ = state.active_media.pop();
                } else if (std.ascii.eqlIgnoreCase(t.text, "@supports")) {
                    const prelude_start = tok.pos;
                    var brace_found = false;
                    var prelude_end = tok.pos;
                    while (true) {
                        const pt = try tok.next();
                        if (pt.kind == .eof) break;
                        if (pt.kind == .semicolon) break;
                        if (pt.kind == .lbrace) {
                            prelude_end = pt.start;
                            brace_found = true;
                            break;
                        }
                    }
                    if (!brace_found) continue;
                    if (depth >= state.limits.max_media_depth) {
                        try skipBalancedBlock(tok);
                        continue;
                    }
                    const cond_text = trimCss(input[prelude_start..prelude_end]);
                    if (evalSupportsCondition(cond_text)) {
                        try parseBlock(tok, input, state, depth + 1);
                    } else {
                        try skipBalancedBlock(tok);
                    }
                } else if (std.ascii.eqlIgnoreCase(t.text, "@layer")) {
                    const prelude_start = tok.pos;
                    var brace_found = false;
                    var semi_found = false;
                    var prelude_end = tok.pos;
                    while (true) {
                        const pt = try tok.next();
                        if (pt.kind == .eof) break;
                        if (pt.kind == .semicolon) {
                            prelude_end = pt.start;
                            semi_found = true;
                            break;
                        }
                        if (pt.kind == .lbrace) {
                            prelude_end = pt.start;
                            brace_found = true;
                            break;
                        }
                    }
                    const prelude = stripCommentsInline(trimCss(input[prelude_start..prelude_end]));
                    if (semi_found) {
                        try registerLayerStatement(state, prelude);
                    } else if (brace_found) {
                        state.is_past_namespaces = true;
                        if (state.active_layer.items.len >= state.limits.max_layer_depth) {
                            try skipBalancedBlock(tok);
                            continue;
                        }
                        const pushed = try pushLayerBlock(state, prelude);
                        if (pushed == 0) {
                            try skipBalancedBlock(tok);
                            continue;
                        }
                        try parseBlock(tok, input, state, depth + 1);
                        state.active_layer.shrinkRetainingCapacity(state.active_layer.items.len - pushed);
                    }
                } else if (std.ascii.eqlIgnoreCase(t.text, "@keyframes") or std.ascii.eqlIgnoreCase(t.text, "@-webkit-keyframes")) {
                    const prelude_start = tok.pos;
                    var brace_found = false;
                    var prelude_end = tok.pos;
                    while (true) {
                        const pt = try tok.next();
                        if (pt.kind == .eof) break;
                        if (pt.kind == .semicolon) break;
                        if (pt.kind == .lbrace) {
                            prelude_end = pt.start;
                            brace_found = true;
                            break;
                        }
                    }
                    if (!brace_found) continue;
                    const body_start = tok.pos;
                    var body_end = tok.pos;
                    var brace_depth: usize = 1;
                    while (true) {
                        const bt = try tok.next();
                        if (bt.kind == .eof) {
                            body_end = bt.end;
                            break;
                        }
                        if (bt.kind == .lbrace) {
                            brace_depth += 1;
                        } else if (bt.kind == .rbrace) {
                            brace_depth -= 1;
                            if (brace_depth == 0) {
                                body_end = bt.start;
                                break;
                            }
                        }
                    }
                    const kf_name = parseKeyframeName(stripCommentsInline(trimCss(input[prelude_start..prelude_end]))) orelse continue;
                    if (state.keyframes.items.len >= state.limits.max_keyframes) continue;
                    const stops = try parseKeyframeStops(state.aa, input[body_start..body_end], state.limits);
                    const media_copy = try state.aa.dupe(MediaQuery, state.active_media.items);
                    try state.keyframes.append(state.aa, .{
                        .name = kf_name,
                        .stops = stops,
                        .media_queries = media_copy,
                    });
                } else if (std.ascii.eqlIgnoreCase(t.text, "@container")) {
                    const prelude_start = tok.pos;
                    var brace_found = false;
                    var prelude_end = tok.pos;
                    while (true) {
                        const pt = try tok.next();
                        if (pt.kind == .eof) break;
                        if (pt.kind == .semicolon) break;
                        if (pt.kind == .lbrace) {
                            prelude_end = pt.start;
                            brace_found = true;
                            break;
                        }
                    }
                    if (!brace_found) continue;
                    if (state.active_containers.items.len >= state.limits.max_container_depth) {
                        try skipBalancedBlock(tok);
                        continue;
                    }
                    const cq_text = trimCss(input[prelude_start..prelude_end]);
                    const cq = try parseContainerQuery(state.aa, cq_text);
                    try state.active_containers.append(state.aa, cq);
                    try parseBlock(tok, input, state, depth + 1);
                    _ = state.active_containers.pop();
                } else if (std.ascii.eqlIgnoreCase(t.text, "@scope")) {
                    const prelude_start = tok.pos;
                    var brace_found = false;
                    var prelude_end = tok.pos;
                    while (true) {
                        const pt = try tok.next();
                        if (pt.kind == .eof) break;
                        if (pt.kind == .semicolon) break;
                        if (pt.kind == .lbrace) {
                            prelude_end = pt.start;
                            brace_found = true;
                            break;
                        }
                    }
                    if (!brace_found) continue;
                    if (state.active_scopes.items.len >= state.limits.max_scope_depth) {
                        try skipBalancedBlock(tok);
                        continue;
                    }
                    const scope_text = trimCss(input[prelude_start..prelude_end]);
                    const scope_rule = try state.readScope(scope_text, null) orelse {
                        try skipBalancedBlock(tok);
                        continue;
                    };
                    try state.active_scopes.append(state.aa, scope_rule);
                    try parseBlock(tok, input, state, depth + 1);
                    _ = state.active_scopes.pop();
                } else {
                    try skipUnknownAtRule(tok);
                    if (std.ascii.eqlIgnoreCase(t.text, "@property")) try state.registerProperty(input[t.start..tok.pos]);
                }
            },
            else => {
                state.is_past_namespaces = true;
                const sel_start = t.start;
                var sel_end = t.end;
                var found_lbrace = false;
                while (true) {
                    const st = try tok.next();
                    if (st.kind == .eof) return;
                    if (st.kind == .lbrace) {
                        sel_end = st.start;
                        found_lbrace = true;
                        break;
                    }
                    if (st.kind == .semicolon) {
                        break;
                    }
                    if (st.kind == .rbrace) {
                        if (depth > 0) return;
                        break;
                    }
                }
                if (!found_lbrace) continue;

                const body_start = tok.pos;
                var body_end = tok.pos;
                var brace_depth: usize = 1;
                while (true) {
                    const bt = try tok.next();
                    if (bt.kind == .eof) {
                        body_end = bt.end;
                        break;
                    }
                    if (bt.kind == .lbrace) {
                        brace_depth += 1;
                    } else if (bt.kind == .rbrace) {
                        brace_depth -= 1;
                        if (brace_depth == 0) {
                            body_end = bt.start;
                            break;
                        }
                    }
                }

                const raw_selectors = input[sel_start..sel_end];
                const selectors = try state.readSelectors(raw_selectors, null) orelse continue;

                const raw_body = input[body_start..body_end];
                try parseStyleRuleBody(state, selectors, raw_body, 0, depth);
            },
        }
    }
}

fn parseStyleRuleBody(
    state: *ParseState,
    parent_selectors: Selectors,
    raw_body: []const u8,
    nesting_depth: u8,
    media_depth: u8,
) ParseError!void {
    var pending_decls: std.ArrayList(Declaration) = .empty;
    var emitted_any = false;

    var i: usize = 0;
    while (i < raw_body.len) {
        i = skipWsAndComments(raw_body, i);
        if (i >= raw_body.len) break;
        if (raw_body[i] == ';') {
            i += 1;
            continue;
        }

        // Scan forward to determine whether this statement is a declaration (`;` or EOF)
        // or a nested block (`{ ... }`), respecting strings, comments, parens, and brackets.
        const stmt_start = i;
        const is_custom = std.mem.startsWith(u8, raw_body[i..], "--");
        var scan = i;
        var pdepth: usize = 0;
        var bdepth: usize = 0;
        var quote: u8 = 0;
        var delim_kind: enum { eof, semi, lbrace } = .eof;
        var delim_pos: usize = raw_body.len;

        while (scan < raw_body.len) : (scan += 1) {
            const c = raw_body[scan];
            if (c == '\\' and scan + 1 < raw_body.len) {
                scan += 1;
                continue;
            }
            if (quote != 0) {
                if (c == quote) quote = 0;
                continue;
            }
            if (c == '/' and scan + 1 < raw_body.len and raw_body[scan + 1] == '*') {
                scan += 2;
                while (scan + 1 < raw_body.len and !(raw_body[scan] == '*' and raw_body[scan + 1] == '/')) : (scan += 1) {}
                if (scan + 1 < raw_body.len) scan += 1;
                continue;
            }
            if (c == '"' or c == '\'') {
                quote = c;
                continue;
            }
            if (c == '(') {
                pdepth += 1;
                continue;
            }
            if (c == ')' and pdepth > 0) {
                pdepth -= 1;
                continue;
            }
            if (c == '[') {
                bdepth += 1;
                continue;
            }
            if (c == ']' and bdepth > 0) {
                bdepth -= 1;
                continue;
            }
            if (pdepth == 0 and bdepth == 0) {
                if (c == ';') {
                    delim_kind = .semi;
                    delim_pos = scan;
                    break;
                }
                if (c == '{' and is_custom) {
                    scan = findBalancedBrace(raw_body, scan) orelse raw_body.len;
                } else if (c == '{') {
                    delim_kind = .lbrace;
                    delim_pos = scan;
                    break;
                }
            }
        }

        if (delim_kind == .lbrace) {
            // Find matching closing brace for the nested block.
            const block_start = delim_pos + 1;
            const block_end = findBalancedBrace(raw_body, delim_pos) orelse raw_body.len;
            i = if (block_end < raw_body.len) block_end + 1 else raw_body.len;

            // Flush any declarations accumulated before this nested rule to preserve cascade order.
            if (pending_decls.items.len > 0) {
                try state.emitRule(parent_selectors, try pending_decls.toOwnedSlice(state.aa));
                emitted_any = true;
            }

            const prelude = stripCommentsInline(trimCss(raw_body[stmt_start..delim_pos]));
            const nested_body = raw_body[block_start..block_end];

            if (prelude.len > 0 and prelude[0] == '@') {
                try handleNestedAtRule(state, parent_selectors, prelude, nested_body, nesting_depth, media_depth);
            } else if (prelude.len > 0 and nesting_depth < state.limits.max_nesting_depth) {
                if (try state.readSelectors(prelude, parent_selectors.texts)) |resolved| {
                    try parseStyleRuleBody(state, resolved, nested_body, nesting_depth + 1, media_depth);
                    emitted_any = true;
                }
            }
        } else {
            const chunk = trimCss(raw_body[stmt_start..delim_pos]);
            i = if (delim_kind == .semi) delim_pos + 1 else raw_body.len;
            if (chunk.len == 0) continue;

            if (chunk[0] == '@') {
                // Nested statement at-rule (e.g. `@layer foo, bar;`)
                if (startsWithAtKeyword(chunk, "@layer")) {
                    const rest = stripCommentsInline(trimCss(chunk["@layer".len..]));
                    try registerLayerStatement(state, rest);
                }
                continue;
            }

            if (pending_decls.items.len < state.limits.max_declarations_per_rule) {
                if (parseSingleDeclaration(chunk)) |decl| {
                    try pending_decls.append(state.aa, decl);
                }
            }
        }
    }

    if (pending_decls.items.len > 0 or !emitted_any) {
        try state.emitRule(parent_selectors, try pending_decls.toOwnedSlice(state.aa));
    }
}

fn handleNestedAtRule(
    state: *ParseState,
    parent_selectors: Selectors,
    prelude: []const u8,
    nested_body: []const u8,
    nesting_depth: u8,
    media_depth: u8,
) ParseError!void {
    if (startsWithAtKeyword(prelude, "@media")) {
        if (media_depth >= state.limits.max_media_depth) return;
        const mq_text = trimCss(prelude["@media".len..]);
        const mq = try parseMediaQuery(state.aa, mq_text);
        try state.active_media.append(state.aa, mq);
        try parseStyleRuleBody(state, parent_selectors, nested_body, nesting_depth, media_depth + 1);
        _ = state.active_media.pop();
    } else if (startsWithAtKeyword(prelude, "@supports")) {
        if (media_depth >= state.limits.max_media_depth) return;
        const cond_text = trimCss(prelude["@supports".len..]);
        if (evalSupportsCondition(cond_text)) {
            try parseStyleRuleBody(state, parent_selectors, nested_body, nesting_depth, media_depth + 1);
        }
    } else if (startsWithAtKeyword(prelude, "@layer")) {
        if (state.active_layer.items.len >= state.limits.max_layer_depth) return;
        const layer_text = stripCommentsInline(trimCss(prelude["@layer".len..]));
        const pushed = try pushLayerBlock(state, layer_text);
        if (pushed == 0) return;
        try parseStyleRuleBody(state, parent_selectors, nested_body, nesting_depth, media_depth);
        state.active_layer.shrinkRetainingCapacity(state.active_layer.items.len - pushed);
    } else if (startsWithAtKeyword(prelude, "@container")) {
        if (state.active_containers.items.len >= state.limits.max_container_depth) return;
        const cq_text = trimCss(prelude["@container".len..]);
        const cq = try parseContainerQuery(state.aa, cq_text);
        try state.active_containers.append(state.aa, cq);
        try parseStyleRuleBody(state, parent_selectors, nested_body, nesting_depth, media_depth);
        _ = state.active_containers.pop();
    } else if (startsWithAtKeyword(prelude, "@scope")) {
        if (state.active_scopes.items.len >= state.limits.max_scope_depth) return;
        const scope_text = trimCss(prelude["@scope".len..]);
        const scope_rule = try state.readScope(scope_text, parent_selectors.texts) orelse return;
        try state.active_scopes.append(state.aa, scope_rule);
        try parseStyleRuleBody(state, parent_selectors, nested_body, nesting_depth, media_depth);
        _ = state.active_scopes.pop();
    }
}

fn registerLayerStatement(state: *ParseState, prelude: []const u8) ParseError!void {
    if (prelude.len == 0) return;
    var it = std.mem.splitScalar(u8, prelude, ',');
    while (it.next()) |raw_name| {
        const name = stripCommentsInline(trimCss(raw_name));
        if (name.len == 0) return;
        const segs = try parseDottedLayerName(state.aa, name) orelse return;
        if (state.active_layer.items.len + segs.len > state.limits.max_layer_depth) continue;
        var full: std.ArrayList([]const u8) = .empty;
        try full.appendSlice(state.aa, state.active_layer.items);
        try full.appendSlice(state.aa, segs);
        try state.recordLayerPath(full.items);
    }
}

fn pushLayerBlock(state: *ParseState, prelude: []const u8) ParseError!usize {
    if (prelude.len == 0) {
        // Anonymous layer `@layer { ... }`
        const anon_name = try std.fmt.allocPrint(state.aa, "__anon_{d}", .{state.next_anon_layer});
        state.next_anon_layer += 1;
        try state.active_layer.append(state.aa, anon_name);
        try state.recordLayerPath(state.active_layer.items);
        return 1;
    }
    const segs = try parseDottedLayerName(state.aa, prelude) orelse return 0;
    if (state.active_layer.items.len + segs.len > state.limits.max_layer_depth) return 0;
    for (segs) |seg| {
        try state.active_layer.append(state.aa, seg);
    }
    try state.recordLayerPath(state.active_layer.items);
    return segs.len;
}

fn parseDottedLayerName(aa: std.mem.Allocator, raw: []const u8) ParseError!?[][]const u8 {
    if (raw.len == 0) return null;
    var segs: std.ArrayList([]const u8) = .empty;
    var it = std.mem.splitScalar(u8, raw, '.');
    while (it.next()) |part| {
        if (part.len == 0) return null;
        if (!isValidLayerIdent(part)) return null;
        try segs.append(aa, part);
    }
    if (segs.items.len == 0) return null;
    return try segs.toOwnedSlice(aa);
}

pub fn isValidLayerIdent(s: []const u8) bool {
    if (s.len == 0) return false;
    if (!isIdentStart(s, 0)) return false;
    for (s) |c| {
        if (!isIdentChar(c)) return false;
    }
    return true;
}

fn skipUnknownAtRule(tok: *Tokenizer) ParseError!void {
    while (true) {
        const t = try tok.next();
        switch (t.kind) {
            .eof, .semicolon => return,
            .lbrace => {
                try skipBalancedBlock(tok);
                return;
            },
            else => continue,
        }
    }
}

fn skipBalancedBlock(tok: *Tokenizer) ParseError!void {
    var depth: usize = 1;
    while (depth > 0) {
        const t = try tok.next();
        switch (t.kind) {
            .eof => return,
            .lbrace => depth += 1,
            .rbrace => depth -= 1,
            else => continue,
        }
    }
}
