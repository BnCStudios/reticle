//! Conservative global absence proof for read-only CSS selector admission.
//! True means that every comma branch requires an anchor absent from the
//! complete document index. False means unknown or potentially reachable.
const std = @import("std");
const datetime_hosts = @import("datetime_hosts.zig");

pub const Kind = enum { tag, class, id };

/// Return true unless the document owner can prove global absence. Use
/// ASCII-case-insensitive membership for all three kinds (overapproximates
/// exact HTML/CSS matching, and also covers ASCII quirks-mode matching).
/// Include hidden nodes and unrendered subtrees; the index is about DOM reach.
pub const Index = struct {
    ctx: *const anyopaque,
    contains: *const fn (*const anyopaque, Kind, []const u8) bool,
    /// Optional exact data-* attribute membership. Compare attribute names
    /// ASCII-case-insensitively and values exactly. Values come from ordinary
    /// CSS string/identifier tokens; index decoded DOM attribute values.
    /// Return true for a name/value pair whose absence is not known.
    containsExactAttribute: ?*const fn (*const anyopaque, []const u8, []const u8) bool = null,
    /// Only a stateless first frame whose host guarantees no pointer target.
    initial_pointer_outside: bool = false,
    /// Source-bound stateless paired host, not a general first-frame flag.
    programmatic_positive_terminal_hover_absent: bool = false,
    programmatic_paint_only_empty_rules: bool = false,

    /// Exact linked static capture only. Prunes a bare HTML type branch
    /// only when its complete existing type witness proves absence.
    prune_wide_type_lists: bool = false,
    initial_press_absent: bool = false,
    programmatic_positive_press_absent: bool = false,
    stock_archived_interaction_attachment: bool = false,
    stock_html_rtl_attr_absent: bool = false,
    matchesBoundedChain: ?*const fn (*const anyopaque, BoundedChain) bool = null,
    /// Necessary same-element class co-occurrence for the quiet source.
    /// Provider ignores all relationships and state, including checkedness.
    matchesQuietBoundedClasses: ?*const fn (*const anyopaque, BoundedChain) bool = null,
    /// Fresh, scripts-off top-level document; no host/input or autofocus target.
    initial_focus_absent: bool = false,
    programmatic_positive_focus_absent: bool = false,
    stock_chromium_datetime_hosts_absent: bool = false,
    stock_chromium_inner_spin_hosts_absent: bool = false,
    stock_fixed_archive_spin_parts: bool = false,
    stock_chromium_details_marker_hosts_absent: bool = false,
    stock_html_type_search_absent: bool = false,
    archive_input_hosts_absent: bool = false,
    markerAncestryPossible: ?*const fn (*const anyopaque, []const u8, []const u8) bool = null,
    descendantAncestryPossible: ?*const fn (*const anyopaque, []const u8, []const u8, []const u8) bool = null,
    stock_fixed_capture_terminal_ua_parts: bool = false,
    stock_html_type_color_absent: bool = false,
    stock_html_type_file_absent: bool = false,
    native_input_owners: ?u16 = null,
    stock_html_type_range_absent: bool = false,
    /// Fixed original HTML: no lexical disabled attribute, including fieldsets.
    stock_html_disabled_absent: bool = false,
    stock_html_aria_disabled_absent: bool = false,
    stock_html_control_attrs: ControlAttributes = .{},
    stock_fixed_control_type_subjects: bool = false,
    /// Optional immutable HTML first-frame evidence, never a partial DOM.
    /// Return true for names whose global absence cannot be established.
    containsAttributeName: ?*const fn (*const anyopaque, []const u8) bool = null,
    pub fn terminalHoverAbsent(self: Index) bool {
        return self.initial_pointer_outside or self.programmatic_positive_terminal_hover_absent;
    }
};

/// Static HTML type absence is allowed only for local names that are never
/// inserted/renamed by the HTML parser without a matching source start tag.
/// Reconstruction of formatting elements can clone them, but needs an
/// original opener. Unknown names and all implied/alias-prone names (such as
/// html, head, body, br, p, img, tbody, tr, and colgroup) remain possible.
///
/// Deliberately scan original source bytes, not the partial DOM or parsed
/// tokens. A candidate prefix inside comments, raw text, malformed tags, or
/// a longer tag keeps the rule; these conservative hits do not prove presence.
pub const TypeAnchors = struct {
    ready: bool = false,
    candidates: u64 = 0,

    const Type = enum {
        abbr,
        address,
        article,
        aside,
        a,
        b,
        blockquote,
        button,
        cite,
        code,
        dd,
        dfn,
        dl,
        dt,
        em,
        fieldset,
        footer,
        h1,
        h2,
        h3,
        h4,
        h5,
        h6,
        header,
        input,
        kbd,
        legend,
        li,
        main,
        mark,
        nav,
        ol,
        optgroup,
        option,
        pre,
        progress,
        q,
        samp,
        section,
        select,
        small,
        span,
        strong,
        sub,
        summary,
        sup,
        table,
        textarea,
        time,
        ul,
        @"var",
    };

    pub fn fromStaticHtml(source: []const u8) TypeAnchors {
        return fromStaticHtmlWithExplicitControls(source, false);
    }

    pub fn fromStaticHtmlWithExplicitControls(source: []const u8, control_anchors: bool) TypeAnchors {
        return fromScopedStaticHtml(source, control_anchors, false);
    }

    pub fn fromScopedStaticHtml(source: []const u8, control_anchors: bool, explicit_closed_anchors: bool) TypeAnchors {
        // The certificate's start-of-document check disallows alternative
        // encodings/BOM. Invalid UTF-8 or NULs disable this proof altogether
        // rather than assuming tokenizer replacement behavior.
        if (source.len == 0 or !std.unicode.utf8ValidateSlice(source) or std.mem.indexOfScalar(u8, source, 0) != null)
            return .{};
        var result: TypeAnchors = .{ .ready = true };
        inline for (@typeInfo(Type).@"enum".field_names, 0..) |field, i| {
            const direct = std.ascii.findIgnoreCase(source, "<" ++ field) != null;
            // Treat legacy isindex opener as a possible input source even
            // though contemporary HTML does not synthesize an input for it.
            const legacy_input = comptime std.mem.eql(u8, field, "input");
            const scoped_control = comptime std.mem.eql(u8, field, "summary") or std.mem.eql(u8, field, "progress");
            // HTML tree construction can imply tbody and repair other table
            // descendants, but does not introduce a table without its own
            // opener. q also only arises from a source q opener. The fixed
            // scope still treats all lexical hits as possible, including
            // comments, raw text, and longer prefixed element names.
            const scoped_explicit = comptime std.mem.eql(u8, field, "q") or std.mem.eql(u8, field, "table") or
                std.mem.eql(u8, field, "option") or std.mem.eql(u8, field, "optgroup");
            if (direct or (scoped_control and !control_anchors) or (scoped_explicit and !explicit_closed_anchors) or
                (legacy_input and std.ascii.findIgnoreCase(source, "<isindex") != null))
                result.candidates |= @as(u64, 1) << i;
        }
        return result;
    }

    pub fn couldContain(self: TypeAnchors, name: []const u8) bool {
        if (!self.ready) return true;
        inline for (@typeInfo(Type).@"enum".field_names, 0..) |field, i| {
            if (std.ascii.eqlIgnoreCase(field, name))
                return self.candidates & (@as(u64, 1) << i) != 0;
        }
        return true;
    }
};

const max_bytes = 4096;
const max_depth = 12;

/// HTML tokenization never expands character references in attribute names.
/// Case adjustment preserves these ASCII bytes up to ASCII case. Before an
/// attribute token closes, exact name bytes must be followed by one of these
/// HTML name terminators. No preceding boundary is assumed: malformed
/// adjacency, namespaced suffixes, comments or raw text can all block proof.
/// Parser-generated shells and synthetic table elements do not invent attrs;
/// clones/merged attr collections preserve the original name tokens.
pub fn staticHtmlMayContainAttribute(source: []const u8, name: []const u8) bool {
    if (name.len == 0) return true;
    var rest = source;
    while (std.ascii.findIgnoreCase(rest, name)) |i| {
        const end = i + name.len;
        if (end == rest.len or space(rest[end]) or rest[end] == '/' or rest[end] == '>' or rest[end] == '=') return true;
        rest = rest[i + 1 ..];
    }
    return false;
}

/// For exact HTML [dir=rtl] (ASCII-insensitive by default), only
/// unambiguously spelled ltr/auto values are false. Scan raw candidate
/// suffixes without assuming a preceding name boundary; references,
/// ambiguous adjacency and unfamiliar spelling never buy absence.
pub fn staticHtmlRtlAttributeAbsent(source: []const u8) bool {
    return staticHtmlRtlAttributeAbsentWithBudget(source, false);
}

/// A larger route is reserved for an authenticated fixed capture. This
/// changes only the scanning bound, not which raw spellings buy certainty.
pub fn staticHtmlRtlAttributeAbsentWithBudget(source: []const u8, authenticated_archive: bool) bool {
    const limit: usize = if (authenticated_archive) 256 * 1024 else 128 * 1024;
    if (source.len == 0 or source.len > limit or !std.unicode.utf8ValidateSlice(source) or
        std.mem.indexOfScalar(u8, source, 0) != null) return false;
    var rest = source;
    while (std.ascii.findIgnoreCase(rest, "dir")) |hit| {
        var tail = rest[hit + 3 ..];
        rest = rest[hit + 1 ..];
        if (tail.len == 0) return false;
        if (!space(tail[0]) and tail[0] != '=' and tail[0] != '/' and tail[0] != '>') continue;
        tail = std.mem.trimStart(u8, tail, " \t\r\n\x0c");
        if (tail.len == 0 or tail[0] != '=') return false;
        tail = std.mem.trimStart(u8, tail[1..], " \t\r\n\x0c");
        if (tail.len == 0) return false;
        const quote = tail[0];
        const quoted = quote == '\'' or quote == '"';
        if (quoted) tail = tail[1..];
        const end = if (quoted)
            std.mem.indexOfScalar(u8, tail, quote) orelse return false
        else
            std.mem.indexOfAny(u8, tail, " \t\r\n\x0c>") orelse return false;
        const value = tail[0..end];
        if (!std.ascii.eqlIgnoreCase(value, "ltr") and !std.ascii.eqlIgnoreCase(value, "auto")) return false;
    }
    return true;
}

/// Frozen HTML control attributes checked once per document. A positive
/// selector can only match when its literal unnamespaced attribute exists.
pub const ControlAttributes = struct {
    absent: u8 = 0,
    const names = [_][]const u8{ "size", "cols", "rows", "list", "multiple", "placeholder" };

    pub fn fromValidatedHtml(source: []const u8) ControlAttributes {
        var result: ControlAttributes = .{};
        for (names, 0..) |name, i| {
            if (!staticHtmlMayContainAttribute(source, name)) result.absent |= @as(u8, 1) << @intCast(i);
        }
        return result;
    }

    fn excludes(self: ControlAttributes, name: []const u8) bool {
        for (names, 0..) |candidate, i| {
            if (std.ascii.eqlIgnoreCase(name, candidate)) return self.absent & (@as(u8, 1) << @intCast(i)) != 0;
        }
        return false;
    }
};

pub fn definitelyAbsent(selector: []const u8, index: Index) bool {
    return check(selector, index, true, index.initial_pointer_outside, index.initial_focus_absent);
}

/// Report whether the pre-existing non-type proof alone was sufficient.
pub fn definitelyAbsentWithoutType(selector: []const u8, index: Index) bool {
    return check(selector, index, false, index.initial_pointer_outside, index.initial_focus_absent);
}

pub fn definitelyAbsentWithoutPointer(selector: []const u8, index: Index) bool {
    return check(selector, index, true, false, index.initial_focus_absent);
}

pub fn definitelyAbsentWithoutPress(selector: []const u8, index: Index) bool {
    var disabled = index;
    disabled.initial_press_absent = false;
    return definitelyAbsent(selector, disabled);
}

pub fn definitelyAbsentWithoutFocus(selector: []const u8, index: Index) bool {
    return check(selector, index, true, index.initial_pointer_outside, false);
}

pub fn definitelyAbsentWithoutAttributeName(selector: []const u8, index: Index) bool {
    var disabled = index;
    disabled.containsAttributeName = null;
    return definitelyAbsent(selector, disabled);
}

pub fn definitelyAbsentWithoutDatetimeHosts(selector: []const u8, index: Index) bool {
    var disabled = index;
    disabled.stock_chromium_datetime_hosts_absent = false;
    return definitelyAbsent(selector, disabled);
}

pub fn definitelyAbsentWithoutInnerSpinHosts(selector: []const u8, index: Index) bool {
    var disabled = index;
    disabled.stock_chromium_inner_spin_hosts_absent = false;
    return definitelyAbsent(selector, disabled);
}

pub fn definitelyAbsentWithoutFileOrColorHosts(selector: []const u8, index: Index) bool {
    var disabled = index;
    disabled.stock_html_type_file_absent = false;
    disabled.stock_html_type_range_absent = false;
    disabled.stock_html_type_color_absent = false;
    return definitelyAbsent(selector, disabled);
}

pub fn definitelyAbsentWithoutHtmlTypeSearch(selector: []const u8, index: Index) bool {
    var disabled = index;
    disabled.stock_html_type_search_absent = false;
    return definitelyAbsent(selector, disabled);
}

fn check(selector: []const u8, index: Index, type_anchors: bool, pointer_anchors: bool, focus_anchors: bool) bool {
    if (selector.len == 0 or selector.len > max_bytes) return false;
    // Escapes and comments can alter token boundaries. Do not claim absence
    // for syntax outside the scanner (even when an apparent anchor is absent).
    for (selector) |ch| if (ch >= 0x80 or ch == 0 or ch == '\\') return false;
    if (std.mem.indexOf(u8, selector, "/*") != null) return false;

    var parser: Parser = .{ .source = selector, .index = index, .type_anchors = type_anchors, .pointer_anchors = pointer_anchors, .focus_anchors = focus_anchors };
    parser.skipSpace();
    while (true) {
        const start = parser.pos;
        const absent = parser.branch() orelse return false;
        if (!absent) {
            const match = index.matchesBoundedChain orelse return false;
            const branch = std.mem.trimEnd(u8, selector[start..parser.pos], " \t\r\n\x0c");
            const chain = BoundedChain.parse(branch) orelse return false;
            var state_absent = false;
            for (chain.parts[0..chain.count]) |part| state_absent = state_absent or switch (part.state) {
                .hover => pointer_anchors,
                .press => index.initial_press_absent,
                .focus => focus_anchors,
                else => false,
            };
            if (!state_absent and match(index.ctx, chain)) return false;
        }
        if (parser.pos == selector.len) return true;
        if (parser.peek() != ',') return false;
        parser.pos += 1;
        parser.skipSpace();
    }
}

/// The quiet paired host proves that even the ultimate positive focus
/// subject is absent. This lexical proof intentionally uses no other
/// mutable state, type/attribute absence, or broader archive selector rules.
pub fn quietPositiveFocusAbsent(selector: []const u8, index: Index) bool {
    if (!index.programmatic_positive_focus_absent) return false;
    const Unknown = struct {
        fn contains(_: *const anyopaque, _: Kind, _: []const u8) bool {
            return true;
        }
    };
    const focus_only: Index = .{ .ctx = index.ctx, .contains = Unknown.contains, .initial_focus_absent = true };
    return check(selector, focus_only, false, false, true) and !check(selector, focus_only, false, false, false);
}

/// The caller already has a structurally bounded normal qualified rule.
/// Empty whitespace and separators are inert in a paint-only replay, even
/// when a retained selector may match. Never classify comments, malformed
/// escapes, custom properties or nested syntax as empty.
pub fn paintOnlyEmptyDeclarations(body: []const u8) bool {
    for (body) |ch| switch (ch) {
        ' ', '\t', '\n', '\r', '\x0c', ';' => {},
        else => return false,
    };
    return true;
}

pub const HoverProjection = struct { written: usize, removed: usize };

/// Remove only syntactically proven positive, terminal :hover branches from
/// the caller's explicit pointer-outside first-frame lane. This splitter never
/// treats commas inside strings, attributes or functional pseudo arguments as
/// branch boundaries; source bytes of every retained branch are untouched.
///
/// The caller must compile the full retained list before admitting the rule.
pub fn projectPositiveHoverList(
    selector: []const u8,
    output: []u8,
    max_branches: usize,
    supports_prefix: *const fn ([]const u8) bool,
) ?HoverProjection {
    const result = projectInitialInteractionList(selector, output, max_branches, supports_prefix, true, false, false) orelse return null;
    return .{ .written = result.written, .removed = result.hover };
}

pub const InitialInteractionProjection = struct {
    written: usize = 0,
    hover: usize = 0,
    press: usize = 0,
};

pub fn projectInitialInteractionList(
    selector: []const u8,
    output: []u8,
    max_branches: usize,
    supports_prefix: *const fn ([]const u8) bool,
    hover: bool,
    press: bool,
    focus: bool,
) ?InitialInteractionProjection {
    return projectInitialInteractionListFor(selector, output, max_branches, supports_prefix, hover, press, focus, false);
}

pub fn projectInitialInteractionListFor(
    selector: []const u8,
    output: []u8,
    max_branches: usize,
    supports_prefix: *const fn ([]const u8) bool,
    hover: bool,
    press: bool,
    focus: bool,
    allow_descendant: bool,
) ?InitialInteractionProjection {
    if (selector.len == 0 or selector.len > max_bytes or output.len < selector.len) return null;
    for (selector) |ch| if (ch >= 0x80 or ch == 0 or ch == '\\') return null;
    if (std.mem.indexOf(u8, selector, "/*") != null) return null;

    var depth: usize = 0;
    var stack: [max_depth]u8 = undefined;
    var quote: u8 = 0;
    var start: usize = 0;
    var branches: usize = 0;
    var retained: usize = 0;
    var state: InitialInteractionProjection = .{};
    for (0..selector.len + 1) |i| {
        const end = i == selector.len;
        if (end and (depth != 0 or quote != 0)) return null;
        const ch = if (end) @as(u8, ',') else selector[i];
        if (quote != 0) {
            if (ch == quote) quote = 0 else if (ch == '\r' or ch == '\n' or ch == '\x0c') return null;
            continue;
        }
        switch (ch) {
            '"', '\'' => quote = ch,
            '[', '(' => {
                if (depth == max_depth) return null;
                stack[depth] = if (ch == '[') ']' else ')';
                depth += 1;
            },
            ']', ')' => {
                if (depth == 0 or stack[depth - 1] != ch) return null;
                depth -= 1;
            },
            '{', '}', ';' => return null,
            ',' => if (depth == 0) {
                if (branches == max_branches) return null;
                branches += 1;
                const bytes = selector[start..i];
                const branch = std.mem.trim(u8, bytes, " \t\r\n\x0c");
                if (branch.len == 0) return null;
                if (hover and terminalHover(branch, supports_prefix, allow_descendant)) {
                    state.hover += 1;
                } else if (press and (terminalPressed(branch, supports_prefix, focus, allow_descendant) or
                    (focus and allow_descendant and ancestorPressed(branch, supports_prefix))))
                {
                    state.press += 1;
                } else {
                    if (retained != 0) {
                        output[state.written] = ',';
                        state.written += 1;
                    }
                    @memcpy(output[state.written..][0..bytes.len], bytes);
                    state.written += bytes.len;
                    retained += 1;
                }
                start = i + 1;
            },
            else => {},
        }
    }
    return if (state.hover != 0 or state.press != 0) state else null;
}

fn terminalHover(branch: []const u8, supports_prefix: *const fn ([]const u8) bool, allow_descendant: bool) bool {
    const hover = ":hover";
    if (!std.ascii.endsWithIgnoreCase(branch, hover)) return false;
    const prefix = branch[0 .. branch.len - hover.len];
    if (prefix.len == 0) return true;
    // Whitespace immediately before the pseudo starts another compound.
    return !space(prefix[prefix.len - 1]) and
        (supports_prefix(prefix) or (allow_descendant and simpleDescendantPrefix(prefix, supports_prefix)));
}

/// Press-state absence is separate from the spelling of an authored class.
/// Permit a supported host compound, optionally one ordinary adjacent
/// relationship. No :active argument, negation or pseudo-element borrowing.
fn terminalPressed(raw: []const u8, supports_prefix: *const fn ([]const u8) bool, focus: bool, allow_descendant: bool) bool {
    const active = ":active";
    const focus_visible = ":focus-visible";
    const branch = if (focus and std.ascii.endsWithIgnoreCase(raw, focus_visible))
        raw[0 .. raw.len - focus_visible.len]
    else
        raw;
    if (!std.ascii.endsWithIgnoreCase(branch, active)) return false;
    const prefix = branch[0 .. branch.len - active.len];
    if (prefix.len == 0) return true;
    if (space(prefix[prefix.len - 1])) return false;
    if (supports_prefix(prefix) or (allow_descendant and simpleDescendantPrefix(prefix, supports_prefix))) return true;
    const adjacent = std.mem.indexOfScalar(u8, prefix, '+') orelse return false;
    const left = std.mem.trim(u8, prefix[0..adjacent], " \t\r\n\x0c");
    const right = std.mem.trimStart(u8, prefix[adjacent + 1 ..], " \t\r\n\x0c");
    const simple_negative_class = left.len > ":not()".len and
        std.ascii.startsWithIgnoreCase(left, ":not(") and left[left.len - 1] == ')' and singleClassPrefix(left[5 .. left.len - 1]);
    return left.len != 0 and right.len != 0 and (supports_prefix(left) or simple_negative_class) and supports_prefix(right);
}

/// Exactly two or three ordinary descendant compounds; one explicit host
/// carries the required positive :active, before the ultimate subject.
fn ancestorPressed(branch: []const u8, supports_prefix: *const fn ([]const u8) bool) bool {
    if (std.mem.indexOfAny(u8, branch, "[]()<>+~") != null) return false;
    const active = ":active";
    var words = std.mem.tokenizeAny(u8, branch, " \t\r\n\x0c");
    var count: usize = 0;
    var pressed: ?usize = null;
    while (words.next()) |word| {
        count += 1;
        if (count > 3) return false;
        if (std.ascii.endsWithIgnoreCase(word, active)) {
            if (pressed != null or word.len == active.len or !supports_prefix(word[0 .. word.len - active.len])) return false;
            pressed = count;
        } else if (!supports_prefix(word)) return false;
    }
    return if (pressed) |part| part < count else false;
}

/// The bounded chain has two or three independently supported element
/// compounds. Lexical whitespace cannot come from a functional/attribute
/// argument. The caller already proved pointer/press absence separately.
fn simpleDescendantPrefix(prefix: []const u8, supports: *const fn ([]const u8) bool) bool {
    if (std.mem.indexOfAny(u8, prefix, "[]()") != null) return false;
    var count: usize = 0;
    var words = std.mem.tokenizeAny(u8, prefix, " \t\r\n\x0c");
    while (words.next()) |word| {
        if (!supports(word)) return false;
        count += 1;
        if (count > 3) return false;
    }
    return count >= 2;
}

fn space(ch: u8) bool {
    return switch (ch) {
        ' ', '\t', '\r', '\n', '\x0c' => true,
        else => false,
    };
}

fn nameStart(ch: u8) bool {
    return std.ascii.isAlphabetic(ch) or ch == '_';
}

fn nameContinue(ch: u8) bool {
    return nameStart(ch) or std.ascii.isDigit(ch) or ch == '-';
}

fn singleClassPrefix(raw: []const u8) bool {
    if (raw.len < 2 or raw[0] != '.' or !nameStart(raw[1])) return false;
    for (raw[2..]) |ch| if (!nameContinue(ch)) return false;
    return true;
}

/// Author insertion under pinned Chromium accepts these exact vendor parts,
/// even some which are false under CSS.supports(selector(...)). They can
/// therefore only be omitted when their entire input host is proven absent.
fn exactInputPart(raw: []const u8) bool {
    const names = [_][]const u8{
        "-webkit-search-decoration",               "-webkit-date-and-time-value",
        "-webkit-datetime-edit",                   "-webkit-datetime-edit-fields-wrapper",
        "-webkit-datetime-edit-year-field",        "-webkit-datetime-edit-month-field",
        "-webkit-datetime-edit-day-field",         "-webkit-datetime-edit-hour-field",
        "-webkit-datetime-edit-minute-field",      "-webkit-datetime-edit-second-field",
        "-webkit-datetime-edit-millisecond-field", "-webkit-datetime-edit-meridiem-field",
        "-webkit-calendar-picker-indicator",       "-webkit-inner-spin-button",
        "-webkit-outer-spin-button",
    };
    for (names) |name| if (std.ascii.eqlIgnoreCase(raw, name)) return true;
    return false;
}

/// A terminal search UA part is attached to the positive originating
/// HTML input, never to an unrelated ancestor/descendant or a host's slot.
fn searchPart(raw: []const u8) bool {
    const names = [_][]const u8{
        "-webkit-search-cancel-button",
        "-webkit-search-decoration",
        "-webkit-search-results-button",
        "-webkit-search-results-decoration",
    };
    for (names) |name| if (std.ascii.eqlIgnoreCase(raw, name)) return true;
    return false;
}

fn scrollbarPart(raw: []const u8) bool {
    const names = [_][]const u8{ "-webkit-scrollbar", "-webkit-scrollbar-track", "-webkit-scrollbar-thumb" };
    for (names) |name| if (std.ascii.eqlIgnoreCase(raw, name)) return true;
    return false;
}

fn scrollbarState(raw: []const u8) bool {
    for ([_][]const u8{ "active", "hover", "focus", "focus-within" }) |name|
        if (std.ascii.eqlIgnoreCase(raw, name)) return true;
    return false;
}

const ScrollbarOwner = struct {
    class: []const u8,
    has_state: bool,
};

fn scrollbarOwner(raw: []const u8, part: []const u8) ?ScrollbarOwner {
    if (std.mem.indexOfScalar(u8, raw, ':')) |at| {
        if (!std.ascii.eqlIgnoreCase(part, "-webkit-scrollbar-thumb") or
            !singleClassPrefix(raw[0..at]) or !scrollbarState(raw[at + 1 ..])) return null;
        return .{ .class = raw[1..at], .has_state = true };
    }
    return if (singleClassPrefix(raw)) .{ .class = raw[1..], .has_state = false } else null;
}

fn searchClass(raw: []const u8) ?[]const u8 {
    const bare = if (std.ascii.startsWithIgnoreCase(raw, "input.")) raw["input".len..] else raw;
    return if (singleClassPrefix(bare)) bare[1..] else null;
}

fn fileControlPrefix(raw: []const u8) bool {
    const split = std.mem.indexOfScalar(u8, raw, ':') orelse return singleClassPrefix(raw);
    if (!singleClassPrefix(raw[0..split])) return false;
    var rest = raw[split..];
    var seen: u3 = 0;
    const qualifiers = [_][]const u8{ ":hover", ":not(:disabled)", ":not([readonly])" };
    while (rest.len != 0) {
        var consumed = false;
        for (qualifiers, 0..) |qualifier, i| {
            const bit = @as(u3, 1) << @as(u2, @intCast(i));
            if (seen & bit == 0 and std.ascii.startsWithIgnoreCase(rest, qualifier)) {
                seen |= bit;
                rest = rest[qualifier.len..];
                consumed = true;
                break;
            }
        }
        if (!consumed) return false;
    }
    return true;
}

fn rangeThumbPrefix(raw: []const u8) bool {
    const split = std.mem.indexOfScalar(u8, raw, ':') orelse return singleClassPrefix(raw);
    if (!singleClassPrefix(raw[0..split])) return false;
    const qualifier = raw[split..];
    return std.ascii.eqlIgnoreCase(qualifier, ":focus") or std.ascii.eqlIgnoreCase(qualifier, ":disabled");
}

// Bounded topology is used only on the same complete fixed first-frame
// element roster as the actual cascade. The grammar is intentionally not a
// second general selector parser. In particular an unknowable branch in an
// unforgiving list must keep the entire rule, not activate its siblings.
/// This proof never rewrites the selector or normalizes its specificity.
/// Every comma arm must fit the existing bounded compound-chain grammar.
/// A potentially matching checked subject counts as live, never as unchecked.
pub fn quietBoundedListAbsent(selector: []const u8, index: Index) bool {
    const matches = index.matchesQuietBoundedClasses orelse return false;
    if (selector.len == 0 or selector.len > max_bytes) return false;
    var arms = std.mem.splitScalar(u8, selector, ',');
    var count: usize = 0;
    while (arms.next()) |spelled| {
        if (count == 24) return false;
        count += 1;
        const arm = std.mem.trim(u8, spelled, " \t\r\n\x0c");
        const chain = BoundedChain.parse(arm) orelse return false;
        if (chain.count == 0) return false;
        var state_absent = false;
        for (chain.parts[0..chain.count]) |part| {
            state_absent = state_absent or switch (part.state) {
                .hover => index.programmatic_positive_terminal_hover_absent,
                .press => index.programmatic_positive_press_absent,
                .focus => index.programmatic_positive_focus_absent,
                .checked, .none => false,
            };
        }
        if (!state_absent and matches(index.ctx, chain)) return false;
    }
    return count != 0;
}

pub const BoundedChain = struct {
    pub const Relation = enum { root, child, adjacent };
    pub const State = enum { none, checked, focus, hover, press };
    pub const Part = struct {
        relation: Relation,
        classes: [4][]const u8 = undefined,
        class_count: usize = 0,
        state: State = .none,
    };
    parts: [4]Part = undefined,
    count: usize = 0,

    fn parse(source: []const u8) ?BoundedChain {
        var result: BoundedChain = .{};
        var relation: Relation = .root;
        var seen_child = false;
        var i: usize = 0;
        while (i < source.len) {
            if (result.count == result.parts.len) return null;
            var part: Part = .{ .relation = relation };
            while (i < source.len and source[i] == '.') {
                i += 1;
                const start = i;
                if (i == source.len or !nameStart(source[i])) return null;
                i += 1;
                while (i < source.len and nameContinue(source[i])) i += 1;
                if (part.class_count == part.classes.len) return null;
                part.classes[part.class_count] = source[start..i];
                part.class_count += 1;
            }
            if (part.class_count == 0) return null;
            if (i < source.len and source[i] == ':') {
                i += 1;
                const start = i;
                while (i < source.len and nameContinue(source[i])) i += 1;
                const raw = source[start..i];
                part.state = for ([_]State{ .checked, .focus, .hover, .press }, [_][]const u8{ "checked", "focus", "hover", "active" }) |value, name| {
                    if (std.ascii.eqlIgnoreCase(raw, name)) break value;
                } else return null;
            }
            result.parts[result.count] = part;
            result.count += 1;
            while (i < source.len and space(source[i])) i += 1;
            if (i == source.len) break;
            relation = switch (source[i]) {
                '>' => .child,
                '+' => .adjacent,
                else => return null,
            };
            seen_child = seen_child or relation == .child;
            i += 1;
            while (i < source.len and space(source[i])) i += 1;
            if (i == source.len) return null;
        }
        return if (seen_child) result else null;
    }
};

const Parser = struct {
    source: []const u8,
    index: Index,
    pos: usize = 0,
    type_anchors: bool = true,
    pointer_anchors: bool = false,
    focus_anchors: bool = false,
    subject_focus_positive: bool = false,
    subject_form_control: bool = false,
    subject_anchor: bool = false,
    subject_anchor_hover: bool = false,
    subject_anchor_press: bool = false,
    ancestor_hover: bool = false,
    ancestor_press: bool = false,
    subject_form_hover_positive: bool = false,
    subject_attribute_absent: bool = false,
    subject_search_type_end: ?usize = null,

    fn peek(self: *const Parser) u8 {
        return if (self.pos < self.source.len) self.source[self.pos] else 0;
    }

    fn skipSpace(self: *Parser) void {
        while (space(self.peek())) self.pos += 1;
    }

    fn ident(self: *Parser) ?[]const u8 {
        const start = self.pos;
        if (self.peek() == '-') {
            self.pos += 1;
            if (!(nameStart(self.peek()) or self.peek() == '-')) return null;
        } else if (!nameStart(self.peek())) return null;
        self.pos += 1;
        while (nameContinue(self.peek())) self.pos += 1;
        return self.source[start..self.pos];
    }

    fn anchorAbsent(self: *const Parser, kind: Kind, name: []const u8) bool {
        return !self.index.contains(self.index.ctx, kind, name);
    }

    /// Safely bound a bracket or parenthesis block, accounting for strings.
    /// Apparent anchors inside opaque arguments (including :is(), :not(),
    /// :has()) prove nothing.
    fn skipOpaque(self: *Parser) bool {
        var stack: [max_depth]u8 = undefined;
        var depth: usize = 0;
        var quote: u8 = 0;
        while (self.pos < self.source.len) {
            const ch = self.source[self.pos];
            self.pos += 1;
            if (quote != 0) {
                if (ch == quote) quote = 0 else if (ch == '\n' or ch == '\r' or ch == '\x0c') return false;
                continue;
            }
            switch (ch) {
                '\'', '"' => quote = ch,
                '[', '(' => {
                    if (depth == max_depth) return false;
                    stack[depth] = if (ch == '[') ']' else ')';
                    depth += 1;
                },
                ']', ')' => {
                    if (depth == 0 or stack[depth - 1] != ch) return false;
                    depth -= 1;
                    if (depth == 0) return true;
                },
                '{', '}', ';' => return false,
                else => {},
            }
        }
        return false;
    }

    /// The caller bounds the full brackets first, independently of the
    /// narrower grammar of a usable exact data-* anchor.
    fn exactAttributeAbsent(self: *const Parser, body: []const u8) bool {
        var entry: Parser = .{ .source = body, .index = self.index };
        entry.skipSpace();
        const name = entry.ident() orelse return false;
        const is_data = name.len > "data-".len and std.ascii.eqlIgnoreCase(name[0.."data-".len], "data-");
        const absent_aria_disabled = self.index.stock_html_aria_disabled_absent and std.ascii.eqlIgnoreCase(name, "aria-disabled");
        const absent_control_attr = self.index.stock_html_control_attrs.excludes(name);
        const rtl_witness = self.index.stock_html_rtl_attr_absent and std.ascii.eqlIgnoreCase(name, "dir");
        if (!is_data and !absent_aria_disabled and !absent_control_attr and !rtl_witness) return false;
        entry.skipSpace();
        if (entry.peek() != '=') return false;
        entry.pos += 1;
        entry.skipSpace();

        const first = entry.peek();
        const value = if (first == '\'' or first == '"') value: {
            entry.pos += 1;
            const start = entry.pos;
            // Control line breaks and escapes were excluded by the outer
            // scanner; a missing matching quote is still never a proof.
            while (entry.pos < body.len and entry.peek() != first) entry.pos += 1;
            if (entry.pos == body.len) return false;
            const value = body[start..entry.pos];
            entry.pos += 1;
            break :value value;
        } else entry.ident() orelse return false;
        entry.skipSpace();
        // Case flags and further operators/tokens are outside this lane.
        if (entry.pos != body.len) return false;
        if (absent_aria_disabled or absent_control_attr) return true;
        if (rtl_witness) return std.ascii.eqlIgnoreCase(value, "rtl");
        const contains = self.index.containsExactAttribute orelse return false;
        return !contains(self.index.ctx, name, value);
    }

    fn exactTypeSelector(self: *const Parser, body: []const u8, wanted: []const u8) bool {
        return self.plainExactAttribute(body, "type", wanted);
    }

    fn plainExactAttribute(self: *const Parser, body: []const u8, key: []const u8, wanted: []const u8) bool {
        var entry: Parser = .{ .source = body, .index = self.index };
        entry.skipSpace();
        const name = entry.ident() orelse return false;
        if (!std.ascii.eqlIgnoreCase(name, key)) return false;
        entry.skipSpace();
        if (entry.peek() != '=') return false;
        entry.pos += 1;
        entry.skipSpace();
        const q = entry.peek();
        if (q == '\'' or q == '"') entry.pos += 1;
        const value = entry.ident() orelse return false;
        if (!std.ascii.eqlIgnoreCase(value, wanted)) return false;
        if (q == '\'' or q == '"') {
            if (entry.peek() != q) return false;
            entry.pos += 1;
        }
        entry.skipSpace();
        return entry.pos == body.len;
    }

    /// Narrow positive :is()/:where() disjunction. Each arm must be the
    /// absent direction attribute itself or a universal descendant of it.
    /// Never remove a single arm (that would also change :is specificity).
    /// A live, invalid, negated or unknown arm keeps the original rule.
    fn allPositiveRtlAttributeArmsAbsent(self: *const Parser, raw: []const u8) bool {
        if (!self.index.stock_html_rtl_attr_absent) return false;
        var group: Parser = .{ .source = raw, .index = self.index };
        var arms: usize = 0;
        while (true) {
            group.skipSpace();
            if (group.peek() != '[' or arms == 16) return false;
            arms += 1;
            const begin = group.pos + 1;
            if (!group.skipOpaque() or !group.plainExactAttribute(raw[begin .. group.pos - 1], "dir", "rtl")) return false;
            const end = group.pos;
            group.skipSpace();
            if (group.peek() == '*' and group.pos != end) {
                group.pos += 1;
                group.skipSpace();
            }
            if (group.pos == raw.len) return true;
            if (group.peek() != ',') return false;
            group.pos += 1;
        }
    }

    fn plainAttributeAbsent(self: *const Parser, body: []const u8) bool {
        const contains = self.index.containsAttributeName orelse return false;
        var entry: Parser = .{ .source = body, .index = self.index };
        entry.skipSpace();
        const name = entry.ident() orelse return false;
        entry.skipSpace();
        // Only bare unnamespaced presence; no values, escapes, namespaces,
        // or operator ambiguity. Functional pseudos are never traversed.
        return entry.pos == body.len and !contains(self.index.ctx, name);
    }

    fn absentControlPresence(self: *const Parser, body: []const u8) bool {
        var entry: Parser = .{ .source = body, .index = self.index };
        entry.skipSpace();
        const name = entry.ident() orelse return false;
        entry.skipSpace();
        return entry.pos == body.len and self.index.stock_html_control_attrs.excludes(name);
    }

    fn compound(self: *Parser) ?bool {
        self.subject_focus_positive = false;
        self.subject_form_control = false;
        self.subject_anchor = false;
        self.subject_anchor_hover = false;
        self.subject_anchor_press = false;
        self.ancestor_hover = false;
        self.ancestor_press = false;
        self.subject_form_hover_positive = false;
        self.subject_attribute_absent = false;
        self.subject_search_type_end = null;
        const start = self.pos;
        var absent = false;
        if (self.peek() == '*') {
            self.pos += 1;
        } else if (nameStart(self.peek()) or self.peek() == '-') {
            const name = self.ident() orelse return null;
            self.subject_anchor = self.index.stock_archived_interaction_attachment and std.ascii.eqlIgnoreCase(name, "a");
            self.subject_form_control = std.ascii.eqlIgnoreCase(name, "input") or std.ascii.eqlIgnoreCase(name, "select") or std.ascii.eqlIgnoreCase(name, "textarea");
            absent = self.type_anchors and self.anchorAbsent(.tag, name);
        }
        while (true) {
            switch (self.peek()) {
                '.', '#' => {
                    const kind: Kind = if (self.peek() == '.') .class else .id;
                    self.pos += 1;
                    const name = self.ident() orelse return null;
                    absent = self.anchorAbsent(kind, name) or absent;
                },
                '[' => {
                    const body_start = self.pos + 1;
                    if (!self.skipOpaque()) return null;
                    const body = self.source[body_start .. self.pos - 1];
                    if (body_start == start + 1 and self.index.stock_html_type_search_absent and self.exactTypeSelector(body, "search")) {
                        // This lane only proves the complete standalone
                        // attribute branch, not a matching pseudo or chain.
                        const end = self.pos;
                        self.subject_search_type_end = end;
                        self.skipSpace();
                        if (self.peek() == 0 or self.peek() == ',') return true;
                        self.pos = end;
                    }
                    // Positive explicitly typed input. Type witness scans
                    // raw original HTML, including duplicate and entity-
                    // bearing attributes; default input.type cannot qualify.
                    if (self.index.stock_fixed_control_type_subjects and
                        std.ascii.eqlIgnoreCase(self.source[start .. body_start - 1], "input"))
                    {
                        absent = absent or
                            (self.index.stock_html_type_search_absent and self.exactTypeSelector(body, "search")) or
                            (self.index.stock_html_type_color_absent and self.exactTypeSelector(body, "color")) or
                            (self.index.stock_html_type_file_absent and self.exactTypeSelector(body, "file")) or
                            (self.index.stock_html_type_range_absent and self.exactTypeSelector(body, "range"));
                    }
                    absent = self.absentControlPresence(body) or self.exactAttributeAbsent(body) or absent;
                    self.subject_attribute_absent = self.plainAttributeAbsent(body) or self.subject_attribute_absent;
                },
                ':' => {
                    self.pos += 1;
                    const double_colon = self.peek() == ':';
                    if (double_colon) self.pos += 1;
                    const name_start = self.pos;
                    const name = self.ident() orelse return null;
                    if (std.ascii.eqlIgnoreCase(name, "before") or std.ascii.eqlIgnoreCase(name, "after")) {
                        // The originating element of these two known terminal
                        // pseudo-elements is still required to match this
                        // compound and its left-hand anchors. No other pseudo
                        // can borrow this proof (e.g. selector-bearing slotted).
                        // In the anchor subset these two terminal
                        // pseudo-elements still require their originating
                        // anchor's static interaction predicates.
                        if (!self.subject_anchor) self.subject_focus_positive = false;
                        self.subject_form_hover_positive = false;
                        self.subject_attribute_absent = false;
                        self.skipSpace();
                        return switch (self.peek()) {
                            0, ',' => absent,
                            else => null,
                        };
                    }
                    if (double_colon) {
                        // The placeholder is attached to this originating
                        // control. A terminal positive UI state independently
                        // proved absent cannot start matching at its part.
                        if (self.subject_form_control and std.ascii.eqlIgnoreCase(name, "placeholder") and
                            ((self.focus_anchors and self.subject_focus_positive) or
                                (self.pointer_anchors and self.subject_form_hover_positive)))
                        {
                            self.skipSpace();
                            return switch (self.peek()) {
                                0, ',' => absent,
                                else => null,
                            };
                        }
                        // This specific UA part requires the exact originating
                        // search-type host from the existing source proof.
                        // Position rules out another attached simple selector.
                        if (self.subject_search_type_end == name_start - 2 and
                            (std.ascii.eqlIgnoreCase(name, "-webkit-search-cancel-button") or
                                (self.index.stock_fixed_capture_terminal_ua_parts and
                                    std.ascii.eqlIgnoreCase(name, "-webkit-search-decoration"))))
                        {
                            self.skipSpace();
                            return switch (self.peek()) {
                                0, ',' => true,
                                else => null,
                            };
                        }
                        // These stock desktop controls only generate the part
                        // from a temporal owner. Accept an attached, single
                        // ASCII class only; all possible temporal hosts keep
                        // blocking rather than assuming the pseudo is inert.
                        const owner_prefix = self.source[start .. name_start - 2];
                        if (self.index.stock_fixed_capture_terminal_ua_parts and searchPart(name)) {
                            if (searchClass(owner_prefix)) |owner_class| {
                                self.skipSpace();
                                return switch (self.peek()) {
                                    0, ',' => self.anchorAbsent(.class, owner_class) or self.index.stock_html_type_search_absent,
                                    else => null,
                                };
                            }
                        }
                        // Each of these scrollbar pseudos requires this
                        // originating element's own scrollbar. A simple
                        // positive attached class stays required. Do not
                        // infer a present element lacks a scrollbar.
                        if (self.index.stock_fixed_capture_terminal_ua_parts and scrollbarPart(name)) {
                            if (scrollbarOwner(owner_prefix, name)) |owner| {
                                if (self.peek() == ':') {
                                    if (owner.has_state or !std.ascii.eqlIgnoreCase(name, "-webkit-scrollbar-thumb")) return null;
                                    self.pos += 1;
                                    const state = self.ident() orelse return null;
                                    if (!std.ascii.eqlIgnoreCase(state, "hover") and !std.ascii.eqlIgnoreCase(state, "active")) return null;
                                }
                                self.skipSpace();
                                return switch (self.peek()) {
                                    0, ',' => self.anchorAbsent(.class, owner.class),
                                    else => null,
                                };
                            }
                        }
                        if (self.type_anchors and self.index.stock_chromium_details_marker_hosts_absent and
                            std.ascii.eqlIgnoreCase(owner_prefix, "summary") and
                            std.ascii.eqlIgnoreCase(name, "-webkit-details-marker"))
                        {
                            // Exactly this terminal originating summary.
                            // A details opener also blocks eligibility, to
                            // keep any UA-generated disclosure control.
                            self.skipSpace();
                            return switch (self.peek()) {
                                0, ',' => true,
                                else => null,
                            };
                        }
                        if (self.index.stock_chromium_datetime_hosts_absent and
                            (std.ascii.eqlIgnoreCase(name, "-webkit-date-and-time-value") or std.ascii.eqlIgnoreCase(name, "-webkit-datetime-edit")) and
                            singleClassPrefix(owner_prefix))
                        {
                            self.skipSpace();
                            return switch (self.peek()) {
                                0, ',' => true,
                                else => null,
                            };
                        }
                        if (self.index.stock_html_type_file_absent and fileControlPrefix(owner_prefix) and
                            (std.ascii.eqlIgnoreCase(name, "-webkit-file-upload-button") or std.ascii.eqlIgnoreCase(name, "file-selector-button")))
                        {
                            self.skipSpace();
                            return switch (self.peek()) {
                                0, ',' => true,
                                else => null,
                            };
                        }
                        if (singleClassPrefix(owner_prefix) and
                            ((self.index.stock_html_type_color_absent and
                                (std.ascii.eqlIgnoreCase(name, "-webkit-color-swatch-wrapper") or std.ascii.eqlIgnoreCase(name, "-webkit-color-swatch"))) or
                                (self.index.stock_html_type_range_absent and std.ascii.eqlIgnoreCase(name, "-webkit-slider-runnable-track"))))
                        {
                            self.skipSpace();
                            return switch (self.peek()) {
                                0, ',' => true,
                                else => null,
                            };
                        }
                        if (self.index.stock_html_type_range_absent and std.ascii.eqlIgnoreCase(name, "-webkit-slider-thumb") and
                            rangeThumbPrefix(owner_prefix))
                        {
                            const active = ":active";
                            if (std.ascii.startsWithIgnoreCase(self.source[self.pos..], active)) self.pos += active.len;
                            self.skipSpace();
                            return switch (self.peek()) {
                                0, ',' => true,
                                else => null,
                            };
                        }
                        if (name_start == start + 2 and self.index.archive_input_hosts_absent and exactInputPart(name)) {
                            self.skipSpace();
                            return switch (self.peek()) {
                                0, ',' => true,
                                else => null,
                            };
                        }
                        if (name_start == start + 2 and
                            ((self.index.stock_chromium_datetime_hosts_absent and datetime_hosts.knownDatetimePart(name)) or
                                (self.index.stock_chromium_inner_spin_hosts_absent and
                                    (std.ascii.eqlIgnoreCase(name, "-webkit-inner-spin-button") or
                                        (self.index.stock_fixed_archive_spin_parts and std.ascii.eqlIgnoreCase(name, "-webkit-outer-spin-button")))) or
                                (self.index.stock_html_type_search_absent and std.ascii.eqlIgnoreCase(name, "-webkit-search-decoration")) or
                                (self.index.stock_html_type_color_absent and std.ascii.eqlIgnoreCase(name, "-webkit-color-swatch-wrapper")) or
                                (self.index.stock_html_type_file_absent and
                                    (std.ascii.eqlIgnoreCase(name, "-webkit-file-upload-button") or std.ascii.eqlIgnoreCase(name, "file-selector-button")))))
                        {
                            self.skipSpace();
                            return switch (self.peek()) {
                                0, ',' => true,
                                else => null,
                            };
                        }
                        // Chromium's calendar part is attached to the element
                        // that owns the control; it cannot match independently.
                        // No other vendor or selector-bearing pseudo borrows it.
                        if (!std.ascii.eqlIgnoreCase(name, "-webkit-calendar-picker-indicator") or !self.subject_attribute_absent)
                            return null;
                        self.skipSpace();
                        return switch (self.peek()) {
                            0, ',' => true,
                            else => null,
                        };
                    }
                    if (std.ascii.eqlIgnoreCase(name, "host") or std.ascii.eqlIgnoreCase(name, "host-context"))
                        return null;
                    if (self.peek() == '(') {
                        const inside = self.pos + 1;
                        if (!self.skipOpaque()) return null;
                        if (self.index.stock_archived_interaction_attachment and std.ascii.eqlIgnoreCase(name, "has"))
                            absent = absent or self.impossibleRelativeState(self.source[inside .. self.pos - 1]);
                        if (std.ascii.eqlIgnoreCase(name, "is") or std.ascii.eqlIgnoreCase(name, "where"))
                            absent = absent or self.allPositiveRtlAttributeArmsAbsent(self.source[inside .. self.pos - 1]);
                    } else if (std.ascii.eqlIgnoreCase(name, "focus") or std.ascii.eqlIgnoreCase(name, "focus-visible") or
                        ((self.subject_form_control or self.index.stock_archived_interaction_attachment) and std.ascii.eqlIgnoreCase(name, "focus-within")))
                    {
                        // Only a direct positive, non-functional test on
                        // the ultimate selector subject can use the proof.
                        self.subject_focus_positive = true;
                    } else if (std.ascii.eqlIgnoreCase(name, "hover")) {
                        self.subject_form_hover_positive = self.subject_form_control;
                        self.subject_anchor_hover = self.subject_anchor;
                        self.ancestor_hover = true;
                    } else if (std.ascii.eqlIgnoreCase(name, "active")) {
                        self.subject_anchor_press = self.subject_anchor;
                        self.ancestor_press = true;
                    } else if (self.index.stock_html_disabled_absent and std.ascii.eqlIgnoreCase(name, "disabled")) {
                        // Not functional or negated: matching this compound
                        // requires a genuinely disabled originating element.
                        absent = true;
                    }
                },
                else => break,
            }
        }
        return if (self.pos != start) absent else null;
    }

    /// A lone relative class/id/type compound with a final positive state
    /// cannot satisfy :has() when no entity can be in that state. No
    /// matching or absence is guessed from selector lists, nesting, or
    /// negation; these remain in the ordinary stylesheet admission path.
    fn impossibleRelativeState(self: *const Parser, raw: []const u8) bool {
        var candidate: Parser = .{ .source = raw, .index = self.index };
        candidate.skipSpace();
        if (candidate.peek() == '>') {
            candidate.pos += 1;
            candidate.skipSpace();
        }
        if (candidate.peek() == '.' or candidate.peek() == '#') candidate.pos += 1;
        _ = candidate.ident() orelse return false;
        if (candidate.peek() != ':') return false;
        candidate.pos += 1;
        const state = candidate.ident() orelse return false;
        candidate.skipSpace();
        if (candidate.pos != raw.len) return false;
        if (std.ascii.eqlIgnoreCase(state, "hover")) return self.pointer_anchors;
        if (std.ascii.eqlIgnoreCase(state, "active"))
            return self.pointer_anchors and self.focus_anchors and self.index.initial_press_absent;
        return self.focus_anchors and (std.ascii.eqlIgnoreCase(state, "focus") or
            std.ascii.eqlIgnoreCase(state, "focus-visible") or std.ascii.eqlIgnoreCase(state, "focus-within"));
    }

    /// The first pointer proof deliberately only accepts a single compound
    /// ending in a positive non-functional :hover, with no other pseudos.
    /// Appearances in :not(), :is(), :has(), an attribute string or a
    /// complex selector are never pointer witnesses.
    fn simplePositiveHover(self: *const Parser, raw: []const u8) bool {
        var selector = std.mem.trimEnd(u8, raw, " \t\r\n\x0c");
        if (self.index.stock_archived_interaction_attachment) {
            inline for (.{ "::before", "::after", ":before", ":after" }) |part| {
                if (std.ascii.endsWithIgnoreCase(selector, part))
                    selector = selector[0 .. selector.len - part.len];
            }
        }
        if (self.index.stock_archived_interaction_attachment and std.mem.endsWith(u8, selector, ")")) {
            // :is() restricted to one plain type selector is an additional
            // conjunct; the preceding positive hover remains necessary.
            // Never turn a nested selector into proof of its own states.
            const suffix = std.mem.lastIndexOf(u8, selector, ":is(") orelse return false;
            var atom: Parser = .{ .source = std.mem.trim(u8, selector[suffix + 4 .. selector.len - 1], " \t\r\n\x0c"), .index = self.index };
            _ = atom.ident() orelse return false;
            if (atom.pos != atom.source.len) return false;
            selector = selector[0..suffix];
        }
        const hover = ":hover";
        if (!std.ascii.endsWithIgnoreCase(selector, hover)) return false;
        var host = selector[0 .. selector.len - hover.len];
        if (self.index.stock_archived_interaction_attachment) {
            // Link matching is deliberately not inferred. Hover alone is
            // an independently false conjunct for the initial pointer.
            if (std.ascii.endsWithIgnoreCase(host, ":any-link"))
                host = host[0 .. host.len - ":any-link".len]
            else if (std.ascii.endsWithIgnoreCase(host, ":link"))
                host = host[0 .. host.len - ":link".len];
        }
        var prefix: Parser = .{ .source = host, .index = self.index };
        if (prefix.peek() == '*') {
            prefix.pos += 1;
        } else if (nameStart(prefix.peek()) or prefix.peek() == '-') {
            _ = prefix.ident() orelse return false;
        }
        while (prefix.pos < prefix.source.len) {
            switch (prefix.peek()) {
                '.', '#' => {
                    prefix.pos += 1;
                    _ = prefix.ident() orelse return false;
                },
                '[' => if (!prefix.skipOpaque()) return false,
                else => return false,
            }
        }
        return true;
    }

    /// Required positive interaction on the exact originating ordinary
    /// compound. Generated before/after still requires its owner. A link
    /// test is a conjunction only, with no inference about link history.
    fn idleAttachedState(self: *const Parser, raw: []const u8) bool {
        if (!self.index.stock_archived_interaction_attachment or !self.focus_anchors) return false;
        var host = std.mem.trimEnd(u8, raw, " \t\r\n\x0c");
        for ([_][]const u8{ "::before", "::after", ":before", ":after" }) |part| {
            if (std.ascii.endsWithIgnoreCase(host, part)) {
                host = host[0 .. host.len - part.len];
                break;
            }
        }
        const state = if (std.ascii.endsWithIgnoreCase(host, ":focus-visible"))
            ":focus-visible"
        else if (self.pointer_anchors and self.index.initial_press_absent and std.ascii.endsWithIgnoreCase(host, ":active"))
            ":active"
        else
            return false;
        host = host[0 .. host.len - state.len];
        if (std.ascii.endsWithIgnoreCase(host, ":any-link"))
            host = host[0 .. host.len - ":any-link".len]
        else if (std.ascii.endsWithIgnoreCase(host, ":link"))
            host = host[0 .. host.len - ":link".len];
        if (host.len == 0) return false;
        var prefix: Parser = .{ .source = host, .index = self.index };
        if (nameStart(prefix.peek()) or prefix.peek() == '-')
            _ = prefix.ident() orelse return false;
        while (prefix.pos < prefix.source.len) {
            switch (prefix.peek()) {
                '.', '#' => {
                    prefix.pos += 1;
                    _ = prefix.ident() orelse return false;
                },
                else => return false,
            }
        }
        return true;
    }

    fn branch(self: *Parser) ?bool {
        var compound_start = self.pos;
        var absent = self.compound() orelse return null;
        var single_compound = true;
        while (true) {
            const before_space = self.pos;
            self.skipSpace();
            switch (self.peek()) {
                0, ',' => return absent or self.subject_attribute_absent or
                    self.idleAttachedState(self.source[compound_start..self.pos]) or
                    (self.focus_anchors and self.subject_focus_positive) or
                    (self.pointer_anchors and self.focus_anchors and self.index.initial_press_absent and self.subject_anchor_press) or
                    (self.pointer_anchors and (self.subject_form_hover_positive or self.subject_anchor_hover or
                        ((single_compound or self.index.stock_archived_interaction_attachment) and
                            self.simplePositiveHover(self.source[compound_start..self.pos])))),
                '>', '+', '~' => {
                    self.pos += 1;
                    self.skipSpace();
                },
                // No whitespace and no explicit known combinator means the
                // remaining syntax is not part of our supported proof lane.
                else => if (self.pos == before_space) return null,
            }
            single_compound = false;
            // A required earlier compound cannot participate when its
            // positive interaction predicate is false. Do not carry these
            // facts out of nested/negated or unsupported selector syntax.
            if (self.index.stock_archived_interaction_attachment) {
                absent = absent or (self.focus_anchors and self.subject_focus_positive) or
                    (self.pointer_anchors and self.ancestor_hover) or
                    (self.pointer_anchors and self.focus_anchors and self.index.initial_press_absent and self.ancestor_press);
            }
            compound_start = self.pos;
            const part_absent = self.compound() orelse return null;
            absent = absent or part_absent;
        }
    }
};

const test_data = struct {
    fn contains(_: *const anyopaque, kind: Kind, name: []const u8) bool {
        const known: []const []const u8 = switch (kind) {
            .tag => &.{ "html", "body", "header", "a", "p" },
            .class => &.{ "sidebar", "nav-link", "active" },
            .id => &.{"sidebar"},
        };
        for (known) |candidate| if (std.ascii.eqlIgnoreCase(candidate, name)) return true;
        return false;
    }
    const empty: u8 = 0;
    const index: Index = .{ .ctx = &empty, .contains = contains };
};

test "only conjunctive positive anchors and every comma branch prove absence" {
    const index = test_data.index;
    for ([_][]const u8{
        ".carousel",                            "section",                "#missing",                                 "p.carousel:hover", "header > p.carousel",
        "header + p.carousel, .missing ~ body", ".carousel[title='a,b']", "header:not(.nav-link, .active) .carousel", "* .carousel",
    }) |selector| try std.testing.expect(definitelyAbsent(selector, index));

    for ([_][]const u8{
        "#sidebar",              "#SideBar",                "HEADER .SIDEBAR",       ".carousel, #sidebar", ":is(.carousel)",
        ":not(.carousel)",       "#sidebar:not(.carousel)", "header:has(.carousel)", "[class~=carousel]",   "p, .missing",
        "header > .sidebar + a",
    }) |selector| try std.testing.expect(!definitelyAbsent(selector, index));
}

test "ambiguous and unsupported boundary syntax fails open" {
    const index = test_data.index;
    for ([_][]const u8{
        "",                      ".carousel,",       ".carousel,,.missing", ".carousel >",                      ".carousel | p",
        ".carousel || a",        ".car\\6f usel",    ".carousel/*x*/p",     ".carousel:has(",                   ".carousel[title=\"unclosed]",
        ".carousel::slotted(p)", ":host(.carousel)", "svg|a.carousel",      ".carousel:host-context(.sidebar)", ".caf\xc3\xa9",
        ".carousel;.sidebar",
    }) |selector| try std.testing.expect(!definitelyAbsent(selector, index));
}

test "only exact unflagged data attributes use the optional proof index" {
    const attributes = struct {
        fn contains(_: *const anyopaque, name: []const u8, value: []const u8) bool {
            if (std.ascii.eqlIgnoreCase(name, "data-bs-theme")) return std.mem.eql(u8, value, "auto");
            if (std.ascii.eqlIgnoreCase(name, "data-empty")) return value.len == 0;
            if (std.ascii.eqlIgnoreCase(name, "data-label")) return std.mem.eql(u8, value, "a,[]");
            return false;
        }
    };
    var index = test_data.index;
    try std.testing.expect(!definitelyAbsent("[data-bs-theme=dark]", index));
    index.containsExactAttribute = attributes.contains;
    for ([_][]const u8{
        "[data-bs-theme=dark]",                        "[DATA-BS-THEME = \"dark\" ]", "html[data-bs-theme='dark']",
        "[data-bs-theme=Auto]",                        "[data-absent='']",            "[data-bs-theme=dark] .active",
        "[data-bs-theme=dark], [data-bs-theme=light]", "[data-label='missing,[]']",
    }) |selector| try std.testing.expect(definitelyAbsent(selector, index));
    for ([_][]const u8{
        ":root,[data-bs-theme=light]", "[data-bs-theme=auto]",             "[DATA-BS-THEME='auto']",
        "[data-empty='']",             "[data-label='a,[]']",              "[data-bs-theme='AUTO' i]",
        "[data-bs-theme='dark' s]",    "[data-bs-theme|=dark]",            "[data-bs-theme~=dark]",
        "[*|data-bs-theme=dark]",      "[data-bs-theme^=da]",              "[data-bs-theme]",
        "[class=absent]",              "[data-bs-theme=42]",               "[data-bs-theme='d\\61 rk']",
        ":not([data-bs-theme=dark])",  ":is([data-bs-theme=dark], :root)",
    }) |selector| try std.testing.expect(!definitelyAbsent(selector, index));
}

test "only known terminal tree-abiding pseudos retain an origin absence proof" {
    const index = test_data.index;
    for ([_][]const u8{
        ".never::before", "#missing:after", "header>.missing::AFTER", ".missing::before, .absent::after",
    }) |s| try std.testing.expect(definitelyAbsent(s, index));
    for ([_][]const u8{
        "::before",             ".active::after",          ".missing::before,p",   ".missing::before p", ".missing::before:hover",
        ".missing::slotted(p)", ".missing::before::after", ".missing::before(.a)",
    }) |s| try std.testing.expect(!definitelyAbsent(s, index));
}

test "static source type candidates deliberately overapproximate authored start tags" {
    const absent = TypeAnchors.fromStaticHtml("<!doctype html><DIV><p>Text only, not an open abbr type</p></DIV>");
    try std.testing.expect(!absent.couldContain("ABBR"));
    try std.testing.expect(!absent.couldContain("h1"));
    try std.testing.expect(absent.couldContain("div"));
    for ([_][]const u8{ "html", "head", "body", "p", "br", "tbody", "tr", "colgroup", "img", "widget" }) |name|
        try std.testing.expect(absent.couldContain(name));
    const candidate = TypeAnchors.fromStaticHtml("<!doctype html><!--<AbBrEviation--><b><i>adoption</b>still i</i>");
    try std.testing.expect(candidate.couldContain("abbr"));
    try std.testing.expect(candidate.couldContain("b"));
    try std.testing.expect(!candidate.couldContain("address"));
    try std.testing.expect(TypeAnchors.fromStaticHtml("<!doctype html>\x00").couldContain("abbr"));
    try std.testing.expect(TypeAnchors.fromStaticHtml("<!doctype html>\xff").couldContain("abbr"));
}

test "initial outside-pointer proof is positive-only and every selector branch must be impossible" {
    var initial = test_data.index;
    initial.initial_pointer_outside = true;
    for ([_][]const u8{ "a:hover", "a[title]:HOVER", ":hover", "a.nav-link:hover, p:hover" }) |selector| {
        try std.testing.expect(definitelyAbsent(selector, initial));
        try std.testing.expect(!definitelyAbsentWithoutPointer(selector, initial));
        try std.testing.expect(!definitelyAbsent(selector, test_data.index));
    }
    for ([_][]const u8{
        "a:not(:hover)", "a:is(:hover, .active)", "a:has(:hover)",
        "a:hover p",     "a > p:hover",           "a:hover,p",
        "a:focus:hover", "a:hover::before",       "a[title=':hover']",
        "a:hover()",     "a:hover:hover",         "a:hover/*x*/",
    }) |selector| try std.testing.expect(!definitelyAbsent(selector, initial));
}

test "hover list projection honors nested commas, missing branches and rejected prefix grammar" {
    const sub = struct {
        fn supports(raw: []const u8) bool {
            return std.mem.eql(u8, raw, "a:not([href]):not([class])") or std.mem.eql(u8, raw, "a[title=\"x,y\"]");
        }
    };
    var buffer: [512]u8 = undefined;
    const selector = "p[data-x='a,b'],a:not([href]):not([class]):hover,  p, a[title=\"x,y\"]:HOVER";
    const projected = projectPositiveHoverList(selector, &buffer, 16, sub.supports).?;
    try std.testing.expectEqual(@as(usize, 2), projected.removed);
    try std.testing.expectEqualStrings("p[data-x='a,b'],  p", buffer[0..projected.written]);
    for ([_][]const u8{
        "p,,a:not([href]):not([class]):hover",
        "a:not([href]):not([class]):hover,p,",
        "a:not([href]):not([class]) :hover,p",
        "a:not(:hover),p",
        "a:not([href], [class]):hover,p",
        "a[title=\"x,y\":hover,p",
        "p, a:not([href]):not([class])/*comment*/:hover",
    }) |invalid| try std.testing.expectEqual(null, projectPositiveHoverList(invalid, &buffer, 16, sub.supports));
    try std.testing.expectEqual(null, projectPositiveHoverList(selector, &buffer, 3, sub.supports));
}

test "static button input and select absence is never inferred from a present opener" {
    const empty = TypeAnchors.fromStaticHtml("<!doctype html><body><p>Hi</p></body>");
    try std.testing.expect(!empty.couldContain("button"));
    try std.testing.expect(!empty.couldContain("input"));
    try std.testing.expect(!empty.couldContain("select"));
    const present = TypeAnchors.fromStaticHtml("<!doctype html><BUTTON></BUTTON><select></select><isindex>");
    try std.testing.expect(present.couldContain("button") and present.couldContain("select") and present.couldContain("input"));
    try std.testing.expect(TypeAnchors.fromStaticHtml("<script>const s = '<button';</script>").couldContain("button"));
    try std.testing.expect(TypeAnchors.fromStaticHtml("<p>Hi\x00</p>").couldContain("input"));
}

test "static HTML attribute spelling permits only a necessary byte-ending witness" {
    const source = "<!doctype html><p id='list' title='list]'></p><p id=x>";
    try std.testing.expect(!staticHtmlMayContainAttribute(source, "list"));
    for ([_][]const u8{
        "<input LIST=abc>",  "<input list />", "<input list>",  "<input list\t>",
        "<p x='x'list='q'>", "<svg a:list=x>", "<!-- list -->", "<input list",
    }) |html| try std.testing.expect(staticHtmlMayContainAttribute(html, "list"));
    try std.testing.expect(!staticHtmlMayContainAttribute("<p l&#105;st=x>", "list"));
}

test "immutable bare attributes are only positive subject anchors" {
    const present = struct {
        fn contains(_: *const anyopaque, name: []const u8) bool {
            return std.ascii.eqlIgnoreCase(name, "title");
        }
    };
    var index = test_data.index;
    index.containsAttributeName = present.contains;
    for ([_][]const u8{
        "[list]",                                                     "p[ LIST ]",                                          "header > p[list]",
        "[list]:not([type=date])::-webkit-calendar-picker-indicator", "[list], [other]::-webkit-calendar-picker-indicator",
    }) |selector| {
        try std.testing.expect(definitelyAbsent(selector, index));
        try std.testing.expect(!definitelyAbsentWithoutAttributeName(selector, index));
    }
    for ([_][]const u8{
        "[title]",            "[list],p",                                        ":not([list])",                                ":is([list],p)",                               "p:has([list])", "[list] p",
        "[|list]",            "[*|list]",                                        "[svg|list]",                                  "[l\\69 st]",                                  "[list=x]",      "[list^=x]",
        "[list]::slotted(p)", "[list]::-webkit-calendar-picker-indicator:hover", "[list]::-webkit-calendar-picker-indicator()", "[list]::-webkit-calendar-picker-indicator p",
    }) |selector| try std.testing.expect(!definitelyAbsent(selector, index));
}

test "authored textarea fieldset and legend anchors require their own source openers" {
    for ([_][]const u8{ "textarea", "fieldset", "legend" }) |tag| {
        const absent = TypeAnchors.fromStaticHtml("<!doctype html><form><p>labels are just text</p><input></form>");
        try std.testing.expect(!absent.couldContain(tag));
        var bytes: [256]u8 = undefined;
        const upper = try std.ascii.allocUpperString(std.testing.allocator, tag);
        defer std.testing.allocator.free(upper);
        for ([_][]const u8{
            "<!doctype html><{s}>", "<template><{s}></template>",
            "<!--<{s}--><p>inert",  "<script>'<{s}'</script>",
        }) |pattern| {
            // All spelling matches prevent a proof, even if deliberately
            // overapproximating hidden/opaque text and longer tag names.
            var out: std.Io.Writer = .fixed(&bytes);
            const where = std.mem.indexOf(u8, pattern, "{s}").?;
            try out.writeAll(pattern[0..where]);
            try out.writeAll(upper);
            try out.writeAll(pattern[where + 3 ..]);
            try std.testing.expect(TypeAnchors.fromStaticHtml(out.buffered()).couldContain(tag));
        }
        try std.testing.expect(TypeAnchors.fromStaticHtml("<!doctype html>\x00").couldContain(tag));
    }
}

test "only closed terminal stock Chromium datetime parts borrow a host absence proof" {
    var index = test_data.index;
    index.stock_chromium_datetime_hosts_absent = true;
    for ([_][]const u8{
        "::-webkit-datetime-edit-day-field",      "::-webkit-datetime-edit-hour-field, ::-webkit-datetime-edit-text",
        "::-WEBKIT-DATETIME-EDIT-FIELDS-WRAPPER", "::-webkit-datetime-edit-day-field,.not-in-doc",
    }) |value| {
        try std.testing.expect(definitelyAbsent(value, index));
        try std.testing.expect(!definitelyAbsentWithoutDatetimeHosts(value, index));
    }
    for ([_][]const u8{
        "::-webkit-datetime-edit-week-field",      "::-webkit-datetime-edit-day-field,p",
        "::-webkit-datetime-edit-day-field:hover", "::-webkit-datetime-edit-day-field()",
        "::-webkit-datetime-edit-day-field p",     "p::-webkit-datetime-edit-day-field",
        "::-webkit-datetime-edit-\\64 ay-field",   ":not(::-webkit-datetime-edit-day-field)",
    }) |value| try std.testing.expect(!definitelyAbsent(value, index));
}

test "summary and progress DOM elements require authored opener bytes" {
    const missing = TypeAnchors.fromStaticHtmlWithExplicitControls("<!doctype html><details>Anonymous UA label</details>", true);
    try std.testing.expect(!missing.couldContain("summary"));
    try std.testing.expect(!missing.couldContain("progress"));
    const present = TypeAnchors.fromStaticHtmlWithExplicitControls("<!doctype html><details><SUMMARY>Explicit</summary></details><!-- <progress> -->", true);
    try std.testing.expect(present.couldContain("summary"));
    try std.testing.expect(present.couldContain("progress")); // overapproximate uncertain source, never remove
    try std.testing.expect(TypeAnchors.fromStaticHtmlWithExplicitControls("<!doctype html>\x00", true).couldContain("summary"));
    try std.testing.expect(TypeAnchors.fromStaticHtml("<!doctype html>").couldContain("summary"));
    try std.testing.expect(TypeAnchors.fromStaticHtml("<!doctype html>").couldContain("progress"));
}

test "two class-attached temporal parts use only the fixed no-host proof" {
    var index = test_data.index;
    for ([_][]const u8{ ".control::-webkit-date-and-time-value", ".control::-webkit-datetime-edit" }) |selector| {
        try std.testing.expect(!definitelyAbsent(selector, index));
        index.stock_chromium_datetime_hosts_absent = true;
        try std.testing.expect(definitelyAbsent(selector, index));
        try std.testing.expect(!definitelyAbsentWithoutDatetimeHosts(selector, index));
        index.stock_chromium_datetime_hosts_absent = false;
    }
    index.stock_chromium_datetime_hosts_absent = true;
    for ([_][]const u8{
        "input.control::-webkit-datetime-edit",
        ".control:hover::-webkit-datetime-edit",
        ".control::-webkit-datetime-edit:hover",
        ".a.b::-webkit-date-and-time-value",
        ".control::-webkit-datetime-edit,p",
    }) |selector| try std.testing.expect(!definitelyAbsent(selector, index));
}

test "class-qualified file part remains eligible when any upload control is possible" {
    var index = test_data.index;
    for ([_][]const u8{
        ".control::-webkit-file-upload-button",
        ".control::file-selector-button",
        ".control:hover:not(:disabled):not([readonly])::file-selector-button",
    }) |selector| {
        try std.testing.expect(!definitelyAbsent(selector, index));
        index.stock_html_type_file_absent = true;
        try std.testing.expect(definitelyAbsent(selector, index));
        index.stock_html_type_file_absent = false;
    }
    index.stock_html_type_file_absent = true;
    for ([_][]const u8{
        ".control:focus::file-selector-button",
        ".control:not(.upload)::file-selector-button",
        ".control::file-selector-button:hover",
        ".control::file-selector-button,p",
    }) |selector| try std.testing.expect(!definitelyAbsent(selector, index));
}

test "bounded chained states need a complete topology owner and positive state predicates" {
    const witness = struct {
        fn match(_: *const anyopaque, chain: BoundedChain) bool {
            return chain.count != 2 or chain.parts[1].class_count != 2 or
                !std.mem.eql(u8, chain.parts[1].classes[1], "missing-in-parent");
        }
    };
    // Use an overapproximate membership index to force structural evaluation.
    const membership = struct {
        fn has(_: *const anyopaque, _: Kind, _: []const u8) bool {
            return true;
        }
    };
    const owner: Index = .{
        .ctx = &test_data.empty,
        .contains = membership.has,
        .matchesBoundedChain = witness.match,
        .initial_pointer_outside = true,
        .initial_press_absent = true,
        .initial_focus_absent = true,
    };
    const grouped = ".parent>.tile.missing-in-parent,.parent > .check:focus + .tile,.parent>.tile:hover,.parent>.tile:active";
    try std.testing.expect(definitelyAbsent(grouped, owner));
    try std.testing.expect(!definitelyAbsentWithoutPointer(grouped, owner));
    try std.testing.expect(!definitelyAbsentWithoutPress(grouped, owner));
    try std.testing.expect(!definitelyAbsentWithoutFocus(grouped, owner));
    for ([_][]const u8{
        ".parent>.tile.active",
        ".parent>.tile:not(:active)",
        ".parent>.tile:hover:unknown",
        ".parent>.check:checked+.tile",
        ".parent>.tile:active,,",
        ".parent>.tile:active .tile",
    }) |selector| try std.testing.expect(!definitelyAbsent(selector, owner));
    var incomplete = owner;
    incomplete.matchesBoundedChain = null;
    try std.testing.expect(!definitelyAbsent(grouped, incomplete));
}

test "fixed static quotations use conservative source-prefix presence only" {
    const checker = TypeAnchors.fromScopedStaticHtml;
    try std.testing.expect(!checker("<!doctype html><p>Quoted text &lt;q&gt;</p>", false, true).couldContain("q"));
    try std.testing.expect(checker("<!doctype html><p>Quoted text</p>", false, false).couldContain("q"));
    for ([_][]const u8{
        "<!doctype html><Q>Quotation</Q>",
        "<!doctype html><!-- <q> -->",
        "<!doctype html><script>var literal = '<q';</script>",
        "<!doctype html><query-card></query-card>",
        "<!doctype html><p>\x00",
    }) |candidate| try std.testing.expect(checker(candidate, false, true).couldContain("q"));
}

test "fixed capture table presence never infers absence of implied table descendants" {
    const checker = TypeAnchors.fromScopedStaticHtml;
    try std.testing.expect(!checker("<!doctype html><tr><td>Stray cell</td></tr>", false, true).couldContain("table"));
    try std.testing.expect(checker("<!doctype html><p>No table</p>", false, false).couldContain("table"));
    try std.testing.expect(checker("<!doctype html><TaBlE><tr><td>Table cell</td></tr></TaBlE>", false, true).couldContain("table"));
    try std.testing.expect(checker("<!doctype html><!-- <table> -->", false, true).couldContain("table"));
    try std.testing.expect(checker("<!doctype html><p>No tbody</p>", false, true).couldContain("tbody"));
    try std.testing.expect(checker("<!doctype html><p>No colgroup</p>", false, true).couldContain("colgroup"));
}

test "only positive disabled HTML selectors borrow lexical absence" {
    const Never = struct {
        fn contains(_: *const anyopaque, _: Kind, _: []const u8) bool {
            return true;
        }
    };
    var backing: u8 = 0;
    const no_state: Index = .{
        .ctx = &backing,
        .contains = Never.contains,
        .stock_html_disabled_absent = true,
        .stock_html_aria_disabled_absent = true,
    };
    try std.testing.expect(definitelyAbsent("input[type=email]:disabled,input[type=email][aria-disabled=true],textarea:disabled", no_state));
    try std.testing.expect(definitelyAbsent("fieldset:disabled > input, button[ARIA-DISABLED='true']", no_state));
    try std.testing.expect(definitelyAbsent("input:disabled:focus, [aria-disabled=true]:focus", no_state));
    for ([_][]const u8{
        "input:not(:disabled)",  ":is(:disabled,input)",                    "input:enabled",
        "input:disabled,button", "input::disabled",                         ":disabled(input)",
        "[aria-disabled~=true]", "input:is([aria-disabled=true],:enabled)",
    }) |selector| try std.testing.expect(!definitelyAbsent(selector, no_state));
    var state = no_state;
    state.stock_html_disabled_absent = false;
    try std.testing.expect(!definitelyAbsent("input[aria-disabled=true],input:disabled", state));
    state.stock_html_aria_disabled_absent = false;
    try std.testing.expect(!definitelyAbsent("input[aria-disabled=true]", state));
    for ([_][]const u8{ "<fieldset disabled><legend><input></legend><input></fieldset>", "<input DISABLED >", "<optgroup disabled>", "<!-- disabled -->" }) |source|
        try std.testing.expect(staticHtmlMayContainAttribute(source, "disabled"));
    try std.testing.expect(staticHtmlMayContainAttribute("<input ArIa-DiSaBlEd=&#116;rue>", "aria-disabled"));
    try std.testing.expect(!staticHtmlMayContainAttribute("<input data-unrelated='x' required>", "disabled"));
}

test "fixed HTML control attribute name absence retains real controls" {
    const Possible = struct {
        fn contains(_: *const anyopaque, _: Kind, _: []const u8) bool {
            return true;
        }
    };
    var context: u8 = 0;
    const empty: Index = .{ .ctx = &context, .contains = Possible.contains };
    var proof = empty;
    proof.stock_html_control_attrs = ControlAttributes.fromValidatedHtml("<input type=email><textarea></textarea>");
    for ([_][]const u8{ "input[size],textarea[cols]", "input[size='2']", "input[SiZe=two]", "select[multiple]" }) |selector| {
        try std.testing.expect(!definitelyAbsent(selector, empty));
        try std.testing.expect(definitelyAbsent(selector, proof));
    }
    for ([_][]const u8{ "input:not([size])", "input[type=email]", "input[size i]", "input[size='2' i]", "input[*|size]", "input[hidden]" }) |selector|
        try std.testing.expect(!definitelyAbsent(selector, proof));
    proof.stock_html_control_attrs = ControlAttributes.fromValidatedHtml("<input SiZe='&#50;'><textarea cols=4></textarea><!-- multiple -->");
    try std.testing.expect(!definitelyAbsent("input[size='2']", proof));
    try std.testing.expect(!definitelyAbsent("textarea[cols]", proof));
    try std.testing.expect(!definitelyAbsent("select[multiple]", proof));
}

test "absent explicit input type composes without inferring another live branch" {
    const Possible = struct {
        fn contains(_: *const anyopaque, _: Kind, _: []const u8) bool {
            return true;
        }
    };
    var ctx: u8 = 0;
    var proof: Index = .{
        .ctx = &ctx,
        .contains = Possible.contains,
        .stock_fixed_control_type_subjects = true,
        .stock_html_type_search_absent = true,
        .stock_html_type_color_absent = true,
        .stock_html_type_file_absent = true,
    };
    for ([_][]const u8{
        "input[type=search]",                 "input[type=search]:hover",                           "[dir=rtl] input[TYPE='SEARCH']",
        "input[type=color],input[type=file]", "input[type=color]:focus, input[type=file]:disabled",
    }) |selector| try std.testing.expect(definitelyAbsent(selector, proof));
    for ([_][]const u8{
        "input[type=search],input[type=email]", "input[type=range]",   "input:is([type=search],button)",
        "input[TYPE=search s]",                 "input[TYPE~=search]", "select[type=search]",
        ".x[type=search]",
    }) |selector| try std.testing.expect(!definitelyAbsent(selector, proof));
    proof.stock_html_type_search_absent = false;
    try std.testing.expect(!definitelyAbsent("input[type=search]", proof));
    proof.stock_fixed_control_type_subjects = false;
    try std.testing.expect(!definitelyAbsent("input[type=color]", proof));
}

test "closed archived HTML can prove explicit option and optgroup anchors absent" {
    const scoped = TypeAnchors.fromScopedStaticHtml("<!doctype html><select></select>", true, true);
    try std.testing.expect(scoped.couldContain("select"));
    try std.testing.expect(!scoped.couldContain("option"));
    try std.testing.expect(!scoped.couldContain("optgroup"));
    const possible = TypeAnchors.fromScopedStaticHtml("<select><OpTgRoUp><OpTiOn></select>", true, true);
    try std.testing.expect(possible.couldContain("option"));
    try std.testing.expect(possible.couldContain("optgroup"));
    const unknown = TypeAnchors.fromStaticHtml("<!doctype html><select></select>");
    try std.testing.expect(unknown.couldContain("option"));
    try std.testing.expect(unknown.couldContain("optgroup"));
    const lexical = TypeAnchors.fromScopedStaticHtml("<!-- <option --> <script>const marker='<optgroup';</script>", true, true);
    try std.testing.expect(lexical.couldContain("option"));
    try std.testing.expect(lexical.couldContain("optgroup"));
}

test "known vendor parts still require complete input-host absence" {
    var index = test_data.index;
    for ([_][]const u8{ "::-webkit-search-decoration", "::-webkit-datetime-edit", "::-webkit-datetime-edit-meridiem-field", "::-webkit-calendar-picker-indicator", "::-webkit-outer-spin-button" }) |selector| {
        try std.testing.expect(!definitelyAbsent(selector, index));
        index.archive_input_hosts_absent = true;
        try std.testing.expect(definitelyAbsent(selector, index));
        index.archive_input_hosts_absent = false;
    }
    index.archive_input_hosts_absent = true;
    for ([_][]const u8{ "::-webkit-calendar-picker-indicator,p", "::-webkit-search-decoration-active", "::-webkit-datetime-edit:hover", "::-webkit-outer-spin-button()" }) |selector|
        try std.testing.expect(!definitelyAbsent(selector, index));
}

test "fresh terminal form focus and hover, including their placeholder origins" {
    const Oracle = struct {
        fn present(_: *const anyopaque, _: Kind, _: []const u8) bool {
            return true;
        }
    };
    const cookie: u8 = 0;
    var index: Index = .{ .ctx = &cookie, .contains = Oracle.present, .initial_focus_absent = true, .initial_pointer_outside = true };
    const group = ".outer .inner input[type=email]:focus-within,.outer .inner select:focus,.outer .inner input[type=email]:hover";
    const placeholder = ".outer textarea:focus-visible::placeholder,.outer input[type=email]:hover::placeholder";
    try std.testing.expect(definitelyAbsent(group, index));
    try std.testing.expect(definitelyAbsent(placeholder, index));
    try std.testing.expect(!definitelyAbsentWithoutFocus(group, index));
    try std.testing.expect(!definitelyAbsentWithoutPointer(group, index));
    for ([_][]const u8{
        ".outer input:not(:focus-within)::placeholder",
        ".outer input:not(:hover)::placeholder",
        ".outer input::placeholder:hover",
        ".outer input:focus-within::first-line",
        ".outer input:focus-within + select",
        ".outer input:focus-within,.outer select",
    }) |branch| try std.testing.expect(!definitelyAbsent(branch, index));
    index.initial_focus_absent = false;
    try std.testing.expect(!definitelyAbsent(".outer input:focus-within::placeholder", index));
    index.initial_pointer_outside = false;
    try std.testing.expect(!definitelyAbsent(".outer input:hover::placeholder", index));
}

test "terminal anchor interaction exclusion never guesses history or negation" {
    const Oracle = struct {
        fn present(_: *const anyopaque, _: Kind, _: []const u8) bool {
            return true;
        }
    };
    const token: u8 = 0;
    var state: Index = .{ .ctx = &token, .contains = Oracle.present, .initial_pointer_outside = true, .initial_focus_absent = true, .initial_press_absent = true, .stock_archived_interaction_attachment = true };
    for ([_][]const u8{
        ".footer a:link:hover,.footer a:visited:hover",
        ".footer a:link:hover::after,.footer a:visited:hover:before",
        ".footer a:link:focus-visible::after",
        ".footer a:link:active::before",
    }) |sel| try std.testing.expect(definitelyAbsent(sel, state));
    for ([_][]const u8{
        ".footer a:visited",                        ".footer a:not(:hover)::after",
        ".footer a:visited:hover::after,.footer a", ".footer a:focus-visible::part(thumb)",
    }) |sel| try std.testing.expect(!definitelyAbsent(sel, state));
    state.initial_focus_absent = false;
    try std.testing.expect(!definitelyAbsent(".footer a:link:active::before", state));
    state.initial_pointer_outside = false;
    try std.testing.expect(!definitelyAbsent(".footer a:visited:hover::after", state));
}

test "fixed archived positive ancestor state is necessary for a descendant selector" {
    const Oracle = struct {
        fn present(_: *const anyopaque, _: Kind, _: []const u8) bool {
            return true;
        }
    };
    const token: u8 = 0;
    var idx: Index = .{ .ctx = &token, .contains = Oracle.present, .initial_focus_absent = true, .initial_pointer_outside = true, .initial_press_absent = true, .stock_archived_interaction_attachment = true };
    const footer = ".nav:focus-visible .icon path,.nav:active .icon path,.nav:hover .icon path";
    try std.testing.expect(definitelyAbsent(footer, idx));
    try std.testing.expect(!definitelyAbsentWithoutPointer(footer, idx));
    try std.testing.expect(!definitelyAbsentWithoutFocus(footer, idx));
    try std.testing.expect(!definitelyAbsentWithoutPress(footer, idx));
    try std.testing.expect(!definitelyAbsent(".nav:not(:hover) .icon path", idx));
    try std.testing.expect(!definitelyAbsent(".nav:has(:hover) .icon path", idx));
    try std.testing.expect(!definitelyAbsent(".nav:hover .icon path,.nav .icon path", idx));
    idx.stock_archived_interaction_attachment = false;
    try std.testing.expect(!definitelyAbsent(footer, idx));
}

test "bounded relative positive state excludes only unambiguous captured has branches" {
    const Oracle = struct {
        fn present(_: *const anyopaque, _: Kind, _: []const u8) bool {
            return true;
        }
    };
    const token: u8 = 0;
    var idx: Index = .{ .ctx = &token, .contains = Oracle.present, .initial_focus_absent = true, .initial_pointer_outside = true, .initial_press_absent = true, .stock_archived_interaction_attachment = true };
    const group = ".menu:has(.choice:focus)::before,.menu:has(.choice:focus-within):before,.menu:has(> .choice:hover)::before";
    try std.testing.expect(definitelyAbsent(group, idx));
    try std.testing.expect(!definitelyAbsentWithoutFocus(group, idx));
    try std.testing.expect(!definitelyAbsentWithoutPointer(group, idx));
    for ([_][]const u8{
        ".menu:has(.choice:hover,.other)::before", ".menu:not(:has(.choice:hover))::before",
        ".menu:has(.choice:not(:hover))::before",  ".menu:has(.choice:hover .child)::before",
    }) |sel| try std.testing.expect(!definitelyAbsent(sel, idx));
    idx.stock_archived_interaction_attachment = false;
    try std.testing.expect(!definitelyAbsent(group, idx));
}

test "class-only captured focus-within requires the genuine independent focus proof" {
    const Oracle = struct {
        fn present(_: *const anyopaque, _: Kind, _: []const u8) bool {
            return true;
        }
    };
    const token: u8 = 0;
    var idx: Index = .{ .ctx = &token, .contains = Oracle.present, .initial_focus_absent = true, .stock_archived_interaction_attachment = true };
    try std.testing.expect(definitelyAbsent(".lang .choice:focus-within,.lang .choice:focus-visible", idx));
    try std.testing.expect(definitelyAbsent(".lang .choice:focus-within .marker", idx));
    try std.testing.expect(!definitelyAbsentWithoutFocus(".lang .choice:focus-within", idx));
    try std.testing.expect(!definitelyAbsent(".lang .choice:not(:focus-within)", idx));
    try std.testing.expect(!definitelyAbsent(".lang .choice:focus-within,.lang .choice", idx));
    idx.stock_archived_interaction_attachment = false;
    try std.testing.expect(!definitelyAbsent(".lang .choice:focus-within", idx));
}

test "archived terminal hover proof excludes only an independently positive compound" {
    const token: u8 = 0;
    var idx: Index = .{ .ctx = &token, .contains = test_data.contains, .initial_pointer_outside = true, .stock_archived_interaction_attachment = true };
    try std.testing.expect(definitelyAbsent("[dir=rtl] body p:hover", idx));
    try std.testing.expect(!definitelyAbsentWithoutPointer("[dir=rtl] body p:hover", idx));
    try std.testing.expect(!definitelyAbsent("[dir=rtl] body p:not(:hover)", idx));
    try std.testing.expect(!definitelyAbsent("[dir=rtl] body p:hover,[dir=rtl] body p", idx));
    try std.testing.expect(!definitelyAbsent("[dir=rtl] body p:hover::first-letter", idx));
    idx.stock_archived_interaction_attachment = false;
    try std.testing.expect(!definitelyAbsent("[dir=rtl] body p:hover", idx));
}

test "single-type is suffix keeps the archived positive hover conjunct" {
    const token: u8 = 0;
    var idx: Index = .{ .ctx = &token, .contains = test_data.contains, .initial_pointer_outside = true, .stock_archived_interaction_attachment = true };
    try std.testing.expect(definitelyAbsent("body p:hover:is(a)", idx));
    try std.testing.expect(!definitelyAbsentWithoutPointer("body p:hover:is(a)", idx));
    try std.testing.expect(!definitelyAbsent("body p:is(:hover)", idx));
    try std.testing.expect(!definitelyAbsent("body p:hover:is(a,body)", idx));
    try std.testing.expect(!definitelyAbsent("body p:hover:not(a)", idx));
    try std.testing.expect(!definitelyAbsent("body p:hover:is(a), body p", idx));
    idx.stock_archived_interaction_attachment = false;
    try std.testing.expect(!definitelyAbsent("body p:hover:is(a)", idx));
}

test "captured before and after remain attached to their hover origin" {
    const token: u8 = 0;
    var idx: Index = .{ .ctx = &token, .contains = test_data.contains, .initial_pointer_outside = true, .stock_archived_interaction_attachment = true };
    try std.testing.expect(definitelyAbsent("body p:hover:after, body p:hover::before", idx));
    try std.testing.expect(!definitelyAbsentWithoutPointer("body p:hover:after", idx));
    try std.testing.expect(!definitelyAbsent("body p:not(:hover):after", idx));
    try std.testing.expect(!definitelyAbsent("body p:hover::marker", idx));
    try std.testing.expect(!definitelyAbsent("body p:hover:after + p", idx));
    idx.stock_archived_interaction_attachment = false;
    try std.testing.expect(!definitelyAbsent("body p:hover:after", idx));
}

test "exact RTL direction attribute uses immutable spelling and HTML case folding" {
    const token: u8 = 0;
    var idx: Index = .{ .ctx = &token, .contains = test_data.contains };
    try std.testing.expect(staticHtmlRtlAttributeAbsent("<html DIR='LtR'><body><p dir=auto></p>"));
    for ([_][]const u8{ "<p Dir=RtL>", "<p dir='&#114;tl'>", "<i dir=ltr dir=rtl>", "<p dir>", "<p dir='unclosed>", "<svg><g dir='rtl'/>" }) |html|
        try std.testing.expect(!staticHtmlRtlAttributeAbsent(html));
    try std.testing.expect(!definitelyAbsent("[dir=rtl] body p", idx));
    idx.stock_html_rtl_attr_absent = true;
    try std.testing.expect(definitelyAbsent("[dir='RtL'] body p", idx));
    try std.testing.expect(!definitelyAbsent("[dir=ltr] body p", idx));
    try std.testing.expect(!definitelyAbsent("[dir=rtl i] body p", idx));
    try std.testing.expect(!definitelyAbsent("body p:dir(rtl)", idx));
    try std.testing.expect(!definitelyAbsent("body p:not([dir=rtl])", idx));
    try std.testing.expect(!definitelyAbsent("[dir=rtl] body p,body p", idx));
}

test "bounded terminal WebKit parts require authentic positive hosts" {
    const Witness = struct {
        fn contains(ctx: *const anyopaque, kind: Kind, name: []const u8) bool {
            const live: *const bool = @ptrCast(@alignCast(ctx));
            return kind != .class or !std.mem.eql(u8, name, "candidate") or live.*;
        }
    };
    var live = false;
    var index: Index = .{ .ctx = &live, .contains = Witness.contains, .stock_fixed_capture_terminal_ua_parts = true };
    const group = ".candidate::-webkit-search-cancel-button, input.candidate::-webkit-search-decoration, .candidate::-webkit-search-results-button,.candidate::-webkit-search-results-decoration";
    const scroll = ".candidate::-webkit-scrollbar,.candidate::-webkit-scrollbar-track,.candidate::-webkit-scrollbar-thumb";
    try std.testing.expect(definitelyAbsent(group, index));
    try std.testing.expect(definitelyAbsent(scroll, index));
    for ([_][]const u8{
        ".candidate::-webkit-hypothetical-part",
        ".candidate::-webkit-search-cancel-button:hover",
        ".candidate::-webkit-scrollbar-thumb:checked",
        ".candidate::-webkit-scrollbar, .live",
        "input.candidate::-webkit-search-cancel-button,.live::-webkit-search-cancel-button",
        ":not(.candidate)::-webkit-search-cancel-button",
        "input:where(.candidate)::-webkit-search-cancel-button",
        ".candidate::-webkit-scrollbar::after",
    }) |selector| try std.testing.expect(!definitelyAbsent(selector, index));
    live = true;
    try std.testing.expect(!definitelyAbsent(group, index));
    try std.testing.expect(!definitelyAbsent(scroll, index));
    index.stock_html_type_search_absent = true;
    try std.testing.expect(definitelyAbsent(group, index));
    try std.testing.expect(!definitelyAbsent(scroll, index));
    index.stock_fixed_capture_terminal_ua_parts = false;
    try std.testing.expect(!definitelyAbsent(group, index));
}

test "initial press branch projection keeps genuine history selectors and specificity bytes" {
    const Fixture = struct {
        fn supported(input: []const u8) bool {
            if (input.len < 2 or input[0] != '.') return false;
            for (input[1..]) |c| if (!std.ascii.isAlphabetic(c) and c != '.') return false;
            return true;
        }
    };
    var out: [256]u8 = undefined;
    const group = ".menu.list .item .label,.menu.list .item:active .label,.menu.list .item:link .label,.menu.list .item:visited .label";
    const projection = projectInitialInteractionListFor(group, &out, 8, Fixture.supported, true, true, true, true) orelse return error.ExpectedProjection;
    try std.testing.expectEqual(@as(usize, 1), projection.press);
    try std.testing.expectEqualStrings(".menu.list .item .label,.menu.list .item:link .label,.menu.list .item:visited .label", out[0..projection.written]);
    try std.testing.expect(projectInitialInteractionListFor(group, &out, 8, Fixture.supported, true, true, true, false) == null);
    try std.testing.expect(projectInitialInteractionListFor(group, &out, 8, Fixture.supported, true, true, false, true) == null);
    for ([_][]const u8{ ".menu .item:not(:active) .label", ".menu .item:active + .label", ".menu .item:active::before .label", ".a .b .c:active .d" }) |invalid|
        try std.testing.expect(projectInitialInteractionListFor(invalid, &out, 8, Fixture.supported, true, true, true, true) == null);
}

test "outer spin list requires archive policy and the same verified absent host" {
    const Context = struct {
        fn contains(_: *const anyopaque, _: Kind, _: []const u8) bool {
            return true;
        }
    };
    const ctx: bool = false;
    var witness: Index = .{ .ctx = &ctx, .contains = Context.contains, .stock_chromium_inner_spin_hosts_absent = true };
    const pair = "::-webkit-inner-spin-button,::-webkit-outer-spin-button";
    try std.testing.expect(definitelyAbsent("::-webkit-inner-spin-button", witness));
    try std.testing.expect(!definitelyAbsent(pair, witness));
    witness.stock_fixed_archive_spin_parts = true;
    try std.testing.expect(definitelyAbsent(pair, witness));
    try std.testing.expect(!definitelyAbsent("::-webkit-inner-spin-button,::-webkit-outer-spin-button, input", witness));
    witness.stock_chromium_inner_spin_hosts_absent = false;
    try std.testing.expect(!definitelyAbsent(pair, witness));
}

test "positive scrollbar thumb states never remove a possible originating class" {
    const Oracle = struct {
        fn contains(raw: *const anyopaque, kind: Kind, value: []const u8) bool {
            const live: *const bool = @ptrCast(@alignCast(raw));
            return kind != .class or !std.mem.eql(u8, value, "scroll") or live.*;
        }
    };
    var live = false;
    const proof: Index = .{ .ctx = &live, .contains = Oracle.contains, .stock_fixed_capture_terminal_ua_parts = true };
    const grouped = "html .scroll:active::-webkit-scrollbar-thumb,html .scroll:focus-within::-webkit-scrollbar-thumb,html .scroll:focus::-webkit-scrollbar-thumb,html .scroll:hover::-webkit-scrollbar-thumb";
    const after = "html.dark .scroll::-webkit-scrollbar-thumb:active,html.dark .scroll::-webkit-scrollbar-thumb:hover";
    try std.testing.expect(definitelyAbsent(grouped, proof));
    try std.testing.expect(definitelyAbsent(after, proof));
    for ([_][]const u8{
        ".scroll:focus::-webkit-scrollbar-thumb:hover",
        ":not(.scroll)::-webkit-scrollbar-thumb",
        ".scroll::-webkit-scrollbar-thumb:focus",
        ".scroll::-webkit-scrollbar:active",
        ".scroll:checked::-webkit-scrollbar-thumb",
    }) |raw| try std.testing.expect(!definitelyAbsent(raw, proof));
    live = true;
    try std.testing.expect(!definitelyAbsent(grouped, proof));
    try std.testing.expect(!definitelyAbsent(after, proof));
}

test "fresh idle ordinary linked and generated state requires the enabled witness and positive attached selector" {
    const Oracle = struct {
        fn present(_: *const anyopaque, _: Kind, _: []const u8) bool {
            return true;
        }
    };
    const cookie: u8 = 0;
    var index: Index = .{
        .ctx = &cookie,
        .contains = Oracle.present,
        .initial_focus_absent = true,
        .initial_pointer_outside = true,
        .initial_press_absent = true,
        .stock_archived_interaction_attachment = true,
    };
    const group = ".ordinary:focus-visible,.ordinary:hover,.ordinary:link:active";
    const generated = ".ordinary:active:after,.ordinary:focus-visible::after,.ordinary:hover::before";
    try std.testing.expect(definitelyAbsent(group, index));
    try std.testing.expect(definitelyAbsent(generated, index));
    try std.testing.expect(!definitelyAbsentWithoutFocus(group, index));
    try std.testing.expect(!definitelyAbsentWithoutPointer(generated, index));
    for ([_][]const u8{
        ".ordinary:not(:active)::after",
        ".ordinary:not(:focus-visible)::before",
        ".ordinary:not(:hover)::after",
        ".ordinary:active::after,.ordinary",
        ".ordinary:link:active::part(thumb)",
        ".ordinary:active::after.more",
        ".ordinary:active::after:before",
    }) |selector| try std.testing.expect(!definitelyAbsent(selector, index));
    index.initial_press_absent = false;
    try std.testing.expect(!definitelyAbsent(group, index));
    try std.testing.expect(!definitelyAbsent(generated, index));
    index.initial_press_absent = true;
    index.stock_archived_interaction_attachment = false;
    try std.testing.expect(!definitelyAbsent(group, index));
    try std.testing.expect(!definitelyAbsent(generated, index));
}

test "source-bound quiet terminal hover proof keeps all live and negative selector branches" {
    const Check = struct {
        fn prefix(raw: []const u8) bool {
            return std.mem.eql(u8, raw, "a") or std.mem.eql(u8, raw, "a:not([href]):not([class])");
        }
        fn seen(_: *const anyopaque, _: Kind, _: []const u8) bool {
            return true;
        }
    };
    var present: u8 = 0;
    const index: Index = .{ .ctx = &present, .contains = Check.seen, .programmatic_positive_terminal_hover_absent = true };
    try std.testing.expect(index.terminalHoverAbsent() and !index.initial_pointer_outside and !index.initial_press_absent and !index.initial_focus_absent);
    var out: [200]u8 = undefined;
    const selector = "a:hover,a:not([href]):not([class]),a:not([href]):not([class]):hover,a:not(:hover)";
    const got = projectInitialInteractionListFor(selector, &out, 8, Check.prefix, index.terminalHoverAbsent(), false, false, false).?;
    try std.testing.expectEqualStrings("a:not([href]):not([class]),a:not(:hover)", out[0..got.written]);
    try std.testing.expectEqual(@as(usize, 2), got.hover);
    for ([_][]const u8{ "a:not(:hover)", "a:active", "a:focus", "a:has(:hover)", "a:is(:hover,a)", "main a:hover", "a:hover::after" }) |hold|
        try std.testing.expect(projectInitialInteractionListFor(hold, &out, 8, Check.prefix, true, false, false, false) == null);
}

test "quiet focus proof prunes only selectors whose entire list requires ultimate positive focus" {
    const C = struct {
        fn yes(_: *const anyopaque, _: Kind, _: []const u8) bool {
            return true;
        }
    };
    const ctx: u8 = 0;
    var index: Index = .{ .ctx = &ctx, .contains = C.yes, .programmatic_positive_focus_absent = true };
    for ([_][]const u8{ "button:focus:not(:focus-visible)", ".btn:focus-visible", ".btn:focus,input:focus" }) |css|
        try std.testing.expect(quietPositiveFocusAbsent(css, index));
    for ([_][]const u8{ "button:not(:focus)", "button:has(:focus)", "button:focus div", "button:focus,.unrelated", "a:active", "p:focus::before" }) |css|
        try std.testing.expect(!quietPositiveFocusAbsent(css, index));
    index.programmatic_positive_focus_absent = false;
    try std.testing.expect(!quietPositiveFocusAbsent("button:focus", index));
}

test "quiet press proof does not grant focus, hover, or negated active" {
    const C = struct {
        fn yes(_: *const anyopaque, _: Kind, _: []const u8) bool {
            return true;
        }
        fn prefix(raw: []const u8) bool {
            return std.mem.eql(u8, raw, "a") or std.mem.eql(u8, raw, "button");
        }
    };
    const marker: u8 = 0;
    const index: Index = .{ .ctx = &marker, .contains = C.yes, .programmatic_positive_press_absent = true };
    var out: [100]u8 = undefined;
    const list = "a:active,button:active,a:not(:active),a:hover,a:focus";
    const r = projectInitialInteractionListFor(list, &out, 8, C.prefix, false, index.programmatic_positive_press_absent, false, false).?;
    try std.testing.expectEqualStrings("a:not(:active),a:hover,a:focus", out[0..r.written]);
    try std.testing.expectEqual(@as(usize, 2), r.press);
    try std.testing.expect(!index.initial_pointer_outside and !index.initial_focus_absent and !index.initial_press_absent);
    try std.testing.expect(projectInitialInteractionListFor("a:has(:active),a:not(:active)", &out, 8, C.prefix, false, true, false, false) == null);
}

test "quiet immutable type inventory distinguishes absent control openers from fallback types" {
    const source = "<!doctype html><main><button><svg><path></path></svg></button></main>";
    const baseline = TypeAnchors.fromStaticHtmlWithExplicitControls(source, false);
    try std.testing.expect(baseline.couldContain("summary") and baseline.couldContain("progress"));
    const proved = TypeAnchors.fromStaticHtmlWithExplicitControls(source, true);
    try std.testing.expect(!proved.couldContain("summary") and !proved.couldContain("progress"));
    try std.testing.expect(proved.couldContain("button") and proved.couldContain("body") and proved.couldContain("option"));
    const inert = TypeAnchors.fromStaticHtmlWithExplicitControls(source ++ "<template><SuMmArY></SuMmArY></template><!-- <progress -->", true);
    try std.testing.expect(inert.couldContain("summary") and inert.couldContain("progress"));
    const damaged = TypeAnchors.fromStaticHtmlWithExplicitControls(source ++ "\x00", true);
    try std.testing.expect(damaged.couldContain("summary"));
}

test "after certified metadata projection only physically empty declarations can disappear" {
    for ([_][]const u8{ "", " ", "  ;  ;\n\t" }) |body| try std.testing.expect(paintOnlyEmptyDeclarations(body));
    for ([_][]const u8{ "--state: ;", "color:red", "/*...*/", ": ;", "{ }", "@starting-style{}", "\x00", "cursor:var(--cursor)" }) |body|
        try std.testing.expect(!paintOnlyEmptyDeclarations(body));
}

test "frozen large stylesheet can use only an independent source-bound RTL witness" {
    const raw = "<!--" ++ @as([140000]u8, @splat(120)) ++ "--><html dir=ltr>";
    try std.testing.expect(!staticHtmlRtlAttributeAbsent(raw));
    try std.testing.expect(staticHtmlRtlAttributeAbsentWithBudget(raw, true));
    try std.testing.expect(!staticHtmlRtlAttributeAbsentWithBudget(raw ++ "<i dir='&#114;tl'>", true));
    try std.testing.expect(!staticHtmlRtlAttributeAbsentWithBudget(raw ++ "<i dir=RtL>", true));
}

test "absent exact direction makes every positive where arm unreachable and no others" {
    const token: u8 = 0;
    var idx: Index = .{ .ctx = &token, .contains = test_data.contains, .stock_html_rtl_attr_absent = true };
    const exact = "[class*=space-x-]:where([dir=rtl],[dir=rtl] *)>:not([hidden])~:not([hidden])";
    try std.testing.expect(definitelyAbsent(exact, idx));
    try std.testing.expect(definitelyAbsent("body:is([DiR='RtL'], [dir=rtl] *)", idx));
    for ([_][]const u8{
        "body:where([dir=rtl],body)",              "body:where([dir=rtl], :dir(rtl))",
        "body:not(:where([dir=rtl],[dir=rtl] *))", "body:where([dir=rtl i])",
        "body:where([dir=rtl] > *)",               "body:where([dir=rtl],)",
        "body:where([dir=rtl]* )",                 "body:where([|dir=rtl])",
        "body:where([dir=rtl],[dir=rtl] *), body",
    }) |selector| try std.testing.expect(!definitelyAbsent(selector, idx));
    idx.stock_html_rtl_attr_absent = false;
    try std.testing.expect(!definitelyAbsent(exact, idx));
}

test "quiet bounded branches distinguish literal active from independent state" {
    const fixture = struct {
        fn contains(_: *const anyopaque, _: Kind, _: []const u8) bool {
            return true;
        }
        fn matches(_: *const anyopaque, chain: BoundedChain) bool {
            for (chain.parts[0..chain.count]) |part| {
                for (part.classes[0..part.class_count]) |class|
                    if (std.mem.eql(u8, class, "no-cooccurrence")) return false;
            }
            return true;
        }
    };
    const ctx: u8 = 0;
    var owner: Index = .{ .ctx = &ctx, .contains = fixture.contains, .matchesQuietBoundedClasses = fixture.matches, .programmatic_positive_terminal_hover_absent = true, .programmatic_positive_focus_absent = true, .programmatic_positive_press_absent = true };
    const valid = ".g>.b.no-cooccurrence,.g>.b:active,.g>.b:hover,.g>.check:focus+.b,.g>.no-cooccurrence:checked+.b";
    try std.testing.expect(quietBoundedListAbsent(valid, owner));
    for ([_][]const u8{ ".g>.b.active", ".g>.check:checked+.b", ".g>.b:not(:active)", ".g>.b:hover:focus", ".g>.b:active,", ".g>.b:active,.g .b", ".g/**/>.b:active" }) |raw|
        try std.testing.expect(!quietBoundedListAbsent(raw, owner));
    owner.programmatic_positive_press_absent = false;
    try std.testing.expect(!quietBoundedListAbsent(valid, owner));
    owner.programmatic_positive_press_absent = true;
    owner.programmatic_positive_terminal_hover_absent = false;
    try std.testing.expect(!quietBoundedListAbsent(valid, owner));
    owner.programmatic_positive_terminal_hover_absent = true;
    owner.programmatic_positive_focus_absent = false;
    try std.testing.expect(!quietBoundedListAbsent(valid, owner));
    owner.matchesQuietBoundedClasses = null;
    try std.testing.expect(!quietBoundedListAbsent(".g>.b.no-cooccurrence", owner));
}
