const std = @import("std");
const dom = @import("dom");
/// Inert differential only. Standard tree construction remains the default.
/// This does not change document mode or enable scripting.
pub const TextPolicy = enum { standard, chromium };
fn inhibitsFrameset(bytes: []const u8, policy: TextPolicy) bool {
    if (policy == .standard) return !whitespace(bytes);
    var i: usize = 0;
    while (i < bytes.len) {
        if (token.whitespace(bytes[i])) {
            i += 1;
        } else if (std.mem.startsWith(u8, bytes[i..], "\xef\xbf\xbd")) {
            i += 3;
        } else return true;
    }
    return false;
}

const token = @import("tokenizer.zig");
const parser_input = @import("parser_input.zig");
const forms = @import("form_owner.zig");
pub const live_form = @import("live_form_index.zig");
pub const character_refs = @import("text_refs.zig");
const refs = character_refs;
pub const byte_input = @import("html_bytes.zig");
pub const parser_dom_host = @import("parser_dom_host.zig");
pub const parser_write_host = @import("parser_write_host.zig");

pub const Document = dom.Document;
pub const Limits = dom.Limits;
const Id = u16;
const Allocator = std.mem.Allocator;
const TemplateMode = enum { initial, body, table, table_body, row, column };
pub const DocumentMode = enum { standards, limited_quirks, quirks };
/// HTML tree-builder scripting state only. Both values are inert: no
/// execution callback, resource loader, or navigation is part of this API.
pub const ParserScripting = enum { disabled, enabled };
const Phase = enum { before_head, head, after_head, body, after_body, frameset, after_frameset, after_after_frameset };
pub const Namespace = enum { html, svg, math };
pub const FragmentContext = struct { namespace: Namespace = .html, local_name: []const u8 };
pub const Span = token.Span;
pub const Origin = enum { authored, implied, reconstructed, text };
pub const Attribute = struct {
    name: []const u8,
    local_name: []const u8,
    namespace: ?[]const u8 = null,
    value: []const u8,
    name_span: Span,
    value_span: ?Span,
};
pub const DomRow = struct {
    kind: dom.Kind,
    parent: ?Id,
    value: []const u8,
    namespace: ?[]const u8,
    origin: Origin,
    start_tag: ?Span,
    attributes: []const Attribute,
};
pub const DiagnosticKind = enum { element, text, comment, processing_instruction };
pub const DiagnosticRow = struct {
    kind: DiagnosticKind,
    parent: ?Id,
    value: []const u8,
    namespace: ?[]const u8,
    attributes: []const Attribute,
    processing_target: ?[]const u8 = null,
};
const Node = struct {
    kind: dom.Kind,
    value: []const u8,
    is_comment: bool = false,
    processing_target: ?[]const u8 = null,
    ns: Namespace = .html,
    first: ?Id = null,
    last: ?Id = null,
    next: ?Id = null,
    previous: ?Id = null,
    text: std.ArrayList(u8) = .empty,
    formatting_boundary: ?usize = null,
    parser_form_owner: ?Id = null,
    form_hint_epoch: u8 = 0,
    form_move_epoch: u8 = 0,
    template_mode: TemplateMode = .initial,
    parent: ?Id,
    separate: bool = false,
    origin: Origin = .implied,
    start_tag: ?Span = null,
    attributes: []const Attribute = &.{},
    // Active formatting stores the immutable attributes of its start token.
    // Script edits replace the live collection without altering this snapshot.
    formatting_attrs: []const Attribute = &.{},
};

/// Browser-shaped document projection. The caller must provide an allocator
/// backed by the document arena; returned text may borrow from the source or
/// the arena. This entrypoint does not change the strict source-backed parser.
pub fn parse(allocator: Allocator, source: []const u8, limits: Limits) !Document {
    var b = try buildDocument(allocator, source, limits, false, false, false);
    defer b.deinit();
    var out: std.ArrayList(dom.Node) = .empty;
    errdefer out.deinit(allocator);
    try b.flatten(b.html, null, &out, 0);
    return .{ .nodes = try out.toOwnedSlice(allocator) };
}

/// Carries authored start-tag offsets and DOM attribute data separately from
/// the strict renderer's source borrowed projection.
pub fn parseDom(allocator: Allocator, source: []const u8, limits: Limits) ![]DomRow {
    return documentProjection(allocator, source, limits, false);
}

/// Opt-in projection for inspecting inert template DocumentFragments.
/// A child whose parent row is an HTML template lives in that template's
/// content fragment, not in its ordinary DOM childNodes. Empty fragments add
/// no row. This API does not instantiate, execute, or connect the fragments.
pub fn parseDomIncludingTemplateContents(allocator: Allocator, source: []const u8, limits: Limits) ![]DomRow {
    return documentProjection(allocator, source, limits, true);
}

pub const DomProjection = struct { mode: DocumentMode, rows: []DomRow };

/// Parse once and retain the actual tokenizer/tree-builder compatibility mode.
pub fn parseDomWithMode(allocator: Allocator, source: []const u8, limits: Limits) !DomProjection {
    return projectedDocument(allocator, source, limits, false);
}

fn documentProjection(allocator: Allocator, source: []const u8, limits: Limits, include_template_contents: bool) ![]DomRow {
    return (try projectedDocument(allocator, source, limits, include_template_contents)).rows;
}

fn projectedDocument(allocator: Allocator, source: []const u8, limits: Limits, include_template_contents: bool) !DomProjection {
    return projectedDocumentWithPolicy(allocator, source, limits, include_template_contents, .standard);
}

pub fn parseChromiumDom(allocator: Allocator, source: []const u8, limits: Limits) ![]DomRow {
    return (try projectedDocumentWithPolicy(allocator, source, limits, false, .chromium)).rows;
}

pub const LiveDomProjection = struct {
    document: DomProjection,
    scripts_executed: usize,
};

/// Connected HTML rows from the very same parser transaction which executed
/// the native script callback. Spans are in the unchanged input; mutable
/// attribute values are not source evidence. This grants no loader access.
pub fn parseLiveDom(allocator: Allocator, source: []const u8, limits: Limits, executor: ParserTreeExecutor) !LiveDomProjection {
    var builder = try buildDocumentWithScripts(allocator, source, limits, true, false, false, .enabled, .{ .tree = executor });
    defer builder.deinit();
    var rows: std.ArrayList(DomRow) = .empty;
    errdefer rows.deinit(allocator);
    if (builder.document_root) |root| try builder.flattenDom(root, null, &rows, 0, false);
    return .{
        .document = .{ .mode = builder.document_mode, .rows = try rows.toOwnedSlice(allocator) },
        .scripts_executed = builder.parser_scripts_run,
    };
}

fn projectedDocumentWithPolicy(allocator: Allocator, source: []const u8, limits: Limits, include_template_contents: bool, policy: TextPolicy) !DomProjection {
    var b = try buildDocumentWithPolicy(allocator, source, limits, true, false, false, .disabled, null, policy);
    defer b.deinit();
    var out: std.ArrayList(DomRow) = .empty;
    errdefer out.deinit(allocator);
    try b.flattenDom(b.html, null, &out, 0, include_template_contents);
    return .{ .mode = b.document_mode, .rows = try out.toOwnedSlice(allocator) };
}

/// Parse an inert fragment with the supplied context element's namespace
/// and local name. The context is not returned or attributed to the source.
pub fn parseFragmentDom(allocator: Allocator, source: []const u8, limits: Limits, context: FragmentContext) ![]DomRow {
    return fragmentProjection(allocator, source, limits, context, false);
}

/// Inspect inert nested template contents without attaching them to a live tree.
pub fn parseFragmentDomIncludingTemplateContents(allocator: Allocator, source: []const u8, limits: Limits, context: FragmentContext) ![]DomRow {
    return fragmentProjection(allocator, source, limits, context, true);
}

fn fragmentProjection(allocator: Allocator, source: []const u8, limits: Limits, context: FragmentContext, include_template_contents: bool) ![]DomRow {
    return fragmentProjectionWithPolicy(allocator, source, limits, context, include_template_contents, .standard);
}

pub fn fragmentProjectionWithPolicy(allocator: Allocator, source: []const u8, limits: Limits, context: FragmentContext, include_template_contents: bool, policy: TextPolicy) ![]DomRow {
    var b = try buildFragment(allocator, source, limits, context, .disabled, false, policy);
    defer b.deinit();
    var out: std.ArrayList(DomRow) = .empty;
    errdefer out.deinit(allocator);
    var child = b.nodes.items[b.html].first;
    while (child) |id| : (child = b.nodes.items[id].next) try b.flattenDom(id, null, &out, 0, include_template_contents);
    return out.toOwnedSlice(allocator);
}

/// Full inert fragment projection used by the serializer. Comments and
/// template content are preserved, without modifying the legacy DOM snapshot.
pub fn observeFragment(allocator: Allocator, source: []const u8, limits: Limits, context: FragmentContext, scripting: ParserScripting) ![]DiagnosticRow {
    var b = try buildFragment(allocator, source, limits, context, scripting, true, .standard);
    defer b.deinit();
    var out: std.ArrayList(DiagnosticRow) = .empty;
    errdefer out.deinit(allocator);
    var child = b.nodes.items[b.html].first;
    while (child) |id| : (child = b.nodes.items[id].next) try b.flattenDiagnostic(id, null, &out, 0);
    return out.toOwnedSlice(allocator);
}

fn buildFragment(allocator: Allocator, source: []const u8, limits: Limits, context: FragmentContext, scripting: ParserScripting, metadata: bool, policy: TextPolicy) !Builder {
    if (source.len > limits.bytes) return error.InputTooLarge;
    if (!std.unicode.utf8ValidateSlice(source)) return error.InvalidUtf8;
    if (context.local_name.len == 0 or context.local_name.len > 64) return error.InvalidFragmentContext;
    for (context.local_name) |c| if (!std.ascii.isAlphanumeric(c) and c != '-') return error.InvalidFragmentContext;
    const is_html_root = context.namespace == .html and eq(context.local_name, "html");
    var b: Builder = .{
        .a = allocator,
        .limits = limits,
        .scanner = .{ .source = source },
        .detailed = true,
        .fragment = true,
        .text_policy = policy,
        .phase = if (is_html_root) .before_head else if (context.namespace == .html and eq(context.local_name, "frameset")) .frameset else .body,
        .document_mode = .standards,
        .doctype_allowed = false,
        .parser_scripting = scripting,
        .retain_comments = metadata,
        .retain_instructions = metadata,
    };
    errdefer b.deinit();
    b.html = try b.insert(null, null, .element, context.local_name, context.namespace);
    try b.push(b.html);
    if (context.namespace == .html) {
        const name = context.local_name;
        // No last emitted start tag exists when a fragment tokenizer begins:
        // even a literal context end tag must be emitted as text.
        if (token.htmlTextMode(name, scripting == .enabled)) |mode| b.scanner.enterText(mode, "");
    }
    while (true) {
        b.scanner.allow_cdata = b.nodes.items[b.current()].ns != .html;
        const t = b.scanner.next() orelse break;
        try b.consume(t);
    }
    if (is_html_root) {
        _ = try b.ensureHead();
        if (!b.framesetDocument()) _ = try b.ensureBody();
    }
    return b;
}

pub const FormObservationMode = union(enum) {
    /// Connected parser in a navigable; models only static tree ownership.
    navigable,
    dom_parser,
    detached_fragment: FragmentContext,
};
pub const FormObservation = struct {
    rows: []const DomRow,
    owners: []const forms.Link,
};

/// Static observations are separate from legacy tree rows and never
/// request resources, submit, attach a fragment, or run script.
pub fn observeFormOwners(allocator: Allocator, source: []const u8, limits: Limits, mode: FormObservationMode) !FormObservation {
    const fragment = mode == .detached_fragment;
    var b = if (fragment)
        try buildFragment(allocator, source, limits, mode.detached_fragment, .disabled, false, .standard)
    else
        try buildDocument(allocator, source, limits, true, false, false);
    defer b.deinit();
    var out: std.ArrayList(DomRow) = .empty;
    errdefer out.deinit(allocator);
    var native_ids: std.ArrayList(Id) = .empty;
    defer native_ids.deinit(allocator);
    if (fragment) {
        var child = b.nodes.items[b.html].first;
        while (child) |id| : (child = b.nodes.items[id].next)
            try b.flattenDomMapped(id, null, &out, 0, true, &native_ids);
    } else try b.flattenDomMapped(b.html, null, &out, 0, true, &native_ids);
    const index = try allocator.alloc(?u16, b.nodes.items.len);
    defer allocator.free(index);
    @memset(index, null);
    for (native_ids.items, 0..) |id, i| index[id] = @intCast(i);
    const hints = try allocator.alloc(?u16, native_ids.items.len);
    defer allocator.free(hints);
    for (native_ids.items, hints) |id, *hint| {
        hint.* = if (mode == .navigable)
            if (b.nodes.items[id].parser_form_owner) |form| index[form] else null
        else
            null;
    }
    const owners = try forms.derive(allocator, out.items, hints, !fragment);
    errdefer allocator.free(owners);
    return .{ .rows = try out.toOwnedSlice(allocator), .owners = owners };
}

/// Inspect real comment nodes with their document/tree ordering. This is a
/// distinct opt-in observer and does not expose comment nodes to rendering or
/// alter earlier snapshot schemas. Inert template contents are included.
pub fn parseDomIncludingComments(allocator: Allocator, source: []const u8, limits: Limits) ![]DiagnosticRow {
    return metadataProjection(allocator, source, limits, false);
}

/// Inspect HTML processing instructions as inert data and keep bogus
/// comments distinct. No target has an execution or resource side effect.
pub fn parseDomIncludingProcessingInstructions(allocator: Allocator, source: []const u8, limits: Limits) ![]DiagnosticRow {
    return metadataProjection(allocator, source, limits, true);
}

fn metadataProjection(allocator: Allocator, source: []const u8, limits: Limits, retain_instructions: bool) ![]DiagnosticRow {
    var b = try buildDocument(allocator, source, limits, true, true, retain_instructions);
    defer b.deinit();
    return b.diagnosticRows();
}

pub const DoctypeObservation = struct {
    name: []const u8,
    public_id: []const u8,
    system_id: []const u8,
    force_quirks: bool,
    preceding_metadata: usize,
};
pub const DocumentObservation = struct {
    mode: DocumentMode,
    doctype: ?DoctypeObservation,
    rows: []DiagnosticRow,
};

/// Observe the parsed document mode and the one admitted document type.
/// Public/system identifiers remain inert text; there is no DTD resolver.
pub fn observeDocument(allocator: Allocator, source: []const u8, limits: Limits) !DocumentObservation {
    return observeDocumentWithParserScripting(allocator, source, limits, .disabled);
}

/// A separate parser-only observation for mode-sensitive markup, e.g.
/// noscript. Documents that depend on executed scripts for their final tree
/// must be handled separately; this function never executes those scripts.
pub fn observeDocumentWithParserScripting(allocator: Allocator, source: []const u8, limits: Limits, scripting: ParserScripting) !DocumentObservation {
    var b = try buildDocumentWithParserScripting(allocator, source, limits, true, true, true, scripting);
    defer b.deinit();
    return observeBuiltDocument(allocator, &b);
}

/// The caller supplies a separately sandboxed classic-script executor. The
/// returned bytes are staged at the current parser insertion point, not parsed
/// as a fragment. This offline lane has no loader or browser event loop.
/// The callback receives no DOM capability; a caller must discard its context
/// if the parse fails. Diagnostic attribute spans describe the expanded stream.
pub const ParserScriptWriter = struct {
    ctx: *anyopaque,
    run: *const fn (*anyopaque, []const u8) anyerror![]const u8,
};

pub fn observeDocumentWithParserWrites(allocator: Allocator, source: []const u8, limits: Limits, writer: ParserScriptWriter) !DocumentObservation {
    var b = try buildDocumentWithScripts(allocator, source, limits, true, true, true, .enabled, .{ .writes = writer });
    defer b.deinit();
    return observeBuiltDocument(allocator, &b);
}

pub const ParserWriteSpan = parser_input.Source;
pub const LocatedAttribute = struct {
    name: ?ParserWriteSpan,
    value: ?ParserWriteSpan,
};
pub const LocatedRow = struct {
    row: DomRow,
    start_tag: ?ParserWriteSpan,
    attributes: []const LocatedAttribute,
};

/// Project the existing executing parser with token ownership. The original
/// document bytes and parser-written chunks have disjoint coordinate spaces.
/// Ownership identifies raw source, not navigation authority or live values.
pub fn locateDocumentWithParserWrites(allocator: Allocator, source: []const u8, limits: Limits, writer: ParserScriptWriter) ![]LocatedRow {
    var b = try buildDocumentWithScripts(allocator, source, limits, true, false, false, .enabled, .{ .writes = writer });
    defer b.deinit();
    var rows: std.ArrayList(DomRow) = .empty;
    defer rows.deinit(allocator);
    try b.flattenDom(b.html, null, &rows, 0, true);
    const located = try allocator.alloc(LocatedRow, rows.items.len);
    errdefer allocator.free(located);
    var built: usize = 0;
    errdefer for (located[0..built]) |row| allocator.free(row.attributes);
    for (rows.items, located) |row, *out| {
        const attrs = try allocator.alloc(LocatedAttribute, row.attributes.len);
        for (attrs, row.attributes) |*attr, raw| attr.* = .{
            .name = b.parser_input.locate(raw.name_span),
            .value = if (raw.value_span) |span| b.parser_input.locate(span) else null,
        };
        out.* = .{
            .row = row,
            .start_tag = if (row.start_tag) |span| b.parser_input.locate(span) else null,
            .attributes = attrs,
        };
        built += 1;
    }
    return located;
}

/// Trusted native adapter seam for an offline JS host. The scoped view
/// borrows the parser; neither it nor its node IDs may cross documents or
/// the callback lifetime. No resource loading or markup insertion is part
/// of this mode. A callback error discards the entire tree.
pub const ParserTreeExecutor = struct {
    ctx: *anyopaque,
    run: *const fn (*anyopaque, []const u8, ScriptTree) anyerror!void,
};

pub fn observeDocumentWithParserTree(allocator: Allocator, source: []const u8, limits: Limits, executor: ParserTreeExecutor) !DocumentObservation {
    var b = try buildDocumentWithScripts(allocator, source, limits, true, true, true, .enabled, .{ .tree = executor });
    defer b.deinit();
    return observeBuiltDocument(allocator, &b);
}

const ParserScriptKind = enum { classic_inline, inert_data };

/// Narrow, offline subset of HTML's script preparation type check. Types
/// are matched as ASCII-case-insensitive tokens after HTML space trimming;
/// a MIME parameter suffix is not stripped for JavaScript matching. Valid
/// media-typed data retains raw text without a callback. Unknown non-MIME
/// tokens, module-like kinds and loading/configuration attributes fail closed.
fn parserScriptKind(attributes: []const Attribute) !ParserScriptKind {
    var explicit_type: ?[]const u8 = null;
    var language: ?[]const u8 = null;
    var source_present = false;
    var no_module_present = false;
    var legacy_for: ?[]const u8 = null;
    var legacy_event: ?[]const u8 = null;
    for (attributes) |attr| {
        if (attr.namespace != null) return error.UnsupportedParserScriptAttributes;
        if (eq(attr.name, "type")) {
            explicit_type = attr.value;
        } else if (eq(attr.name, "language")) {
            language = attr.value;
        } else if (eq(attr.name, "for")) {
            legacy_for = attr.value;
        } else if (eq(attr.name, "event")) {
            legacy_event = attr.value;
        } else if (eq(attr.name, "nomodule")) {
            no_module_present = true;
        } else if (eq(attr.name, "src")) {
            source_present = true;
        } else if (eq(attr.name, "async") or eq(attr.name, "defer")) {
            // Neither schedules a parser-inserted, classic inline script.
            // Active external scripts and modules still fail closed below.
        } else if (eq(attr.name, "crossorigin") or eq(attr.name, "integrity") or
            eq(attr.name, "referrerpolicy") or eq(attr.name, "fetchpriority"))
        {
            // No loader or nested network API exists in this parser host.
            // These fields cannot schedule an admitted inline script or
            // authorize any request. The active src guard still rejects.
        } else if (!eq(attr.name, "id") and !eq(attr.name, "class")) {
            return error.UnsupportedParserScriptAttributes;
        }
    }
    const kind = if (explicit_type) |raw| try parserExplicitScriptKind(raw) else parserLanguageKind(language);
    // This oracle models the modern, module-capable browser preparation
    // rules even though active module execution remains outside its subset.
    // nomodule is a boolean attribute: presence suppresses classic script
    // preparation before any loading, even if its value says "false".
    if (kind == .classic_inline and no_module_present) return .inert_data;
    if (kind == .classic_inline and legacy_for != null and legacy_event != null) {
        const for_target = std.mem.trim(u8, legacy_for.?, "\t\n\x0c\r ");
        const event_target = std.mem.trim(u8, legacy_event.?, "\t\n\x0c\r ");
        if (!std.ascii.eqlIgnoreCase(for_target, "window") or
            (!std.ascii.eqlIgnoreCase(event_target, "onload") and !std.ascii.eqlIgnoreCase(event_target, "onload()")))
            return .inert_data;
    }
    // Data blocks never initiate a fetch. An active script bearing src,
    // including an empty src, still needs a loader and must refuse.
    if (kind == .classic_inline and source_present) return error.UnsupportedParserScriptAttributes;
    return kind;
}

fn parserLanguageKind(language: ?[]const u8) ParserScriptKind {
    const raw = language orelse return .classic_inline;
    if (raw.len == 0) return .classic_inline;
    // The legacy language attribute has a virtual text/ prefix, not
    // the whitespace trimming applied to the explicit type attribute.
    for (classic_javascript_types) |kind| {
        if (std.mem.startsWith(u8, kind, "text/") and std.ascii.eqlIgnoreCase(raw, kind["text/".len..]))
            return .classic_inline;
    }
    return .inert_data;
}

fn parserExplicitScriptKind(raw: []const u8) !ParserScriptKind {
    if (raw.len == 0) return .classic_inline;
    const value = std.mem.trim(u8, raw, "\t\n\x0c\r ");
    // HTML checks for a literally empty type before stripping HTML space.
    if (value.len == 0) return .inert_data;
    for (classic_javascript_types) |kind| if (std.ascii.eqlIgnoreCase(value, kind)) return .classic_inline;
    if (scriptMimeEssence(value)) return .inert_data;
    // Current and reserved special modes need independent preparation/effects.
    for ([_][]const u8{ "module", "importmap", "speculationrules", "webbundle" }) |special_type| {
        if (std.ascii.eqlIgnoreCase(value, special_type)) return error.UnsupportedParserScriptAttributes;
    }
    // Recognized MIME/keywords are tested above. Other bounded ASCII tokens
    // are unsupported script types: retain the raw contents but do not run.
    if (value.len > 64) return error.UnsupportedParserScriptAttributes;
    for (value) |c| if (!std.ascii.isAlphanumeric(c) and c != '-' and c != '_' and c != '.')
        return error.UnsupportedParserScriptAttributes;
    return .inert_data;
}

const classic_javascript_types = [_][]const u8{
    "application/ecmascript",   "application/javascript", "application/x-ecmascript",
    "application/x-javascript", "text/ecmascript",        "text/javascript",
    "text/javascript1.0",       "text/javascript1.1",     "text/javascript1.2",
    "text/javascript1.3",       "text/javascript1.4",     "text/javascript1.5",
    "text/jscript",             "text/livescript",        "text/x-ecmascript",
    "text/x-javascript",
};

/// A MIME-shaped data block cannot be one of the special keyword modes.
/// Reject malformed essence rather than guessing unknown future keywords.
fn scriptMimeEssence(raw: []const u8) bool {
    const essence = raw[0 .. std.mem.indexOfScalar(u8, raw, ';') orelse raw.len];
    const slash = std.mem.indexOfScalar(u8, essence, '/') orelse return false;
    if (slash == 0 or slash + 1 == essence.len) return false;
    for (essence, 0..) |c, i| {
        if (i == slash) continue;
        if (!std.ascii.isAlphanumeric(c) and
            std.mem.indexOfScalar(u8, "!#$%&'*+-.^_`|~", c) == null) return false;
    }
    return true;
}

const ScriptMode = union(enum) { writes: ParserScriptWriter, tree: ParserTreeExecutor };
pub const ScriptNode = enum(Id) { _ };

pub const ScriptTree = struct {
    builder: *Builder,

    fn element(self: ScriptTree, handle: ScriptNode) !Id {
        const id = @backingInt(handle);
        if (id >= self.builder.nodes.items.len or self.builder.nodes.items[id].kind != .element)
            return error.InvalidParserNode;
        return id;
    }

    pub fn documentElement(self: ScriptTree) ?ScriptNode {
        const id = self.builder.document_root orelse return null;
        return @fromBackingInt(@intCast(id));
    }

    pub fn getElementById(self: ScriptTree, id_value: []const u8) ?ScriptNode {
        if (id_value.len == 0) return null;
        const root = self.builder.document_root orelse return null;
        var child: ?Id = root;
        while (child) |id| {
            const node = self.builder.nodes.items[id];
            if (node.kind == .element) {
                for (node.attributes) |attr| {
                    if (attr.namespace == null and std.mem.eql(u8, attr.name, "id") and std.mem.eql(u8, attr.value, id_value))
                        return @fromBackingInt(@intCast(id));
                }
            }
            child = self.builder.nextDescendant(root, id, node.ns == .html and eq(node.value, "template"));
        }
        return null;
    }

    pub fn enableFormObservation(self: ScriptTree) void {
        self.builder.form_observation = true;
    }

    pub fn readForm(self: ScriptTree, handle: ScriptNode, query: live_form.Query, fuel: *usize) !live_form.Result {
        if (!self.builder.form_observation) return error.UnsupportedFormTreeScope;
        const id = try self.element(handle);
        const view: FormView = .{ .tree = self.builder };
        if (query == .role) return .{ .role = (try view.describe(id, fuel)).role };
        const root = try view.rootOf(id, fuel);
        const connected = self.builder.document_root == @as(?Id, root);
        try self.builder.form_index.ensure(self.builder.a, view, root, connected, fuel);
        return self.builder.form_index.read(view, id, query, fuel);
    }

    fn matchesTagQuery(node: Node, name: []const u8) bool {
        return node.kind == .element and (std.mem.eql(u8, name, "*") or
            (if (node.ns == .html) eq(node.value, name) else std.mem.eql(u8, node.value, name)));
    }

    /// Ordered nth match of the document-wide HTML tag-name collection at
    /// access time, not a persisted snapshot of a live HTMLCollection.
    pub fn elementByTag(self: ScriptTree, name: []const u8, index: usize) ?ScriptNode {
        const root = self.builder.document_root orelse return null;
        var child: ?Id = root;
        var remaining = index;
        while (child) |id| {
            const node = self.builder.nodes.items[id];
            if (matchesTagQuery(node, name)) {
                if (remaining == 0) return @fromBackingInt(@intCast(id));
                remaining -= 1;
            }
            child = self.builder.nextDescendant(root, id, node.ns == .html and eq(node.value, "template"));
        }
        return null;
    }

    pub fn countElementsByTag(self: ScriptTree, name: []const u8) usize {
        const root = self.builder.document_root orelse return 0;
        var child: ?Id = root;
        var count: usize = 0;
        while (child) |id| {
            const node = self.builder.nodes.items[id];
            if (matchesTagQuery(node, name)) count += 1;
            child = self.builder.nextDescendant(root, id, node.ns == .html and eq(node.value, "template"));
        }
        return count;
    }

    pub fn getAttribute(self: ScriptTree, handle: ScriptNode, name: []const u8) !?[]const u8 {
        const node = self.builder.nodes.items[try self.element(handle)];
        for (node.attributes) |attr| {
            if (attr.namespace != null) continue;
            if (if (node.ns == .html) eq(attr.name, name) else std.mem.eql(u8, attr.name, name)) return attr.value;
        }
        return null;
    }

    /// The offline host supports unqualified ASCII attribute names. Existing
    /// authored attributes keep their name location but lose the source-value
    /// location when changed. New names have no authored location.
    pub fn setAttribute(self: ScriptTree, handle: ScriptNode, name: []const u8, value: []const u8) !void {
        const id = try self.element(handle);
        if (name.len == 0 or name.len > 128 or !(std.ascii.isAlphabetic(name[0]) or name[0] == '_'))
            return error.UnsupportedParserAttributeName;
        for (name[1..]) |c| if (!std.ascii.isAlphanumeric(c) and c != '_' and c != '-' and c != '.') return error.UnsupportedParserAttributeName;
        if (!std.unicode.utf8ValidateSlice(value)) return error.InvalidUtf8;
        if (value.len > self.builder.limits.bytes) return error.InputTooLarge;
        try self.builder.chargeScriptMutation(name.len + value.len);
        const node = &self.builder.nodes.items[id];
        var found: ?usize = null;
        for (node.attributes, 0..) |attr, i| {
            if (attr.namespace != null) continue;
            if (if (node.ns == .html) eq(attr.name, name) else std.mem.eql(u8, attr.name, name)) {
                found = i;
                break;
            }
        }
        if (found == null and node.attributes.len == 128) return error.AttributeLimit;
        if (found) |i| {
            const copy = try self.builder.a.dupe(Attribute, node.attributes);
            copy[i].value = try self.builder.a.dupe(u8, value);
            copy[i].value_span = null;
            node.attributes = copy;
        } else {
            const copy = try self.builder.a.alloc(Attribute, node.attributes.len + 1);
            @memcpy(copy[0..node.attributes.len], node.attributes);
            const key = if (node.ns == .html) try std.ascii.allocLowerString(self.builder.a, name) else try self.builder.a.dupe(u8, name);
            copy[node.attributes.len] = .{
                .name = key,
                .local_name = key,
                .value = try self.builder.a.dupe(u8, value),
                .name_span = .{ .start = 0, .end = 0 },
                .value_span = null,
            };
            node.attributes = copy;
        }
        if (node.ns == .html and std.ascii.eqlIgnoreCase(name, "form")) node.parser_form_owner = null;
        self.builder.form_index.invalidate();
    }

    pub fn remove(self: ScriptTree, handle: ScriptNode) !void {
        const id = try self.element(handle);
        try self.builder.chargeTreeScriptMove(id);
        if (id == self.builder.document_root) self.builder.document_root = null;
        self.builder.detach(id);
    }

    /// Append an existing element to the document, not to its controller's
    /// internal HTML stack. A document may have only one element child.
    pub fn appendDocumentElement(self: ScriptTree, handle: ScriptNode) !void {
        const id = try self.element(handle);
        if (self.builder.document_root) |current| {
            if (current == id) return;
            return error.ParserDocumentHasElement;
        }
        try self.builder.chargeTreeScriptMove(id);
        self.builder.detach(id);
        self.builder.document_root = id;
    }
};

/// Real linked tree, not a shadow list or guessed row-offset identity.
const FormView = struct {
    tree: *const Builder,

    pub fn size(self: FormView) usize {
        return self.tree.nodes.items.len;
    }

    pub fn next(self: FormView, root: Id, id: Id) ?Id {
        const n = self.tree.nodes.items[id];
        return self.tree.nextDescendant(root, id, n.kind == .element and n.ns == .html and eq(n.value, "template"));
    }

    fn rootOf(self: FormView, id: Id, fuel: *usize) !Id {
        var current = id;
        while (self.tree.nodes.items[current].parent) |up| {
            try live_form.charge(fuel, 1);
            const n = self.tree.nodes.items[up];
            // Template contents are a different disconnected DOM fragment;
            // this host cannot retrieve that fragment's element handles.
            if (n.ns == .html and eq(n.value, "template")) return error.UnsupportedFormTreeScope;
            current = up;
        }
        return current;
    }

    pub fn describe(self: FormView, id: Id, fuel: *usize) !live_form.Node {
        try live_form.charge(fuel, 1);
        const n = self.tree.nodes.items[id];
        const hint: ?Id = if (n.parser_form_owner) |owner_id|
            if (n.form_move_epoch <= n.form_hint_epoch and self.tree.nodes.items[owner_id].form_move_epoch <= n.form_hint_epoch)
                owner_id
            else
                null
        else
            null;
        var info: live_form.Node = .{ .parent = n.parent, .parser_hint = hint };
        if (n.kind != .element) return info;
        if (n.ns == .html) {
            if (eq(n.value, "form")) {
                info.role = .form;
            } else if (forms.isControl(n.value)) {
                info.role = .control;
                info.included = true;
            }
        }
        for (n.attributes) |attr| {
            try live_form.charge(fuel, 1);
            if (attr.namespace != null) continue;
            if (std.mem.eql(u8, attr.name, "id")) info.id = attr.value;
            if (std.mem.eql(u8, attr.name, "name")) info.name = attr.value;
            if (std.mem.eql(u8, attr.name, "form")) info.explicit = attr.value;
            if (info.role == .control and eq(n.value, "input") and std.mem.eql(u8, attr.name, "type") and
                std.ascii.eqlIgnoreCase(attr.value, "image")) info.included = false;
        }
        return info;
    }
};

fn observeBuiltDocument(allocator: Allocator, b: *Builder) !DocumentObservation {
    const doctype: ?DoctypeObservation = if (b.doctype) |d| .{
        .name = try std.ascii.allocLowerString(allocator, try Builder.normalizeMetadata(allocator, d.name)),
        .public_id = try Builder.normalizeMetadata(allocator, d.public_id orelse ""),
        .system_id = try Builder.normalizeMetadata(allocator, d.system_id orelse ""),
        .force_quirks = d.force_quirks,
        .preceding_metadata = b.leading_metadata_before_doctype,
    } else null;
    return .{ .mode = b.document_mode, .doctype = doctype, .rows = try b.diagnosticRows() };
}

fn buildDocument(allocator: Allocator, source: []const u8, limits: Limits, detailed: bool, retain_comments: bool, retain_instructions: bool) !Builder {
    return buildDocumentWithParserScripting(allocator, source, limits, detailed, retain_comments, retain_instructions, .disabled);
}

fn buildDocumentWithParserScripting(allocator: Allocator, source: []const u8, limits: Limits, detailed: bool, retain_comments: bool, retain_instructions: bool, scripting: ParserScripting) !Builder {
    return buildDocumentWithScripts(allocator, source, limits, detailed, retain_comments, retain_instructions, scripting, null);
}

fn buildDocumentWithScripts(allocator: Allocator, source: []const u8, limits: Limits, detailed: bool, retain_comments: bool, retain_instructions: bool, scripting: ParserScripting, writer: ?ScriptMode) !Builder {
    return buildDocumentWithPolicy(allocator, source, limits, detailed, retain_comments, retain_instructions, scripting, writer, .standard);
}

fn buildDocumentWithPolicy(allocator: Allocator, source: []const u8, limits: Limits, detailed: bool, retain_comments: bool, retain_instructions: bool, scripting: ParserScripting, writer: ?ScriptMode, policy: TextPolicy) !Builder {
    if (source.len > limits.bytes) return error.InputTooLarge;
    if (!std.unicode.utf8ValidateSlice(source)) return error.InvalidUtf8;
    var b: Builder = .{ .a = allocator, .limits = limits, .scanner = .{ .source = source }, .detailed = detailed, .retain_comments = retain_comments, .retain_instructions = retain_instructions, .parser_scripting = scripting, .has_script_writer = writer != null, .retain_form_hints = writer == null or writer.? == .tree, .parser_input = .{ .current_len = source.len }, .text_policy = policy };
    errdefer b.deinit();
    b.html = try b.insert(null, null, .element, "html", .html);
    b.document_root = b.html;
    try b.push(b.html);
    while (true) {
        b.scanner.allow_cdata = b.nodes.items[b.current()].ns != .html;
        const was_script = b.scanner.mode == .script;
        const t = b.scanner.next() orelse break;
        const script = if (writer != null and was_script and t.kind == .end_tag)
            b.current()
        else
            null;
        try b.consume(t);
        if (script) |id| try b.runParserScript(id, writer.?);
    }
    _ = try b.ensureHead();
    if (!b.framesetDocument()) _ = try b.ensureBody();
    if (b.detailed and b.has_selected_content) try b.materializeSelectedContent();
    return b;
}

const Builder = struct {
    a: Allocator,
    limits: Limits,
    scanner: token.Tokenizer,
    nodes: std.ArrayList(Node) = .empty,
    open: std.ArrayList(Id) = .empty,
    active: std.ArrayList(Id) = .empty,
    detached_formatting_boundary: ?usize = null,
    phase: Phase = .before_head,
    html: Id = 0,
    document_root: ?Id = null,
    head: ?Id = null,
    body: ?Id = null,
    frameset_ok: bool = true,
    text_policy: TextPolicy = .standard,
    document_mode: DocumentMode = .quirks,
    doctype: ?token.Doctype = null,
    leading_metadata_before_doctype: usize = 0,
    doctype_allowed: bool = true,
    form: ?Id = null,
    strip_initial_lf: ?Id = null,
    detailed: bool = false,
    has_selected_content: bool = false,
    retain_comments: bool = false,
    retain_instructions: bool = false,
    parser_scripting: ParserScripting = .disabled,
    authored_html_start: bool = false,
    temporary_head: bool = false,
    document_after_html: bool = false,
    leading_comments: std.ArrayList(Id) = .empty,
    trailing_comments: std.ArrayList(Id) = .empty,
    fragment: bool = false,
    attribute_tokens: usize = 0,
    has_script_writer: bool = false,
    retain_form_hints: bool = true,
    form_index: live_form.Index = .{},
    form_observation: bool = false,
    parser_scripts_run: usize = 0,
    parser_input: parser_input.Input = .{ .current_len = 0 },
    parser_mutations: u8 = 0,
    parser_mutation_bytes: usize = 0,

    fn chargeScriptMutation(self: *Builder, bytes: usize) !void {
        if (self.parser_mutations == 64 or bytes > 16 * 1024 - self.parser_mutation_bytes) return error.ParserMutationLimit;
        self.parser_mutations += 1;
        self.parser_mutation_bytes += bytes;
    }

    fn runParserScript(self: *Builder, id: Id, execution: ScriptMode) !void {
        const script = self.nodes.items[id];
        if (script.ns != .html or !eq(script.value, "script")) return error.UnsupportedParserScript;
        if (self.findOpen("template") != null) return;
        const source = if (script.first) |child| content: {
            const text = self.nodes.items[child];
            if (text.kind != .text or text.next != null) return error.UnsupportedParserScript;
            break :content text.value;
        } else "";
        if (source.len == 0) {
            const has_src = for (script.attributes) |attr| {
                if (attr.namespace == null and eq(attr.name, "src")) break true;
            } else false;
            if (!has_src) return;
        }
        switch (try parserScriptKind(script.attributes)) {
            .inert_data => return,
            .classic_inline => {},
        }
        if (self.parser_scripts_run == parser_input.max_scripts) return error.ParserScriptLimit;
        self.parser_scripts_run += 1;
        const inserted = switch (execution) {
            .tree => |executor| return executor.run(executor.ctx, source, .{ .builder = self }),
            .writes => |writer| try writer.run(writer.ctx, source),
        };
        self.scanner.source = try self.parser_input.splice(self.a, self.scanner.source, self.scanner.pos, inserted, self.limits.bytes);
    }

    fn deinit(self: *Builder) void {
        self.form_index.deinit(self.a);
        self.parser_input.deinit(self.a);
        self.nodes.deinit(self.a);
        self.open.deinit(self.a);
        self.active.deinit(self.a);
        self.leading_comments.deinit(self.a);
        self.trailing_comments.deinit(self.a);
    }

    fn setAuthored(self: *Builder, id: Id, t: token.Token, mark_origin: bool) !void {
        if ((!self.detailed and !formatting(t.value) and !one(t.value, &.{ "input", "annotation-xml" })) or t.start_tag == null) return;
        const n = &self.nodes.items[id];
        if (mark_origin and n.origin == .implied) {
            n.origin = .authored;
            n.start_tag = t.start_tag;
        }
        var i: usize = 0;
        const bytes = t.attributes;
        var added: std.ArrayList(Attribute) = .empty;
        defer added.deinit(self.a);
        while (i < bytes.len) {
            while (i < bytes.len and (token.whitespace(bytes[i]) or bytes[i] == '/')) i += 1;
            if (i == bytes.len) break;
            self.attribute_tokens += 1;
            if (self.attribute_tokens > 4096) return error.AttributeLimit;
            const name_start = i;
            i += 1;
            while (i < bytes.len and !token.whitespace(bytes[i]) and bytes[i] != '/' and bytes[i] != '=') i += 1;
            const name_end = i;
            while (i < bytes.len and token.whitespace(bytes[i])) i += 1;
            var value_span: ?Span = null;
            var raw_value: []const u8 = "";
            if (i < bytes.len and bytes[i] == '=') {
                i += 1;
                while (i < bytes.len and token.whitespace(bytes[i])) i += 1;
                const quote: ?u8 = if (i < bytes.len and (bytes[i] == 0x22 or bytes[i] == 0x27)) bytes[i] else null;
                if (quote != null) i += 1;
                const begin = i;
                while (i < bytes.len) : (i += 1) {
                    if (quote) |q| {
                        if (bytes[i] == q) break;
                    } else if (token.whitespace(bytes[i])) break;
                }
                raw_value = bytes[begin..i];
                value_span = .{ .start = t.attributes_start + begin, .end = t.attributes_start + i };
                if (quote != null and i < bytes.len) i += 1;
            }
            var duplicate = false;
            const raw_name = bytes[name_start..name_end];
            const normalized_name = try std.ascii.allocLowerString(self.a, raw_name);
            const full_name = if (n.ns == .svg) svgAttribute(normalized_name) else if (n.ns == .math and eq(normalized_name, "definitionurl")) "definitionURL" else normalized_name;
            for (n.attributes) |old| {
                if (std.mem.eql(u8, old.name, full_name)) {
                    duplicate = true;
                    break;
                }
            }
            if (duplicate) continue;
            for (added.items) |old| {
                if (std.mem.eql(u8, old.name, full_name)) {
                    duplicate = true;
                    break;
                }
            }
            if (duplicate) continue;
            if (n.attributes.len + added.items.len == 128) return error.AttributeLimit;
            const attr_local, const attr_ns = qualifiedAttribute(full_name, n.ns);
            try added.append(self.a, .{
                .name = full_name,
                .local_name = attr_local,
                .namespace = attr_ns,
                .value = try refs.decode(self.a, raw_value, .attribute),
                .name_span = .{ .start = t.attributes_start + name_start, .end = t.attributes_start + name_end },
                .value_span = value_span,
            });
        }
        if (added.items.len != 0) {
            const merged = try self.a.alloc(Attribute, n.attributes.len + added.items.len);
            @memcpy(merged[0..n.attributes.len], n.attributes);
            @memcpy(merged[n.attributes.len..], added.items);
            n.attributes = merged;
        }
    }

    fn kind(self: *const Builder, id: Id) []const u8 {
        return self.nodes.items[id].value;
    }
    fn current(self: *const Builder) Id {
        return self.open.items[self.open.items.len - 1];
    }

    fn insert(self: *Builder, parent: ?Id, before: ?Id, typ: dom.Kind, value: []const u8, ns: Namespace) !Id {
        if (self.nodes.items.len >= self.limits.nodes) return error.NodeLimit;
        const id: Id = @intCast(self.nodes.items.len);
        self.form_index.invalidate();
        try self.nodes.append(self.a, .{ .kind = typ, .value = value, .ns = ns, .parent = parent, .next = before });
        const p = parent orelse return id;
        const previous = if (before) |sibling| self.nodes.items[sibling].previous else self.nodes.items[p].last;
        self.nodes.items[id].previous = previous;
        if (previous) |sibling| self.nodes.items[sibling].next = id else self.nodes.items[p].first = id;
        if (before) |sibling| self.nodes.items[sibling].previous = id else self.nodes.items[p].last = id;
        return id;
    }

    // Live provenance is versioned against the actual moved subtree. The
    // scan is linear in that subtree and is charged to the existing script
    // mutation budget before any revision or linked-tree effect is visible.
    fn chargeTreeScriptMove(self: *Builder, id: Id) !void {
        if (!self.form_observation) return self.chargeScriptMutation(0);
        const limit = 16 * 1024 - self.parser_mutation_bytes;
        var count: usize = 0;
        var cursor: ?Id = id;
        while (cursor) |n| : (cursor = self.nextDescendant(id, n, false)) {
            if (count == limit) return error.ParserMutationLimit;
            count += 1;
        }
        try self.chargeScriptMutation(count);
        cursor = id;
        while (cursor) |n| : (cursor = self.nextDescendant(id, n, false))
            self.nodes.items[n].form_move_epoch = self.parser_mutations;
    }

    fn detach(self: *Builder, id: Id) void {
        self.form_index.invalidate();
        const n = self.nodes.items[id];
        if (n.parent) |parent| {
            if (n.previous) |prev| self.nodes.items[prev].next = n.next else self.nodes.items[parent].first = n.next;
            if (n.next) |next| self.nodes.items[next].previous = n.previous else self.nodes.items[parent].last = n.previous;
        }
        self.nodes.items[id].parent = null;
        self.nodes.items[id].previous = null;
        self.nodes.items[id].next = null;
    }

    fn move(self: *Builder, id: Id, parent: Id, before: ?Id) !void {
        if (before == id) return;
        var ancestor: ?Id = parent;
        while (ancestor) |a| : (ancestor = self.nodes.items[a].parent) {
            if (a == id) return error.InvalidTree;
        }
        if (before) |sibling| if (self.nodes.items[sibling].parent != parent) return error.InvalidTree;
        self.detach(id);
        const previous = if (before) |sibling| self.nodes.items[sibling].previous else self.nodes.items[parent].last;
        self.nodes.items[id].parent = parent;
        self.nodes.items[id].previous = previous;
        self.nodes.items[id].next = before;
        if (previous) |sibling| self.nodes.items[sibling].next = id else self.nodes.items[parent].first = id;
        if (before) |sibling| self.nodes.items[sibling].previous = id else self.nodes.items[parent].last = id;
    }

    fn cloneFormatting(self: *Builder, old: Id) !Id {
        const n = self.nodes.items[old];
        const id = try self.insert(null, null, .element, n.value, n.ns);
        self.nodes.items[id].origin = .reconstructed;
        self.nodes.items[id].attributes = n.formatting_attrs;
        self.nodes.items[id].formatting_attrs = n.formatting_attrs;
        return id;
    }

    // Non-fragment adoption-agency processing. Linked DOM order and
    // open-element order are deliberately independent while nodes are moved.
    fn adopt(self: *Builder, name: []const u8) !bool {
        if (self.open.items.len > 1 and eq(self.kind(self.current()), name) and std.mem.indexOfScalar(Id, self.active.items, self.current()) == null) {
            _ = self.open.pop();
            return true;
        }
        for (0..8) |_| {
            var at = self.active.items.len;
            const boundary = self.activeBoundary();
            while (at > boundary) {
                at -= 1;
                if (eq(self.kind(self.active.items[at]), name)) break;
            } else return false;
            const format_id = self.active.items[at];
            const first = std.mem.indexOfScalar(Id, self.open.items, format_id) orelse {
                _ = self.active.orderedRemove(at);
                return true;
            };
            if (first == 0 or !self.inOrdinaryScope(format_id)) return true;
            var next = first + 1;
            while (next < self.open.items.len and !special(self.nodes.items[self.open.items[next]])) : (next += 1) {}
            if (next == self.open.items.len) {
                self.open.shrinkRetainingCapacity(first);
                _ = self.active.orderedRemove(at);
                return true;
            }
            const furthest = self.open.items[next];
            const common = self.open.items[first - 1];
            var last = furthest;
            var bookmark = at;
            var bookmark_moved = false;
            var steps: usize = 0;
            while (next > first + 1) {
                next -= 1;
                steps += 1;
                const node_id = self.open.items[next];
                var active_at = std.mem.indexOfScalar(Id, self.active.items, node_id);
                if (steps > 3) {
                    if (active_at) |remove_at| {
                        _ = self.active.orderedRemove(remove_at);
                        if (remove_at < bookmark) bookmark -= 1;
                        active_at = null;
                    }
                }
                const replace_at = active_at orelse {
                    _ = self.open.orderedRemove(next);
                    continue;
                };
                const replacement = try self.cloneFormatting(node_id);
                self.active.items[replace_at] = replacement;
                self.open.items[next] = replacement;
                if (!bookmark_moved) {
                    bookmark = replace_at + 1;
                    bookmark_moved = true;
                }
                try self.move(last, replacement, null);
                last = replacement;
            }
            const parent, const before = if (tableRelated(self.kind(common))) self.foster() else .{ common, null };
            if (parent) |container| try self.move(last, container, before);
            const replacement = try self.cloneFormatting(format_id);
            while (self.nodes.items[furthest].first) |child| try self.move(child, replacement, null);
            try self.move(replacement, furthest, null);
            const old_bookmark = std.mem.indexOfScalar(Id, self.active.items, format_id) orelse return error.InvalidTree;
            _ = self.active.orderedRemove(old_bookmark);
            if (old_bookmark < bookmark) bookmark -= 1;
            try self.active.insert(self.a, bookmark, replacement);
            _ = self.open.orderedRemove(first);
            const furthest_at = std.mem.indexOfScalar(Id, self.open.items, furthest) orelse return error.InvalidTree;
            try self.open.insert(self.a, furthest_at + 1, replacement);
        }
        return true;
    }

    fn addFormatting(self: *Builder, id: Id) !void {
        var count: usize = 0;
        var first: ?usize = null;
        self.nodes.items[id].formatting_attrs = self.nodes.items[id].attributes;
        const n = self.nodes.items[id];
        for (self.active.items[self.activeBoundary()..], self.activeBoundary()..) |old_id, at| {
            const old = self.nodes.items[old_id];
            if (n.ns != old.ns or !eq(n.value, old.value) or !sameAttributes(n.formatting_attrs, old.formatting_attrs)) continue;
            if (first == null) first = at;
            count += 1;
        }
        if (count >= 3) _ = self.active.orderedRemove(first.?);
        if (self.active.items.len >= self.limits.depth) return error.DepthLimit;
        try self.active.append(self.a, id);
    }

    fn push(self: *Builder, id: Id) !void {
        if (self.open.items.len >= self.limits.depth) return error.DepthLimit;
        try self.open.append(self.a, id);
    }
    fn ensureHead(self: *Builder) !Id {
        if (self.head) |id| return id;
        const id = try self.insert(self.html, self.body, .element, "head", .html);
        self.head = id;
        return id;
    }
    fn ensureBody(self: *Builder) !Id {
        if (self.body) |id| return id;
        _ = try self.ensureHead();
        const id = try self.insert(self.html, null, .element, "body", .html);
        self.body = id;
        return id;
    }
    fn startBody(self: *Builder) !void {
        self.phase = .body;
        self.open.shrinkRetainingCapacity(1);
        try self.push(try self.ensureBody());
    }

    fn framesetDocument(self: *const Builder) bool {
        return switch (self.phase) {
            .frameset, .after_frameset, .after_after_frameset => true,
            else => false,
        };
    }

    // The legacy frameset modes affect tree shape only. They never load a
    // browsing context or run script in this standalone parser.
    // https://html.spec.whatwg.org/multipage/parsing.html#parsing-main-inframeset
    fn consumeFrameset(self: *Builder, t: token.Token) !void {
        if (eq(self.kind(self.current()), "noframes")) {
            if (t.kind == .end_tag) return self.end(t.value);
            if (t.kind == .text) return self.addText(t);
            return;
        }
        switch (t.kind) {
            .processing_instruction => unreachable,
            .doctype => {},
            .comment => if (self.phase != .after_after_frameset) self.comment(),
            .text => {
                const decoded = try refs.decode(self.a, t.value, .data);
                // The tokenizer emits chunks; the insertion mode accepts
                // only the ASCII whitespace characters within each chunk.
                var spaces: std.ArrayList(u8) = .empty;
                defer spaces.deinit(self.a);
                for (decoded) |byte| if (token.whitespace(byte)) try spaces.append(self.a, byte);
                if (spaces.items.len != 0) {
                    const kept = try self.a.dupe(u8, spaces.items);
                    try self.addText(.{ .kind = .text, .value = kept, .mode = .rawtext });
                }
            },
            .start_tag => {
                if (eq(t.value, "html")) return self.setAuthored(self.html, t, false);
                if (eq(t.value, "noframes")) return self.start(t);
                if (self.phase == .frameset and one(t.value, &.{ "frameset", "frame" })) return self.start(t);
            },
            .end_tag => {
                if (self.phase == .frameset and eq(t.value, "frameset") and self.current() != self.html) {
                    _ = self.open.pop();
                    if (self.current() == self.html) self.phase = .after_frameset;
                } else if (self.phase == .after_frameset and eq(t.value, "html")) {
                    self.phase = .after_after_frameset;
                }
            },
        }
    }

    fn consume(self: *Builder, input: token.Token) anyerror!void {
        var t = input;
        // After-head metadata is attached to a temporary head stack entry.
        // A following token must not accidentally inherit the head phase
        // once the raw-text or template subtree has closed.
        self.restoreAfterHead();
        // In "in body", PRE/LISTING suppress only a linefeed in the next
        // token. Real metadata is a token even when the projection omits it.
        // Missing-name </> is an internal no-token marker; leave it pending.
        switch (t.kind) {
            .doctype, .processing_instruction => self.strip_initial_lf = null,
            .comment => if (t.creates_node) {
                self.strip_initial_lf = null;
            },
            else => {},
        }
        if (t.kind == .processing_instruction) {
            if (self.retain_instructions) return self.retainMetadata(t.value, t.processing_target);
            // Omitted from other projections, but continues to delimit
            // adjacent character nodes just like an omitted comment.
            if (self.phase != .before_head and self.phase != .after_body and self.phase != .after_after_frameset) self.comment();
            return;
        }
        if (t.kind == .comment) {
            if (!t.creates_node) return;
            if (self.retain_comments) return self.retainMetadata(t.value, null);
        }
        if (self.parser_scripting == .disabled and self.phase == .head and self.inHeadNoscript()) {
            // In this inert builder scripting is disabled. Head noscript
            // permits only the head metadata subset; unsupported starts
            // are reprocessed after the noscript is implicitly closed.
            switch (t.kind) {
                .processing_instruction => unreachable,
                .doctype => return,
                .comment => return self.comment(),
                .text => {
                    const value = try refs.decode(self.a, t.value, .data);
                    const tail = std.mem.trimStart(u8, value, " \t\r\n\x0c");
                    const prefix_len = value.len - tail.len;
                    if (prefix_len != 0) try self.addDecodedText(value[0..prefix_len], .data);
                    if (tail.len == 0) return;
                    // The remaining run begins with a nonspace character,
                    // so both in-head and after-head immediately imply body.
                    try self.startBody();
                    return self.addDecodedText(tail, .data);
                },
                .start_tag => {
                    if (eq(t.value, "html")) return self.setAuthored(self.html, t, false);
                    if (one(t.value, &.{ "basefont", "bgsound", "link", "meta", "noframes", "style" })) return self.start(t);
                    if (one(t.value, &.{ "head", "noscript" })) return;
                },
                .end_tag => {
                    if (eq(t.value, "noscript")) {
                        _ = self.open.pop();
                        return;
                    }
                    if (!eq(t.value, "br")) return;
                },
            }
            _ = self.open.pop();
            return self.consume(t);
        }
        if (t.kind == .text and t.mode == .data and (self.phase == .before_head or
            self.phase == .after_head or self.phase == .head and self.current() == self.head.?))
        {
            // These insertion modes act on *character tokens*, not
            // tokenizer spelling; a whitespace reference stays in phase.
            const count = refs.dataWhitespacePrefix(t.value);
            if (count != 0) {
                if (self.phase != .before_head) {
                    var prefix = t;
                    prefix.value = t.value[0..count];
                    try self.addText(prefix);
                }
                t.value = t.value[count..];
                if (t.value.len == 0) return;
            }
        }
        if (self.currentNs() == .html) {
            if (self.virtualTemplate()) |at| {
                // A template mode is suspended while consuming the actual
                // text element. Do not apply its initial end-tag rejection
                // to the tokenizer-confirmed close of an inert script/title.
                if (t.closes_text_state and at + 1 < self.open.items.len and eq(t.value, self.kind(self.current())))
                    return self.end(t.value);
                const mode = self.nodes.items[self.open.items[at]].template_mode;
                if (mode == .initial and t.kind == .end_tag and !eq(t.value, "template")) return;
                if (mode == .column) {
                    switch (t.kind) {
                        .text => {
                            // The scanner produces chunks but this mode
                            // consumes character tokens individually.
                            // Keep whitespace anywhere in the decoded chunk,
                            // including whitespace from character references.
                            const decoded = try refs.decode(self.a, t.value, .data);
                            var kept: usize = 0;
                            for (decoded) |byte| {
                                if (!token.whitespace(byte)) continue;
                                decoded[kept] = byte;
                                kept += 1;
                            }
                            return self.addDecodedText(decoded[0..kept], .data);
                        },
                        .start_tag => if (!one(t.value, &.{ "col", "template", "html" })) return,
                        .end_tag => if (!eq(t.value, "template")) return,
                        else => {},
                    }
                }
            }
        }
        // The head/body insertion phases apply only at the corresponding
        // container, never while a raw-text or template subtree is open.
        switch (self.phase) {
            .before_head => {
                if (t.kind == .doctype) {
                    if (self.doctype_allowed) {
                        self.doctype = t.doctype;
                        self.document_mode = doctypeMode(t.doctype);
                        self.leading_metadata_before_doctype = self.leading_comments.items.len;
                    }
                    self.doctype_allowed = false;
                    return;
                }
                if (t.kind == .comment or t.kind == .text and whitespace(t.value)) return;
                self.doctype_allowed = false;
                if (t.kind == .end_tag and !one(t.value, &.{ "head", "body", "html", "br" })) return;
                if (t.kind == .start_tag and eq(t.value, "html")) {
                    self.authored_html_start = true;
                    return self.setAuthored(self.html, t, true);
                }
                self.phase = .head;
                try self.push(try self.ensureHead());
                if (t.kind == .start_tag and eq(t.value, "head")) return self.setAuthored(self.head.?, t, true);
                return self.consume(t);
            },
            .head => if (self.current() == self.head.?) {
                switch (t.kind) {
                    .processing_instruction => unreachable,
                    .doctype => return,
                    .comment => return self.comment(),
                    .text => if (whitespace(t.value)) return self.addText(t),
                    .start_tag => {
                        if (eq(t.value, "html")) return self.setAuthored(self.html, t, false);
                        if (eq(t.value, "head")) return;
                        if (one(t.value, &.{ "base", "basefont", "bgsound", "link", "meta", "title", "style", "script", "noscript", "noframes", "template" })) return self.start(t);
                    },
                    .end_tag => {
                        if (!one(t.value, &.{ "head", "body", "html", "br" })) return;
                    },
                }
                self.open.shrinkRetainingCapacity(1);
                self.phase = .after_head;
                if (t.kind == .end_tag and eq(t.value, "head")) return;
                return self.consume(t);
            },
            .after_head => {
                if (t.kind == .doctype) return;
                if (t.kind == .comment) return self.comment();
                if (t.kind == .text and whitespace(t.value)) return self.addText(t);
                if (t.kind == .start_tag and eq(t.value, "html")) return self.setAuthored(self.html, t, false);
                if (t.kind == .start_tag and eq(t.value, "head")) return;
                if (t.kind == .end_tag and !one(t.value, &.{ "body", "html", "br" })) return;
                if (t.kind == .start_tag and one(t.value, &.{ "base", "basefont", "bgsound", "link", "meta", "noframes", "script", "style", "template", "title" })) {
                    self.phase = .head;
                    self.temporary_head = true;
                    try self.push(try self.ensureHead());
                    try self.start(t);
                    self.restoreAfterHead();
                    return;
                }
                if (t.kind == .start_tag and eq(t.value, "frameset")) {
                    self.phase = .frameset;
                    return self.start(t);
                }
                try self.startBody();
                if (t.kind == .start_tag and eq(t.value, "body")) {
                    self.frameset_ok = false;
                    return self.setAuthored(self.body.?, t, true);
                }
                return self.consume(t);
            },
            .after_body => {
                if (t.kind == .end_tag and eq(t.value, "html")) {
                    if (!self.fragment) self.document_after_html = true;
                    return;
                }
                if (t.kind == .comment or t.kind == .doctype) return;
                // The start tag is handled by the in-body rules without
                // leaving this phase or relocating trailing metadata.
                if (t.kind == .start_tag and eq(t.value, "html")) return self.setAuthored(self.html, t, false);
                if (t.kind == .text and t.mode == .data) {
                    const prefix = refs.dataWhitespacePrefix(t.value);
                    if (prefix != 0) {
                        var space = t;
                        space.value = t.value[0..prefix];
                        // These emitted whitespace characters use in-body
                        // reconstruction, but do not reset insertion mode.
                        {
                            self.phase = .body;
                            defer self.phase = .after_body;
                            try self.addText(space);
                        }
                        t.value = t.value[prefix..];
                        if (t.value.len == 0) return;
                    }
                }
                self.document_after_html = false;
                self.phase = .body;
                return self.consume(t);
            },
            .body => {},
            .frameset, .after_frameset, .after_after_frameset => return self.consumeFrameset(t),
        }
        return switch (t.kind) {
            .processing_instruction => unreachable,
            .doctype => {},
            .comment => self.comment(),
            .text => self.addText(t),
            .start_tag => self.start(t),
            .end_tag => self.end(t.value),
        };
    }

    fn restoreAfterHead(self: *Builder) void {
        if (!self.temporary_head or self.current() != self.head.?) return;
        self.open.shrinkRetainingCapacity(1);
        self.temporary_head = false;
        self.phase = .after_head;
    }

    fn inHeadNoscript(self: *const Builder) bool {
        const head = self.head orelse return false;
        const node = self.nodes.items[self.current()];
        return node.ns == .html and node.parent == head and eq(node.value, "noscript");
    }

    fn retainMetadata(self: *Builder, raw: []const u8, target: ?[]const u8) !void {
        const value = try normalizeMetadata(self.a, raw);
        const leading = self.phase == .before_head and !self.authored_html_start;
        const trailing = self.phase == .after_after_frameset or
            (self.phase == .after_body and self.document_after_html);
        const parent = if (leading or trailing) null else if (self.phase == .after_body) self.html else self.current();
        const id = try self.insert(parent, null, .text, value, .html);
        self.nodes.items[id].is_comment = target == null;
        self.nodes.items[id].processing_target = target;
        if (leading) try self.leading_comments.append(self.a, id);
        if (trailing) try self.trailing_comments.append(self.a, id);
    }

    fn normalizeMetadata(a: Allocator, raw: []const u8) ![]const u8 {
        if (std.mem.indexOfAny(u8, raw, "\r\x00") == null) return raw;
        var normalized: std.ArrayList(u8) = .empty;
        errdefer normalized.deinit(a);
        var i: usize = 0;
        while (i < raw.len) : (i += 1) {
            switch (raw[i]) {
                0 => try normalized.appendSlice(a, "\xef\xbf\xbd"),
                '\r' => {
                    try normalized.append(a, '\n');
                    if (i + 1 < raw.len and raw[i + 1] == '\n') i += 1;
                },
                else => try normalized.append(a, raw[i]),
            }
        }
        return normalized.toOwnedSlice(a);
    }

    fn comment(self: *Builder) void {
        self.nodes.items[self.current()].separate = true;
    }

    fn formatting(name: []const u8) bool {
        return one(name, &.{ "a", "b", "big", "code", "em", "font", "i", "nobr", "s", "small", "strike", "strong", "tt", "u" });
    }

    fn reconstruct(self: *Builder) !void {
        const boundary = self.activeBoundary();
        if (self.active.items.len == boundary or self.currentNs() != .html) return;
        // Formatting elements after a pop remain active until their explicit
        // end tag; recreate inactive suffix in insertion order.
        var start_at = self.active.items.len;
        while (start_at > boundary) : (start_at -= 1) {
            if (std.mem.indexOfScalar(Id, self.open.items, self.active.items[start_at - 1]) != null) break;
        }
        while (start_at < self.active.items.len) : (start_at += 1) {
            const old = self.active.items[start_at];
            const p, const before = if (self.inTable()) self.foster() else .{ self.current(), null };
            const fresh = try self.insert(p, before, .element, self.kind(old), .html);
            self.nodes.items[fresh].origin = .reconstructed;
            const attrs = self.nodes.items[old].formatting_attrs;
            self.nodes.items[fresh].attributes = attrs;
            self.nodes.items[fresh].formatting_attrs = attrs;
            try self.push(fresh);
            self.active.items[start_at] = fresh;
        }
    }

    fn activeBoundary(self: *const Builder) usize {
        var i = self.open.items.len;
        while (i != 0) {
            i -= 1;
            if (self.nodes.items[self.open.items[i]].formatting_boundary) |boundary|
                return @max(boundary, self.detached_formatting_boundary orelse 0);
        }
        return self.detached_formatting_boundary orelse 0;
    }

    fn currentNs(self: *const Builder) Namespace {
        const id = self.current();
        const node = self.nodes.items[id];
        if (foreignScopeFence(node) and !eq(node.value, "annotation-xml")) return .html;
        if (node.ns == .math and eq(node.value, "annotation-xml")) {
            for (node.attributes) |attr| {
                if (eq(attr.name, "encoding") and one(attr.value, &.{ "text/html", "application/xhtml+xml" })) return .html;
            }
        }
        return node.ns;
    }

    fn clearFormattingTo(self: *Builder, boundary: usize) void {
        self.active.shrinkRetainingCapacity(boundary);
        if (self.detached_formatting_boundary) |prior| {
            if (prior >= boundary) self.detached_formatting_boundary = null;
        }
    }

    fn popThrough(self: *Builder, index: usize) void {
        // A fragment context is synthetic and cannot be removed by a token.
        const at = if (self.fragment) @max(1, index) else index;
        for (self.open.items[at..]) |id| {
            const node = self.nodes.items[id];
            if (node.formatting_boundary) |boundary| {
                if (one(node.value, &.{ "applet", "marquee", "object" })) {
                    // An unrelated stack-pop (e.g. ending a table) does not
                    // clear the formatting marker for a fostered element.
                    self.detached_formatting_boundary = @max(boundary, self.detached_formatting_boundary orelse 0);
                } else {
                    self.clearFormattingTo(boundary);
                    break;
                }
            }
        }
        self.open.shrinkRetainingCapacity(at);
    }

    fn tableContext(self: *Builder, name: []const u8) !void {
        if (!one(name, &.{ "caption", "col", "colgroup", "table", "tbody", "td", "tfoot", "th", "thead", "tr" })) return;
        const real_table = self.findOpen("table");
        const table = real_table orelse self.virtualTemplateTable() orelse return;
        if (self.findOpen("select")) |select| {
            if (select > table) self.popThrough(select);
        }

        var context = self.open.items.len;
        while (context > table) {
            context -= 1;
            const n = self.nodes.items[self.open.items[context]];
            if (n.ns == .html and one(n.value, &.{ "table", "tbody", "thead", "tfoot", "tr", "td", "th", "caption", "colgroup" })) break;
        }
        const current_name = self.kind(self.open.items[context]);
        const inside_cell = one(current_name, &.{ "td", "th", "caption" });
        if (eq(name, "table")) {
            if (real_table != null and !inside_cell) self.popThrough(table);
            return;
        }

        const target = if (one(name, &.{ "caption", "colgroup", "tbody", "thead", "tfoot" }))
            table
        else if (eq(name, "col"))
            if (eq(current_name, "colgroup")) context else table
        else blk: {
            var index = context;
            while (index > table) : (index -= 1) {
                const value = self.kind(self.open.items[index]);
                if (one(value, &.{ "tbody", "thead", "tfoot" }) or one(name, &.{ "td", "th" }) and eq(value, "tr")) break;
            }
            break :blk index;
        };

        // If formatting/content was fostered while a table insertion mode
        // remained active, clear those open frames before adding structure.
        self.popThrough(target + 1);
    }

    fn closeScoped(self: *Builder, names: []const []const u8, stop: []const []const u8) void {
        var i = self.open.items.len;
        while (i > 1) {
            i -= 1;
            const node = self.nodes.items[self.open.items[i]];
            if (node.ns == .html and one(node.value, names)) {
                self.popThrough(i);
                return;
            }
            if (foreignScopeFence(node) or node.ns == .html and one(node.value, stop)) return;
        }
    }

    fn findOpen(self: *const Builder, name: []const u8) ?usize {
        var i = self.open.items.len;
        while (i > 0) {
            i -= 1;
            const node = self.nodes.items[self.open.items[i]];
            if (node.ns != .html) continue;
            if (eq(node.value, name)) return i;
            if (eq(node.value, "template")) return null;
        }
        return null;
    }

    // A template fragment's unprojected context controls insertion mode,
    // but is not an authored template on the parser stack. Chromium uses
    // the form pointer until a *literal* template changes the scope.
    fn hasLiteralTemplate(self: *const Builder) bool {
        const at = self.findOpen("template") orelse return false;
        return !self.fragment or at != 0;
    }

    // The parser stores each template's persistent insertion mode on
    // the open template node; a nested template starts independently.
    fn virtualTemplate(self: *const Builder) ?usize {
        if (self.findOpen("table") != null) return null;
        // A template fragment context seeds the same initial template mode
        // as a literal template. It remains synthetic and cannot be popped.
        return self.findOpen("template");
    }

    fn virtualTemplateTable(self: *const Builder) ?usize {
        const at = self.virtualTemplate() orelse return null;
        return switch (self.nodes.items[self.open.items[at]].template_mode) {
            .table, .table_body, .row => at,
            else => null,
        };
    }

    fn acceptTemplateStart(self: *Builder, tag: []const u8) bool {
        const at = self.virtualTemplate() orelse return true;
        const id = self.open.items[at];
        const n = &self.nodes.items[id];
        if (n.template_mode == .initial) {
            if (one(tag, &.{ "base", "basefont", "bgsound", "link", "meta", "noframes", "script", "style", "template", "title" })) return true;
            n.template_mode = if (one(tag, &.{ "caption", "colgroup", "tbody", "tfoot", "thead" })) .table else if (eq(tag, "col")) .column else if (eq(tag, "tr")) .table_body else if (one(tag, &.{ "td", "th" })) .row else .body;
        }
        if (!one(tag, &.{ "caption", "col", "colgroup", "tbody", "td", "tfoot", "th", "thead", "tr" })) return true;
        // A virtual row/section cannot be closed by a token if there is
        // no real counterpart on the stack. Reprocess only admissible
        // structural tokens; ordinary body tokens still foster normally.
        if (n.template_mode == .body) return false;
        if (n.template_mode == .column) return eq(tag, "col");
        if (one(tag, &.{ "caption", "col", "colgroup", "tbody", "tfoot", "thead" })) {
            return n.template_mode == .table;
        }
        if (eq(tag, "tr") and n.template_mode == .row) return false;
        return true;
    }

    fn inTable(self: *const Builder) bool {
        const node = self.nodes.items[self.current()];
        return node.ns == .html and one(node.value, &.{ "table", "colgroup", "tbody", "tfoot", "thead", "tr" });
    }

    fn foster(self: *const Builder) struct { ?Id, ?Id } {
        if (self.findOpen("table")) |i| {
            const table = self.open.items[i];
            if (self.nodes.items[table].parent) |p| return .{ p, table };
            // An active table can be promoted to the document element by a
            // parser-blocking callback. The adjustment names the Document
            // before that table, where neither text nor another element can
            // attach. A new element still exists off-tree for stack bookkeeping.
            if (self.document_root == table) return .{ null, null };
            // A genuinely detached table has no parent: target the element
            // immediately before it on the parser stack, if any.
            if (i > 0 and self.has_script_writer) return .{ self.open.items[i - 1], null };
        }
        if (self.virtualTemplateTable()) |at| return .{ self.open.items[at], null };
        // Fragment parsing has an internal root standing in for the real
        // parser's HTML root; the context TABLE/section/TR is not a child
        // that fostered content can be placed before. Append to that root,
        // never to the unclosed row/section that triggered foster handling.
        // A real later template owns its own contents and must not escape.
        const root = self.nodes.items[self.html];
        if (self.fragment and root.ns == .html and tableRelated(root.value) and self.findOpen("template") == null)
            return .{ self.html, null };
        return .{ self.current(), null };
    }

    fn start(self: *Builder, t: token.Token) !void {
        self.strip_initial_lf = null;
        var name = t.value;
        const context = self.nodes.items[self.current()];
        var ns = self.currentNs();
        if (context.ns == .math) {
            if (one(context.value, &.{ "mi", "mo", "mn", "ms", "mtext" }) and one(name, &.{ "mglyph", "malignmark" }))
                ns = .math;
            if (eq(context.value, "annotation-xml") and eq(name, "svg")) ns = .html;
        }
        if (ns != .html and (foreignBreakout(name) or eq(name, "font") and t.hasAnyAttribute(&.{ "color", "face", "size" }))) {
            self.popForeignContent();
            ns = .html;
        }
        if (ns == .html) {
            // The in-body image alias reprocesses as an img start tag. Keep
            // the original token's spans and attributes, and do not rename SVG
            // image or pull it through foreign-content breakout.
            if (eq(name, "image")) name = "img";
            if (one(name, &.{ "html", "head", "body" })) {
                if (self.findOpen("template") != null) return;
                if (eq(name, "html")) return self.setAuthored(self.html, t, false);
                if (eq(name, "body")) if (self.body) |body| {
                    self.frameset_ok = false;
                    return self.setAuthored(body, t, false);
                };
                return;
            }
            const inside_template = self.findOpen("template") != null;
            if (eq(name, "frame") and (self.phase == .body or inside_template)) return;
            if (eq(name, "frameset") and inside_template) return;
            if (!self.acceptTemplateStart(name)) return;
            if (self.phase == .body and eq(name, "frameset")) {
                const body = self.body orelse return;
                if (!self.frameset_ok or self.open.items.len < 2 or self.open.items[1] != body or self.findOpen("template") != null) return;
                self.detach(body);
                self.body = null;
                self.popThrough(1);
                self.active.clearRetainingCapacity();
                self.detached_formatting_boundary = null;
                self.phase = .frameset;
            }
            if (self.phase == .body and one(name, &.{ "pre", "listing", "li", "dd", "dt", "button", "applet", "marquee", "object", "table", "area", "br", "embed", "img", "keygen", "wbr", "hr", "textarea", "xmp", "iframe", "select", "template" }))
                self.frameset_ok = false;
            if (eq(name, "form") and self.hasLiteralTemplate() and self.findOpen("table") != null and self.inTable()) {
                // In a literal table inside an HTML template, this element
                // stays with the table, but does not become the document's
                // active form or an open stack entry.
                try self.setAuthored(try self.insert(self.current(), null, .element, "form", .html), t, true);
                return;
            }
            if (eq(name, "form") and !self.hasLiteralTemplate()) {
                if (self.form != null) return;
                if (self.inTable() and !eq(self.kind(self.current()), "colgroup")) {
                    // In-table form insertion leaves the pointer set, but
                    // does not keep the form on the open-element stack.
                    const form = try self.insert(self.current(), null, .element, "form", .html);
                    try self.setAuthored(form, t, true);
                    self.form = form;
                    return;
                }
            }
            if (eq(name, "select")) {
                if (self.scopeIndex(&.{"select"}, .ordinary)) |at| {
                    self.popThrough(at);
                    return;
                }
            }
            if (eq(name, "input")) {
                // An authored select closes and the input uses its new
                // enclosing context. Pinned Chromium keeps an input directly
                // in a detached select fragment; WPT expects it discarded.
                if (self.scopeIndex(&.{"select"}, .ordinary)) |at| {
                    if (!self.fragment or at != 0) self.popThrough(at);
                }
            }
            const implicit_table = self.fragment and self.findOpen("table") == null and self.nodes.items[self.html].ns == .html and one(self.kind(self.html), &.{ "tbody", "thead", "tfoot", "tr", "caption", "td", "th", "colgroup" });
            if (self.fragment and eq(name, "table") and self.findOpen("table") == 0 and self.scopeIndex(&.{ "caption", "td", "th" }, .table) == null) return;
            if (implicit_table and one(name, &.{ "caption", "col", "colgroup", "tbody", "td", "tfoot", "th", "thead", "tr" })) {
                const root_name = self.kind(self.html);
                if ((one(root_name, &.{ "tbody", "thead", "tfoot" }) and one(name, &.{ "tr", "td", "th" })) or
                    (eq(root_name, "tr") and one(name, &.{ "td", "th" })) or
                    (eq(root_name, "colgroup") and eq(name, "col")))
                {
                    // A structural start is processed in the virtual root's
                    // insertion mode even after fostered nodes or a cell.
                    const row = if (one(name, &.{ "td", "th" })) self.findOpen("tr") else null;
                    self.popThrough(if (row) |index| index + 1 else 1);
                    if (one(root_name, &.{ "tbody", "thead", "tfoot" }) and one(name, &.{ "td", "th" }) and row == null) {
                        try self.push(try self.insert(self.current(), null, .element, "tr", .html));
                    }
                } else return;
            }
            if (!implicit_table and one(name, &.{ "caption", "col", "colgroup", "tbody", "td", "tfoot", "th", "thead", "tr" }) and self.findOpen("table") == null and self.findOpen("template") == null) return;
            try self.tableContext(name);

            if (one(name, &.{ "option", "optgroup" })) {
                if (self.open.items.len > 1 and eq(self.kind(self.current()), "option")) _ = self.open.pop();
                if (self.open.items.len > 1 and eq(name, "optgroup") and eq(self.kind(self.current()), "optgroup")) _ = self.open.pop();
            }

            // A run of columns directly under a table implies one colgroup.
            // Other content exits the column group, as in the tree builder's
            // separate in-column-group insertion mode.
            if (eq(self.kind(self.current()), "colgroup") and !one(name, &.{ "col", "template" })) {
                if (self.open.items.len == 1) return;
                _ = self.open.pop();
            }
            if (eq(name, "col") and (eq(self.kind(self.current()), "table") or
                (eq(self.kind(self.current()), "template") and self.virtualTemplateTable() != null)))
            {
                try self.push(try self.insert(self.current(), null, .element, "colgroup", .html));
            }

            if (self.phase == .body and eq(name, "input") and self.inTable()) {
                const id = try self.insert(null, null, .element, "input", .html);
                try self.setAuthored(id, t, true);
                // The hidden special case does not reconstruct active
                // formatting elements. Other inputs use normal in-body
                // reconstruction with the effective foster parent.
                if (self.inputIsHidden(id)) return self.move(id, self.current(), null);
                try self.reconstruct();
                const parent, const before = if (self.inTable()) self.foster() else .{ self.current(), null };
                if (parent) |container| try self.move(id, container, before);
                self.frameset_ok = false;
                return;
            }

            if (one(name, &.{ "li", "dt", "dd" })) self.closePreviousListItem(name);
            if (inBodyBlockStart(name) or one(name, &.{ "form", "h1", "h2", "h3", "h4", "h5", "h6", "hr", "li", "dd", "dt", "listing", "plaintext", "pre", "xmp" }) or eq(name, "table") and self.document_mode != .quirks) {
                if (self.scopeIndex(&.{"p"}, .button)) |at| self.closeImplied(at, "p");
            }
            if (eq(name, "hr")) {
                if (self.findOpen("select")) |select| {
                    // A fragment context SELECT establishes parsing context
                    // but is not itself an authored open element. HR uses
                    // ordinary in-body behavior there, unlike a real SELECT.
                    if ((!self.fragment or select != 0) and self.inOrdinaryScope(self.open.items[select]))
                        self.generateImpliedEndTags();
                }
            }
            if (eq(name, "button")) {
                if (self.scopeIndex(&.{"button"}, .ordinary)) |at| self.closeImplied(at, "");
            }
            if (self.open.items.len > 1 and one(name, &.{ "h1", "h2", "h3", "h4", "h5", "h6" }) and one(self.kind(self.current()), &.{ "h1", "h2", "h3", "h4", "h5", "h6" })) _ = self.open.pop();

            if (self.virtualTemplateTable()) |at| {
                const template = self.open.items[at];
                if (self.current() == template and one(name, &.{ "tr", "td", "th" })) {
                    const mode = self.nodes.items[template].template_mode;
                    if (mode == .table) try self.push(try self.insert(template, null, .element, "tbody", .html));
                    if (mode != .row and one(name, &.{ "td", "th" })) {
                        try self.push(try self.insert(self.current(), null, .element, "tr", .html));
                    }
                } else if (one(self.kind(self.current()), &.{ "tbody", "tfoot", "thead" }) and one(name, &.{ "td", "th" })) {
                    try self.push(try self.insert(self.current(), null, .element, "tr", .html));
                }
            }
            if (one(name, &.{ "tr", "td", "th" }) and self.findOpen("table") != null) {
                self.closeScoped(&.{ "td", "th" }, &.{ "tr", "table", "template" });
                if (eq(name, "tr")) self.closeScoped(&.{"tr"}, &.{ "table", "template" });
                if (eq(self.kind(self.current()), "table")) {
                    try self.push(try self.insert(self.current(), null, .element, "tbody", .html));
                }
                if (one(name, &.{ "td", "th" }) and one(self.kind(self.current()), &.{ "tbody", "thead", "tfoot" })) {
                    try self.push(try self.insert(self.current(), null, .element, "tr", .html));
                }
            } else if (one(name, &.{ "tbody", "thead", "tfoot" }) and self.findOpen("table") != null) {
                self.closeScoped(&.{ "tbody", "thead", "tfoot" }, &.{ "table", "template" });
            }
            const ruby_annotation = one(name, &.{ "rb", "rtc", "rp", "rt" });
            if (ruby_annotation) {
                if (self.findOpen("ruby")) |ruby| {
                    if (self.nodes.items[self.open.items[ruby]].ns == .html and self.inOrdinaryScope(self.open.items[ruby]))
                        self.generateImpliedEndTagsExcept(if (one(name, &.{ "rp", "rt" })) "rtc" else "");
                }
            }
            if (self.phase == .body and eq(name, "a")) try self.closePriorAnchor();
            if (self.phase == .body and !ruby_annotation and !self.isEnabledNoscript(name) and !inBodyBlockStart(name) and !one(name, &.{ "caption", "col", "colgroup", "dt", "dd", "form", "li", "listing", "plaintext", "pre", "base", "basefont", "bgsound", "link", "meta", "noframes", "script", "style", "title", "table", "tbody", "td", "template", "tfoot", "th", "thead", "tr" })) {
                try self.reconstruct();
            }
            if (self.phase == .body and eq(name, "nobr")) {
                if (self.findOpen("nobr")) |prior| {
                    if (self.inOrdinaryScope(self.open.items[prior])) {
                        if (!try self.adopt("nobr")) self.endAny("nobr");
                        try self.reconstruct();
                    }
                }
            }
            if (eq(name, "svg")) ns = .svg else if (eq(name, "math")) ns = .math;
        }
        const canonical = try std.ascii.allocLowerString(self.a, name);
        const adjusted = if (ns == .svg) svgName(canonical) else canonical;
        const table_place = self.currentNs() == .html and self.inTable() and !one(name, &.{ "tbody", "thead", "tfoot", "tr", "td", "th", "caption", "colgroup", "col", "style", "script", "template", "input" });
        const parent, const before = if (table_place) self.foster() else .{ self.current(), null };
        if (self.has_script_writer and ns == .svg and eq(name, "script") and self.findOpen("template") == null)
            return error.UnsupportedParserScript;
        const id = try self.insert(parent, before, .element, adjusted, ns);
        try self.setAuthored(id, t, true);
        if (ns == .html and eq(name, "selectedcontent")) self.has_selected_content = true;
        if (self.phase == .body and ns == .html and eq(name, "input") and !self.inputIsHidden(id)) self.frameset_ok = false;
        if (!self.fragment and self.retain_form_hints and self.form != null and ns == .html and
            forms.isControl(name) and !self.hasLiteralTemplate() and !hasAttribute(self.nodes.items[id], "form"))
        {
            self.nodes.items[id].parser_form_owner = self.form;
            self.nodes.items[id].form_hint_epoch = self.parser_mutations;
        }
        if (ns == .html and eq(name, "form") and !self.hasLiteralTemplate()) self.form = id;
        if (ns == .html and (token.isVoid(name) or one(name, &.{ "frame", "basefont", "bgsound", "keygen" })) or ns != .html and t.self_closing) return;
        try self.push(id);
        if (ns != .html) return;
        if (one(name, &.{ "template", "caption", "td", "th", "applet", "marquee", "object" })) self.nodes.items[id].formatting_boundary = self.active.items.len;
        if (formatting(name)) try self.addFormatting(id);
        if (one(name, &.{ "textarea", "pre", "listing" })) self.strip_initial_lf = id;
        if (token.htmlTextMode(name, self.parser_scripting == .enabled)) |mode| self.scanner.enterText(mode, name);
    }

    fn isEnabledNoscript(self: *const Builder, name: []const u8) bool {
        return self.parser_scripting == .enabled and eq(name, "noscript");
    }

    fn inputIsHidden(self: *const Builder, id: Id) bool {
        for (self.nodes.items[id].attributes) |attribute| {
            if (eq(attribute.name, "type")) return eq(attribute.value, "hidden");
        }
        return false;
    }

    fn popForeignContent(self: *Builder) void {
        while ((!self.fragment or self.open.items.len > 1) and self.currentNs() != .html) _ = self.open.pop();
    }

    fn inOrdinaryScope(self: *const Builder, target: Id) bool {
        var i = self.open.items.len;
        while (i != 0) {
            i -= 1;
            const id = self.open.items[i];
            if (id == target) return true;
            const n = self.nodes.items[id];
            if (n.ns == .html and one(n.value, &.{ "applet", "caption", "html", "table", "td", "th", "marquee", "object", "template" })) return false;
            if (foreignScopeFence(n)) return false;
        }
        return false;
    }

    fn generateImpliedEndTags(self: *Builder) void {
        self.generateImpliedEndTagsExcept("");
    }

    fn generateImpliedEndTagsExcept(self: *Builder, except: []const u8) void {
        while (self.open.items.len > 1) {
            const node = self.nodes.items[self.current()];
            if (node.ns != .html or eq(node.value, except) or !one(node.value, &.{ "dd", "dt", "li", "optgroup", "option", "p", "rb", "rp", "rt", "rtc" })) return;
            _ = self.open.pop();
        }
    }

    const Scope = enum { ordinary, button, list_item, table };

    fn scopeIndex(self: *const Builder, names: []const []const u8, scope: Scope) ?usize {
        var i = self.open.items.len;
        while (i != 0) {
            i -= 1;
            const node = self.nodes.items[self.open.items[i]];
            if (node.ns == .html and one(node.value, names) and (!self.fragment or i != 0)) return i;
            if (scope != .table and foreignScopeFence(node)) return null;
            if (node.ns != .html) continue;
            if (one(node.value, &.{ "html", "table", "template" })) return null;
            if (scope == .table) continue;
            if (one(node.value, &.{ "applet", "caption", "td", "th", "marquee", "object" })) return null;
            if (scope == .button and eq(node.value, "button")) return null;
            if (scope == .list_item and one(node.value, &.{ "ul", "ol" })) return null;
        }
        return null;
    }

    fn closeImplied(self: *Builder, at: usize, except: []const u8) void {
        self.generateImpliedEndTagsExcept(except);
        if (at < self.open.items.len) self.popThrough(at);
    }

    fn closePreviousListItem(self: *Builder, name: []const u8) void {
        var i = self.open.items.len;
        const candidates: []const []const u8 = if (eq(name, "li")) &.{"li"} else &.{ "dt", "dd" };
        while (i != 0) {
            i -= 1;
            const node = self.nodes.items[self.open.items[i]];
            if (node.ns == .html and one(node.value, candidates)) {
                self.closeImplied(i, node.value);
                return;
            }
            if (special(node) and !(node.ns == .html and one(node.value, &.{ "address", "div", "p" }))) return;
        }
    }

    fn closePriorAnchor(self: *Builder) !void {
        for (self.active.items[self.activeBoundary()..]) |id| {
            if (!eq(self.kind(id), "a")) continue;
            _ = try self.adopt("a");
            if (std.mem.indexOfScalar(Id, self.active.items, id)) |at| _ = self.active.orderedRemove(at);
            if (std.mem.indexOfScalar(Id, self.open.items, id)) |at| _ = self.open.orderedRemove(at);
            return;
        }
    }

    fn end(self: *Builder, name: []const u8) !void {
        self.strip_initial_lf = null;
        if (self.currentNs() != .html and one(name, &.{ "br", "p" })) self.popForeignContent();
        // In foreign content, match the foreign element itself before
        // encountering an HTML element that switches back to HTML rules.
        var foreign_at = self.open.items.len;
        while (foreign_at != 0) {
            foreign_at -= 1;
            const node = self.nodes.items[self.open.items[foreign_at]];
            if (node.ns == .html) break;
            if (eq(node.value, name) and (!self.fragment or foreign_at != 0)) {
                self.popThrough(foreign_at);
                return;
            }
        }
        if (self.phase == .body and one(name, &.{ "body", "html" })) {
            if (self.scopeIndex(&.{"body"}, .ordinary) != null and self.findOpen("template") == null) {
                self.phase = .after_body;
                self.document_after_html = eq(name, "html");
            }
            return;
        }
        if (eq(name, "form") and !self.hasLiteralTemplate()) {
            const id = self.form orelse return;
            self.form = null;
            if (!self.inOrdinaryScope(id)) return;
            self.generateImpliedEndTags();
            if (std.mem.indexOfScalar(Id, self.open.items, id)) |i| _ = self.open.orderedRemove(i);
            return;
        }
        if (eq(name, "br")) return self.start(.{ .kind = .start_tag, .value = "br" });
        if (eq(name, "p")) {
            if (self.scopeIndex(&.{"p"}, .button)) |i| {
                self.closeImplied(i, "p");
            } else {
                try self.start(.{ .kind = .start_tag, .value = "p" });
                if (self.scopeIndex(&.{"p"}, .button)) |i| self.closeImplied(i, "p");
            }
            return;
        }
        if (one(name, &.{ "table", "tbody", "tfoot", "thead", "tr", "td", "th", "caption" })) {
            if (self.scopeIndex(&.{name}, .table)) |i| self.popThrough(i);
            return;
        }
        if (eq(name, "template")) {
            if (self.findOpen(name)) |i| if (!self.fragment or i != 0) self.popThrough(i);
            return;
        }
        if (one(name, heading_elements)) {
            if (self.scopeIndex(heading_elements, .ordinary)) |i| self.closeImplied(i, "");
            return;
        }
        if (one(name, &.{ "applet", "marquee", "object" })) {
            if (self.scopeIndex(&.{name}, .ordinary)) |i| {
                const boundary = self.nodes.items[self.open.items[i]].formatting_boundary;
                self.closeImplied(i, "");
                if (boundary) |b| self.clearFormattingTo(@min(b, self.active.items.len));
            }
            return;
        }
        if (inBodyBlockStart(name) or one(name, &.{ "li", "dd", "dt", "button", "listing", "pre", "select", "form" })) {
            const scope: Scope = if (eq(name, "li")) .list_item else .ordinary;
            if (self.scopeIndex(&.{name}, scope)) |i| self.closeImplied(i, if (one(name, &.{ "li", "dd", "dt" })) name else "");
            return;
        }
        if (formatting(name)) {
            if (self.scopeIndex(&.{"select"}, .ordinary)) |select| {
                if (self.findOpen(name)) |formatter| {
                    // The pinned browser does not let formatting outside a
                    // select be ended from the select's contents.
                    if (formatter < select) return;
                }
            }
            if (try self.adopt(name)) return;
        }
        self.endAny(name);
    }

    fn endAny(self: *Builder, name: []const u8) void {
        // "Any other end tag" cannot cross a special element.
        var at = self.open.items.len;
        while (at > 1) {
            at -= 1;
            const node = self.nodes.items[self.open.items[at]];
            if (node.ns == .html and eq(node.value, name)) {
                self.closeImplied(at, name);
                return;
            }
            if (special(node)) return;
        }
    }

    fn addText(self: *Builder, t: token.Token) !void {
        const mode: refs.Mode = switch (t.mode) {
            .data => .data,
            .rcdata => .rcdata,
            .rawtext, .script, .plaintext => .raw_text,
        };
        // Chromium drops ordinary raw NUL in initial RCDATA fragment
        // state, not inside a real title/textarea element. A tag-open
        // reconsume has already converted the raw NUL to U+FFFD.
        if (self.text_policy == .chromium and self.currentNs() == .html and
            (t.mode == .data or (t.mode == .rcdata and self.fragment and self.current() == self.html)) and
            std.mem.indexOfScalar(u8, t.value, 0) != null)
        {
            return self.addDecodedText(try refs.decodeChromiumText(self.a, t.value, mode), t.mode);
        }
        if (t.mode == .data and std.mem.indexOfScalar(u8, t.value, 0) != null) {
            // HTML in-body processing ignores a literal NUL character token.
            // This includes text handled at an HTML integration boundary.
            const without_nulls = try refs.decodeDataIgnoringNulls(self.a, t.value);
            if (self.currentNs() == .html)
                return self.addDecodedText(without_nulls, t.mode);

            // The foreign rule inserts U+FFFD for a literal NUL but does not
            // clear frameset-ok for it. Separately authored/decoded U+FFFD
            // still clears the flag under the standard policy.
            const value = try refs.decode(self.a, t.value, mode);
            return self.addDecodedTextWithFramesetStatus(value, t.mode, inhibitsFrameset(without_nulls, self.text_policy));
        }
        return self.addDecodedText(try refs.decode(self.a, t.value, mode), t.mode);
    }

    fn addDecodedText(self: *Builder, raw: []const u8, text_mode: token.Mode) !void {
        return self.addDecodedTextWithFramesetStatus(raw, text_mode, null);
    }

    fn addDecodedTextWithFramesetStatus(self: *Builder, raw: []const u8, text_mode: token.Mode, nonspace_for_frameset: ?bool) !void {
        var value = raw;
        if (self.strip_initial_lf == self.current() and value.len > 0 and value[0] == '\n') value = value[1..];
        self.strip_initial_lf = null;
        if (value.len == 0) return;
        if (self.phase == .body and text_mode == .data and (nonspace_for_frameset orelse inhibitsFrameset(value, self.text_policy))) self.frameset_ok = false;
        if (text_mode == .data and self.currentNs() == .html and eq(self.kind(self.current()), "colgroup")) {
            // The tokenizer may emit many characters at once. The in-column-
            // group mode inserts each leading ASCII space here; the first
            // non-space pops the colgroup and is reprocessed in table mode.
            // Do this after reference decoding and input preprocessing.
            var prefix: usize = 0;
            while (prefix < value.len and token.whitespace(value[prefix])) : (prefix += 1) {}
            if (prefix != 0) try self.appendTextAt(self.current(), null, value[0..prefix]);
            if (prefix == value.len or self.open.items.len == 1) return;
            _ = self.open.pop();
            value = value[prefix..];
        }
        if (self.phase == .body and (text_mode == .data or text_mode == .plaintext) and (!self.inTable() or !whitespace(value))) try self.reconstruct();
        const parent, const before = if (self.inTable() and !whitespace(value)) self.foster() else .{ self.current(), null };
        if (parent) |container| try self.appendTextAt(container, before, value);
    }

    fn appendTextAt(self: *Builder, parent: Id, before: ?Id, value: []const u8) !void {
        const p = self.nodes.items[parent];
        const previous = if (before) |sibling| self.nodes.items[sibling].previous else p.last;
        if (!p.separate and previous != null and self.nodes.items[previous.?].kind == .text and !self.nodes.items[previous.?].is_comment and self.nodes.items[previous.?].processing_target == null) {
            const n = &self.nodes.items[previous.?];
            if (n.text.items.len == 0) try n.text.appendSlice(self.a, n.value);
            try n.text.appendSlice(self.a, value);
            n.value = n.text.items;
        } else {
            _ = try self.insert(parent, before, .text, value, .html);
        }
        self.nodes.items[parent].separate = false;
    }

    fn hasAttribute(n: Node, name: []const u8) bool {
        for (n.attributes) |a| if (eq(a.name, name)) return true;
        return false;
    }

    fn selectDefaultsToFirst(n: Node) bool {
        for (n.attributes) |attribute| {
            if (!eq(attribute.name, "size")) continue;
            var value = attribute.value;
            while (value.len > 0 and token.whitespace(value[0])) value = value[1..];
            if (value.len > 0 and value[0] == '+') value = value[1..];
            while (value.len > 0 and value[0] == '0') value = value[1..];
            if (value.len == 0 or !std.ascii.isDigit(value[0])) return true;
            // Only distinguish 0/default and 1 from 2+; the HTML non-negative
            // integer parser consumes a decimal prefix. No integer overflow.
            return value[0] == '1' and (value.len == 1 or !std.ascii.isDigit(value[1]));
        }
        return true;
    }

    fn nextDescendant(self: *const Builder, root: Id, id: Id, skip_children: bool) ?Id {
        if (!skip_children) if (self.nodes.items[id].first) |first| return first;
        var cursor = id;
        while (cursor != root) {
            const n = self.nodes.items[cursor];
            if (n.next) |next| return next;
            cursor = n.parent orelse return null;
        }
        return null;
    }

    fn cloneOptionBranch(self: *Builder, source: Id, parent: Id, depth: u16) !void {
        if (depth >= self.limits.depth) return error.DepthLimit;
        const n = self.nodes.items[source];
        if (n.kind == .element and
            ((n.ns != .math and eq(n.value, "script")) or
                (n.ns == .html and one(n.value, &.{ "frame", "iframe", "embed", "object" })))) return;
        const clone = try self.insert(parent, null, n.kind, n.value, n.ns);
        self.nodes.items[clone].origin = .reconstructed;
        self.nodes.items[clone].attributes = n.attributes;
        self.nodes.items[clone].is_comment = n.is_comment;
        self.nodes.items[clone].processing_target = n.processing_target;
        if (n.kind == .element and n.ns == .html and eq(n.value, "template")) return;
        var child = n.first;
        while (child) |id| : (child = self.nodes.items[id].next) try self.cloneOptionBranch(id, clone, depth + 1);
    }

    // Initial single-select document projection, not live DOM selectedness
    // or fragment parsing. Match pinned Chromium's no-selection behavior:
    // retain authored selectedcontent when there is no selected option.
    // Multiple selects are deliberately left untouched by this profile.
    fn materializeSelectedContent(self: *Builder) !void {
        const original_count = self.nodes.items.len;
        const OptionCache = union(enum) { uncomputed, computed: ?Id };
        const cache = try self.a.alloc(OptionCache, original_count);
        defer self.a.free(cache);
        @memset(cache, .uncomputed);
        for (0..original_count) |i| {
            const target: Id = @intCast(i);
            const node = self.nodes.items[target];
            if (node.kind != .element or node.ns != .html or !eq(node.value, "selectedcontent")) continue;
            var nearest: ?Id = null;
            var connected = false;
            var cursor = node.parent;
            while (cursor) |id| : (cursor = self.nodes.items[id].parent) {
                if (id == self.html) connected = true;
                const ancestor = self.nodes.items[id];
                if (ancestor.ns != .html) continue;
                if (one(ancestor.value, &.{ "option", "selectedcontent", "template" })) {
                    nearest = null;
                    break;
                }
                if (!eq(ancestor.value, "select")) continue;
                if (nearest != null) {
                    nearest = null;
                    break;
                }
                nearest = id;
            }
            if (!connected) continue;
            const select = nearest orelse continue;
            if (cache[select] == .uncomputed) cache[select] = .{ .computed = self.initialSelectedOption(select) };
            const option = cache[select].computed orelse continue;
            while (self.nodes.items[target].first) |id| self.detach(id);
            var descendant = self.nodes.items[option].first;
            while (descendant) |id| : (descendant = self.nodes.items[id].next) try self.cloneOptionBranch(id, target, 0);
        }
    }

    fn initialSelectedOption(self: *const Builder, select: Id) ?Id {
        const select_node = self.nodes.items[select];
        if (hasAttribute(select_node, "multiple")) return null;
        var first_enabled: ?Id = null;
        var explicit: ?Id = null;
        var descendant = select_node.first;
        while (descendant) |id| {
            const n = self.nodes.items[id];
            const is_html_element = n.kind == .element and n.ns == .html;
            const option = is_html_element and eq(n.value, "option");
            if (option) {
                if (hasAttribute(n, "selected")) explicit = id;
                if (first_enabled == null and !hasAttribute(n, "disabled")) {
                    var group = n.parent;
                    var disabled = false;
                    while (group) |group_id| : (group = self.nodes.items[group_id].parent) {
                        if (group_id == select) break;
                        const g = self.nodes.items[group_id];
                        if (g.ns == .html and eq(g.value, "optgroup")) {
                            disabled = hasAttribute(g, "disabled");
                            break;
                        }
                    }
                    if (!disabled) first_enabled = id;
                }
            }
            descendant = self.nextDescendant(select, id, is_html_element and
                one(n.value, &.{ "option", "datalist", "select", "selectedcontent", "template" }));
        }
        return explicit orelse if (selectDefaultsToFirst(select_node)) first_enabled else null;
    }

    fn diagnosticRows(self: *const Builder) ![]DiagnosticRow {
        var out: std.ArrayList(DiagnosticRow) = .empty;
        errdefer out.deinit(self.a);
        for (self.leading_comments.items) |id| try self.flattenDiagnostic(id, null, &out, 0);
        if (self.document_root) |root| try self.flattenDiagnostic(root, null, &out, 0);
        for (self.trailing_comments.items) |id| try self.flattenDiagnostic(id, null, &out, 0);
        return out.toOwnedSlice(self.a);
    }

    fn flattenDiagnostic(self: *const Builder, id: Id, parent: ?Id, out: *std.ArrayList(DiagnosticRow), depth: u16) !void {
        if (depth >= self.limits.depth) return error.DepthLimit;
        const n = self.nodes.items[id];
        const index: Id = @intCast(out.items.len);
        try out.append(self.a, .{
            .kind = if (n.processing_target != null) .processing_instruction else if (n.is_comment) .comment else if (n.kind == .element) .element else .text,
            .parent = parent,
            .value = n.value,
            .namespace = if (n.kind == .element) namespaceUri(n.ns) else null,
            .attributes = n.attributes,
            .processing_target = n.processing_target,
        });
        var child = n.first;
        while (child) |next| : (child = self.nodes.items[next].next) try self.flattenDiagnostic(next, index, out, depth + 1);
    }

    fn flattenDom(self: *const Builder, id: Id, parent: ?Id, out: *std.ArrayList(DomRow), depth: u16, include_template_contents: bool) !void {
        return self.flattenDomMapped(id, parent, out, depth, include_template_contents, null);
    }

    fn flattenDomMapped(self: *const Builder, id: Id, parent: ?Id, out: *std.ArrayList(DomRow), depth: u16, include_template_contents: bool, ids: ?*std.ArrayList(Id)) !void {
        if (depth >= self.limits.depth) return error.DepthLimit;
        const n = self.nodes.items[id];
        const index: Id = @intCast(out.items.len);
        try out.append(self.a, .{
            .kind = n.kind,
            .parent = parent,
            .value = n.value,
            .namespace = if (n.kind == .element) namespaceUri(n.ns) else null,
            .origin = if (n.kind == .text) .text else n.origin,
            .start_tag = n.start_tag,
            .attributes = n.attributes,
        });
        if (ids) |map| try map.append(self.a, id);
        if (!include_template_contents and n.kind == .element and n.ns == .html and eq(n.value, "template")) return;
        var child = n.first;
        while (child) |c| : (child = self.nodes.items[c].next) try self.flattenDomMapped(c, index, out, depth + 1, include_template_contents, ids);
    }

    fn flatten(self: *const Builder, id: Id, parent: ?Id, out: *std.ArrayList(dom.Node), depth: u16) !void {
        if (depth >= self.limits.depth) return error.DepthLimit;
        const n = self.nodes.items[id];
        const index: Id = @intCast(out.items.len);
        try out.append(self.a, .{ .kind = n.kind, .parent = parent, .value = n.value });
        if (n.kind == .element and n.ns == .html and eq(n.value, "template")) return;
        var child = n.first;
        while (child) |c| : (child = self.nodes.items[c].next) try self.flatten(c, index, out, depth + 1);
    }
};

fn sameAttributes(a: []const Attribute, b: []const Attribute) bool {
    if (a.len != b.len) return false;
    for (a) |attr| {
        for (b) |candidate| {
            if (std.mem.eql(u8, attr.name, candidate.name) and std.mem.eql(u8, attr.value, candidate.value)) break;
        } else return false;
    }
    return true;
}

const heading_elements = &.{ "h1", "h2", "h3", "h4", "h5", "h6" };

fn foreignScopeFence(n: Node) bool {
    return switch (n.ns) {
        .svg => one(n.value, &.{ "desc", "foreignObject", "title" }),
        .math => one(n.value, &.{ "mi", "mo", "mn", "ms", "mtext", "annotation-xml" }),
        .html => false,
    };
}

// HTML tags that leave foreign-content processing. The attribute-dependent
// legacy <font> rule is outside this unconditional tag set.
fn foreignBreakout(name: []const u8) bool {
    return one(name, &.{
        "b",     "big",  "blockquote", "body", "br",  "center", "code", "dd",    "div",  "dl",     "dt",     "em",      "embed",
        "h1",    "h2",   "h3",         "h4",   "h5",  "h6",     "head", "hr",    "i",    "img",    "li",     "listing", "menu",
        "meta",  "nobr", "ol",         "p",    "pre", "ruby",   "s",    "small", "span", "strong", "strike", "sub",     "sup",
        "table", "tt",   "u",          "ul",   "var",
    });
}

fn tableRelated(name: []const u8) bool {
    return one(name, &.{ "table", "tbody", "tfoot", "thead", "tr" });
}

fn special(n: Node) bool {
    // Match the pinned Chromium tree builder's shared special category:
    // SEARCH has explicit block-start/end handling, but isn't a special
    // adoption/list/generic-end-tag fence in that runtime. The pinned
    // upstream fixtures classify it as special; keep that reference split
    // explicit rather than representing them as passed shared originals.
    return switch (n.ns) {
        .html => one(n.value, &.{
            "address",   "applet",   "area",     "article", "aside",    "base",       "basefont", "bgsound", "blockquote", "body",
            "br",        "button",   "caption",  "center",  "col",      "colgroup",   "dd",       "details", "dialog",     "dir",
            "div",       "dl",       "dt",       "embed",   "fieldset", "figcaption", "figure",   "footer",  "form",       "frame",
            "frameset",  "h1",       "h2",       "h3",      "h4",       "h5",         "h6",       "head",    "header",     "hgroup",
            "hr",        "html",     "iframe",   "img",     "input",    "li",         "link",     "listing", "main",       "marquee",
            "menu",      "meta",     "nav",      "noembed", "noframes", "noscript",   "object",   "ol",      "p",          "param",
            "plaintext", "pre",      "script",   "section", "select",   "source",     "style",    "summary", "table",      "tbody",
            "td",        "template", "textarea", "tfoot",   "th",       "thead",      "title",    "tr",      "track",      "ul",
            "wbr",       "xmp",
        }),
        .svg => one(n.value, &.{ "desc", "foreignObject", "title" }),
        .math => one(n.value, &.{ "mi", "mo", "mn", "ms", "mtext", "annotation-xml" }),
    };
}

fn namespaceUri(ns: Namespace) []const u8 {
    return switch (ns) {
        .html => "http://www.w3.org/1999/xhtml",
        .svg => "http://www.w3.org/2000/svg",
        .math => "http://www.w3.org/1998/Math/MathML",
    };
}

fn qualifiedAttribute(name: []const u8, ns: Namespace) struct { []const u8, ?[]const u8 } {
    if (ns == .html) return .{ name, null };
    if (one(name, &.{ "xlink:actuate", "xlink:arcrole", "xlink:href", "xlink:role", "xlink:show", "xlink:title", "xlink:type" }))
        return .{ name[6..], "http://www.w3.org/1999/xlink" };
    if (one(name, &.{ "xml:lang", "xml:space" })) return .{ name[4..], "http://www.w3.org/XML/1998/namespace" };
    if (eq(name, "xmlns")) return .{ name, "http://www.w3.org/2000/xmlns/" };
    if (eq(name, "xmlns:xlink")) return .{ name[6..], "http://www.w3.org/2000/xmlns/" };
    return .{ name, null };
}

fn svgAttribute(name: []const u8) []const u8 {
    const adjusted = [_][]const u8{
        "attributeName",     "attributeType",    "baseFrequency",       "baseProfile",         "calcMode",          "clipPathUnits",
        "diffuseConstant",   "edgeMode",         "filterUnits",         "glyphRef",            "gradientTransform", "gradientUnits",
        "kernelMatrix",      "kernelUnitLength", "keyPoints",           "keySplines",          "keyTimes",          "lengthAdjust",
        "limitingConeAngle", "markerHeight",     "markerUnits",         "markerWidth",         "maskContentUnits",  "maskUnits",
        "numOctaves",        "pathLength",       "patternContentUnits", "patternTransform",    "patternUnits",      "pointsAtX",
        "pointsAtY",         "pointsAtZ",        "preserveAlpha",       "preserveAspectRatio", "primitiveUnits",    "refX",
        "refY",              "repeatCount",      "repeatDur",           "requiredExtensions",  "requiredFeatures",  "specularConstant",
        "specularExponent",  "spreadMethod",     "startOffset",         "stdDeviation",        "stitchTiles",       "surfaceScale",
        "systemLanguage",    "tableValues",      "targetX",             "targetY",             "textLength",        "viewBox",
        "viewTarget",        "xChannelSelector", "yChannelSelector",    "zoomAndPan",
    };
    for (adjusted) |item| if (eq(name, item)) return item;
    return name;
}

fn eq(a: []const u8, b: []const u8) bool {
    return std.ascii.eqlIgnoreCase(a, b);
}
fn one(name: []const u8, list: []const []const u8) bool {
    for (list) |v| if (eq(name, v)) return true;
    return false;
}
// HTML's "in body" paragraph-closing block-start group. These tags insert
// directly rather than reconstructing active formatting around the block.
// https://html.spec.whatwg.org/multipage/parsing.html#parsing-main-inbody
fn inBodyBlockStart(name: []const u8) bool {
    return one(name, &.{
        "address", "article", "aside",  "blockquote", "center",   "details",
        "dialog",  "dir",     "div",    "dl",         "fieldset", "figcaption",
        "figure",  "footer",  "header", "hgroup",     "main",     "menu",
        "nav",     "ol",      "p",      "search",     "section",  "summary",
        "ul",
    });
}

// HTML initial insertion mode compatibility identifiers. This is a
// case-insensitive exact prefix table, not broad vendor-name matching.
fn doctypeMode(d: token.Doctype) DocumentMode {
    if (d.force_quirks or !eq(d.name, "html")) return .quirks;
    const public = d.public_id orelse "";
    const system = d.system_id orelse "";
    if (eq(system, "http://www.ibm.com/data/dtd/v11/ibmxhtml1-transitional.dtd") or
        one(public, &.{ "-//W3O//DTD W3 HTML Strict 3.0//EN//", "-/W3C/DTD HTML 4.0 Transitional/EN", "HTML" }))
        return .quirks;
    for (quirks_public_prefixes) |prefix| if (startsAsciiCaseless(public, prefix)) return .quirks;
    for ([_][]const u8{ "-//W3C//DTD HTML 4.01 Frameset//", "-//W3C//DTD HTML 4.01 Transitional//" }) |prefix| {
        if (startsAsciiCaseless(public, prefix)) return if (system.len == 0) .quirks else .limited_quirks;
    }
    for ([_][]const u8{ "-//W3C//DTD XHTML 1.0 Frameset//", "-//W3C//DTD XHTML 1.0 Transitional//" }) |prefix| {
        if (startsAsciiCaseless(public, prefix)) return .limited_quirks;
    }
    return .standards;
}

fn startsAsciiCaseless(value: []const u8, prefix: []const u8) bool {
    return value.len >= prefix.len and eq(value[0..prefix.len], prefix);
}

const quirks_public_prefixes = [_][]const u8{
    "+//Silmaril//dtd html Pro v0r11 19970101//",
    "-//AS//DTD HTML 3.0 asWedit + extensions//",
    "-//AdvaSoft Ltd//DTD HTML 3.0 asWedit + extensions//",
    "-//IETF//DTD HTML 2.0 Level 1//",
    "-//IETF//DTD HTML 2.0 Level 2//",
    "-//IETF//DTD HTML 2.0 Strict Level 1//",
    "-//IETF//DTD HTML 2.0 Strict Level 2//",
    "-//IETF//DTD HTML 2.0 Strict//",
    "-//IETF//DTD HTML 2.0//",
    "-//IETF//DTD HTML 2.1E//",
    "-//IETF//DTD HTML 3.0//",
    "-//IETF//DTD HTML 3.2 Final//",
    "-//IETF//DTD HTML 3.2//",
    "-//IETF//DTD HTML 3//",
    "-//IETF//DTD HTML Level 0//",
    "-//IETF//DTD HTML Level 1//",
    "-//IETF//DTD HTML Level 2//",
    "-//IETF//DTD HTML Level 3//",
    "-//IETF//DTD HTML Strict Level 0//",
    "-//IETF//DTD HTML Strict Level 1//",
    "-//IETF//DTD HTML Strict Level 2//",
    "-//IETF//DTD HTML Strict Level 3//",
    "-//IETF//DTD HTML Strict//",
    "-//IETF//DTD HTML//",
    "-//Metrius//DTD Metrius Presentational//",
    "-//Microsoft//DTD Internet Explorer 2.0 HTML Strict//",
    "-//Microsoft//DTD Internet Explorer 2.0 HTML//",
    "-//Microsoft//DTD Internet Explorer 2.0 Tables//",
    "-//Microsoft//DTD Internet Explorer 3.0 HTML Strict//",
    "-//Microsoft//DTD Internet Explorer 3.0 HTML//",
    "-//Microsoft//DTD Internet Explorer 3.0 Tables//",
    "-//Netscape Comm. Corp.//DTD HTML//",
    "-//Netscape Comm. Corp.//DTD Strict HTML//",
    "-//O'Reilly and Associates//DTD HTML 2.0//",
    "-//O'Reilly and Associates//DTD HTML Extended 1.0//",
    "-//O'Reilly and Associates//DTD HTML Extended Relaxed 1.0//",
    "-//SQ//DTD HTML 2.0 HoTMetaL + extensions//",
    "-//SoftQuad Software//DTD HoTMetaL PRO 6.0::19990601::extensions to HTML 4.0//",
    "-//SoftQuad//DTD HoTMetaL PRO 4.0::19971010::extensions to HTML 4.0//",
    "-//Spyglass//DTD HTML 2.0 Extended//",
    "-//Sun Microsystems Corp.//DTD HotJava HTML//",
    "-//Sun Microsystems Corp.//DTD HotJava Strict HTML//",
    "-//W3C//DTD HTML 3 1995-03-24//",
    "-//W3C//DTD HTML 3.2 Draft//",
    "-//W3C//DTD HTML 3.2 Final//",
    "-//W3C//DTD HTML 3.2//",
    "-//W3C//DTD HTML 3.2S Draft//",
    "-//W3C//DTD HTML 4.0 Frameset//",
    "-//W3C//DTD HTML 4.0 Transitional//",
    "-//W3C//DTD HTML Experimental 19960712//",
    "-//W3C//DTD HTML Experimental 970421//",
    "-//W3C//DTD W3 HTML//",
    "-//W3O//DTD W3 HTML 3.0//",
    "-//WebTechs//DTD Mozilla HTML 2.0//",
    "-//WebTechs//DTD Mozilla HTML//",
};

fn whitespace(value: []const u8) bool {
    for (value) |c| if (std.mem.indexOfScalar(u8, " \t\r\n\x0c", c) == null) return false;
    return true;
}
fn svgName(name: []const u8) []const u8 {
    for ([_][]const u8{ "altGlyph", "altGlyphDef", "altGlyphItem", "animateColor", "animateMotion", "animateTransform", "clipPath", "feBlend", "feColorMatrix", "feComponentTransfer", "feComposite", "feConvolveMatrix", "feDiffuseLighting", "feDisplacementMap", "feDistantLight", "feDropShadow", "feFlood", "feFuncA", "feFuncB", "feFuncG", "feFuncR", "feGaussianBlur", "feImage", "feMerge", "feMergeNode", "feMorphology", "feOffset", "fePointLight", "feSpecularLighting", "feSpotLight", "feTile", "feTurbulence", "foreignObject", "glyphRef", "linearGradient", "radialGradient", "textPath" }) |adjusted| {
        if (eq(name, adjusted)) return adjusted;
    }
    return name;
}

test "browser document supplies implied structure and leaves the strict parser unchanged" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const doc = try parse(a, "  <title>A &amp; B</title><article><p>one<p>two", .{});
    try std.testing.expectEqual(@as(usize, 10), doc.nodes.len);
    try std.testing.expectEqualStrings("html", doc.nodes[0].value);
    try std.testing.expectEqualStrings("A & B", doc.nodes[3].value);
    try std.testing.expectEqualStrings("body", doc.nodes[4].value);
    try std.testing.expectEqual(@as(?u16, 5), doc.nodes[8].parent);
    try std.testing.expectEqualStrings("two", doc.nodes[9].value);
    try std.testing.expectError(error.UnclosedElement, dom.parse(a, "<article><p>one", .{}));
}

test "fostered text is emitted before its table and joins adjacent text" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const doc = try parse(arena.allocator(), "<main>prefix<table>before<tr><td>cell</td></tr>after</table></main>", .{});
    try std.testing.expectEqualStrings("prefixbeforeafter", doc.nodes[4].value);
    try std.testing.expectEqualStrings("table", doc.nodes[5].value);
    try std.testing.expectEqualStrings("tbody", doc.nodes[6].value);
    try std.testing.expectEqualStrings("cell", doc.nodes[9].value);
}

test "template scope isolates formatting and projects only the template element" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const doc = try parse(arena.allocator(), "<body><template><i>hidden</template><p>outside</p>", .{});
    try std.testing.expectEqual(@as(usize, 6), doc.nodes.len);
    try std.testing.expectEqualStrings("template", doc.nodes[3].value);
    try std.testing.expectEqualStrings("outside", doc.nodes[5].value);
}

test "input, node and depth budgets fail without an external document" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try std.testing.expectError(error.InputTooLarge, parse(a, "<p>x", .{ .bytes = 1 }));
    try std.testing.expectError(error.InvalidUtf8, parse(a, "\xff", .{}));
    try std.testing.expectError(error.NodeLimit, parse(a, "<p>x", .{ .nodes = 4 }));
    try std.testing.expectError(error.DepthLimit, parse(a, "<p><i>x", .{ .depth = 3 }));
}

test "form close generates implied ends without detaching DOM children" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const doc = try parse(arena.allocator(), "<form><p>first<form><span>field</span></form><b>second</b>", .{});
    try std.testing.expectEqualStrings("p", doc.nodes[4].value);
    try std.testing.expectEqual(@as(?u16, 3), doc.nodes[4].parent);
    try std.testing.expectEqualStrings("b", doc.nodes[8].value);
    try std.testing.expectEqual(@as(?u16, 2), doc.nodes[8].parent);
}

test "attributed projection preserves markup spans and normalized attribute values" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const source = "<HTML LANG=en><TITLE>X</TITLE><BODY class=old><p CLASS=\"café &amp; x\" checked class=ignored><b>Hi</b></p>";
    const rows = try parseDom(arena.allocator(), source, .{});
    try std.testing.expectEqual(.authored, rows[0].origin);
    try std.testing.expectEqualStrings("<HTML LANG=en>", source[rows[0].start_tag.?.start..rows[0].start_tag.?.end]);
    try std.testing.expectEqualStrings("lang", rows[0].attributes[0].name);
    try std.testing.expectEqualStrings("en", rows[0].attributes[0].value);
    try std.testing.expectEqual(.implied, rows[1].origin);
    try std.testing.expect(rows[1].start_tag == null);
    const p = rows[5];
    try std.testing.expectEqualStrings("p", p.value);
    try std.testing.expectEqual(@as(usize, 2), p.attributes.len);
    try std.testing.expectEqualStrings("café & x", p.attributes[0].value);
    const name_span = p.attributes[0].name_span;
    try std.testing.expectEqualStrings("CLASS", source[name_span.start..name_span.end]);
    const value_span = p.attributes[0].value_span.?;
    try std.testing.expectEqualStrings("café &amp; x", source[value_span.start..value_span.end]);
    try std.testing.expect(p.attributes[1].value_span == null);
    try std.testing.expectEqualStrings("", p.attributes[1].value);
}

test "SVG attribute and element namespaces survive projection and reconstructed formatting retains attributes" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const source = "<b>one<i title=x>two</b>three</i><svg viewbox='0 0 1 1'><use XLINK:HREF='#a' xml:lang=en/></svg>";
    const rows = try parseDom(arena.allocator(), source, .{});
    const reconstructed = rows[7];
    try std.testing.expectEqual(.reconstructed, reconstructed.origin);
    try std.testing.expect(reconstructed.start_tag == null);
    try std.testing.expectEqualStrings("x", reconstructed.attributes[0].value);
    const svg = rows[9];
    try std.testing.expectEqualStrings("http://www.w3.org/2000/svg", svg.namespace.?);
    try std.testing.expectEqualStrings("viewBox", svg.attributes[0].name);
    const use = rows[10];
    try std.testing.expectEqualStrings("http://www.w3.org/1999/xlink", use.attributes[0].namespace.?);
    try std.testing.expectEqualStrings("href", use.attributes[0].local_name);
    try std.testing.expectEqualStrings("#a", use.attributes[0].value);
}

test "document blocks from the HTML in-body group close an open paragraph" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_][]const u8{ "center", "details", "dialog", "figcaption", "hgroup", "listing", "main", "search", "summary" }) |tag| {
        const input = try std.fmt.allocPrint(a, "<p>before<{s}>after", .{tag});
        const doc = try parse(a, input, .{});
        try std.testing.expectEqualStrings("p", doc.nodes[3].value);
        try std.testing.expectEqualStrings(tag, doc.nodes[5].value);
        try std.testing.expectEqual(@as(?u16, 2), doc.nodes[5].parent);
    }
}

test "formatting adoption moves a special element and preserves clone attributes" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const doc = try parseDom(arena.allocator(), "<em data-mark='x'>before<p>inside</em>after</p>", .{});
    try std.testing.expectEqual(@as(usize, 9), doc.len);
    try std.testing.expectEqualStrings("em", doc[3].value);
    try std.testing.expectEqualStrings("before", doc[4].value);
    try std.testing.expectEqualStrings("p", doc[5].value);
    try std.testing.expectEqual(@as(?Id, 2), doc[5].parent);
    try std.testing.expectEqualStrings("em", doc[6].value);
    try std.testing.expectEqual(.reconstructed, doc[6].origin);
    try std.testing.expectEqualStrings("x", doc[6].attributes[0].value);
    try std.testing.expectEqual(@as(?Span, null), doc[6].start_tag);
    try std.testing.expectEqual(@as(?Id, 5), doc[8].parent);
    try std.testing.expectEqualStrings("after", doc[8].value);
}

test "table structure clears fostered select, row and section contexts" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const doc = try parse(arena.allocator(), "<table><select><option>one<tr><th>two</th><caption>cap</caption></table>", .{});
    try std.testing.expectEqualStrings("select", doc.nodes[3].value);
    try std.testing.expectEqualStrings("table", doc.nodes[6].value);
    try std.testing.expectEqualStrings("tbody", doc.nodes[7].value);
    try std.testing.expectEqualStrings("caption", doc.nodes[11].value);
    try std.testing.expectEqual(@as(?Id, 6), doc.nodes[11].parent);
}

test "tree budget includes formatting-adoption clones" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    try std.testing.expectError(error.NodeLimit, parse(arena.allocator(), "<i><p></i>", .{ .nodes = 5 }));
}

test "frameset insertion modes replace only eligible implied bodies" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const frameset = try parseDom(a, "<div><input type='HIDDEN'><frameset rows='*'><frameset></frameset> x </frameset><p>ignored", .{});
    try std.testing.expectEqual(@as(usize, 5), frameset.len);
    try std.testing.expectEqualStrings("frameset", frameset[2].value);
    try std.testing.expectEqualStrings("rows", frameset[2].attributes[0].name);
    try std.testing.expectEqualStrings("frameset", frameset[3].value);
    try std.testing.expectEqual(@as(?Id, 2), frameset[3].parent);
    try std.testing.expectEqualStrings("  ", frameset[4].value);
    for ([_][]const u8{ "<body>", "<div>text", "<input type=text>", "<button>" }) |body| {
        const input = try std.fmt.allocPrint(a, "{s}<frameset><frame></frameset>", .{body});
        const doc = try parse(a, input, .{});
        try std.testing.expectEqualStrings("body", doc.nodes[2].value);
        for (doc.nodes) |node| try std.testing.expect(!one(node.value, &.{ "frameset", "frame" }));
    }
}

test "ruby annotation starts imply prior end tags without closing rtc" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const rows = try parseDom(arena.allocator(), "<ruby><rb>a<rtc><rt>b<rp>(<rt>c<rtc><rt>d</ruby>", .{});
    const ruby: Id = 3;
    const first_rtc: Id = 6;
    const second_rtc: Id = 13;
    try std.testing.expectEqualStrings("ruby", rows[ruby].value);
    try std.testing.expectEqualStrings("rb", rows[4].value);
    try std.testing.expectEqualStrings("rtc", rows[first_rtc].value);
    try std.testing.expectEqual(@as(?Id, ruby), rows[first_rtc].parent);
    for ([_]Id{ 7, 9, 11 }) |i| try std.testing.expectEqual(@as(?Id, first_rtc), rows[i].parent);
    try std.testing.expectEqualStrings("rtc", rows[second_rtc].value);
    try std.testing.expectEqual(@as(?Id, ruby), rows[second_rtc].parent);
    try std.testing.expectEqual(@as(?Id, second_rtc), rows[14].parent);
}

test "foreign boundaries preserve namespace and paragraph scope" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const svg = try parseDom(a, "<p><svg><desc><p>inside", .{});
    try std.testing.expectEqualStrings("p", svg[3].value);
    try std.testing.expectEqual(@as(?Id, 3), svg[4].parent);
    try std.testing.expectEqualStrings("http://www.w3.org/2000/svg", svg[5].namespace.?);
    try std.testing.expectEqual(@as(?Id, 5), svg[6].parent);
    try std.testing.expectEqualStrings("http://www.w3.org/1999/xhtml", svg[6].namespace.?);
    const math = try parseDom(a, "<math><annotation-xml encoding='TeXT/HTML'><div>inside</div></annotation-xml><annotation-xml><div>outside", .{});
    try std.testing.expectEqual(@as(?Id, 4), math[5].parent);
    try std.testing.expectEqualStrings("http://www.w3.org/1999/xhtml", math[5].namespace.?);
    try std.testing.expectEqual(@as(?Id, 2), math[8].parent);
    const mglyph = try parseDom(a, "<math><mtext><mglyph/></mtext></math>", .{});
    try std.testing.expectEqualStrings("http://www.w3.org/1998/Math/MathML", mglyph[5].namespace.?);
}

test "scope distinguishes generic and explicitly scoped end tags" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const generic = try parseDom(a, "<span><button>left</span>right", .{});
    try std.testing.expectEqualStrings("leftright", generic[5].value);
    const p = try parseDom(a, "<p><button></p>", .{});
    try std.testing.expectEqualStrings("p", p[5].value);
    try std.testing.expectEqual(@as(?Id, 4), p[5].parent);
}

test "nested select closes the previous select and out-of-context table tokens are ignored" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const doc = try parseDom(arena.allocator(), "<select><tr><option>one<select><option>two", .{});
    try std.testing.expectEqualStrings("select", doc[3].value);
    try std.testing.expectEqualStrings("option", doc[4].value);
    try std.testing.expectEqualStrings("option", doc[6].value);
    try std.testing.expectEqual(@as(?Id, 2), doc[6].parent);
}

test "table tree rules follow doctype compatibility and use a non-stacked form pointer" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const legacy = try parseDom(a, "<!DOCTYPE html PUBLIC 'html'><p><table>", .{});
    const modern = try parseDom(a, "<!DOCTYPE html><p><table><form><form>", .{});
    try std.testing.expectEqualStrings("table", legacy[4].value);
    try std.testing.expectEqual(@as(?Id, 3), legacy[4].parent);
    try std.testing.expectEqual(@as(?Id, 2), modern[4].parent);
    try std.testing.expectEqualStrings("form", modern[5].value);
    try std.testing.expectEqual(@as(?Id, 4), modern[5].parent);
    try std.testing.expectEqual(@as(usize, 6), modern.len);
}

test "fragment starts in context mode without exposing the synthetic root" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const limits: Limits = .{ .bytes = 4096, .nodes = 128, .depth = 20 };
    const table = try parseFragmentDom(a, "<a><td>one<td>two", limits, .{ .local_name = "tbody" });
    try std.testing.expectEqual(@as(usize, 6), table.len);
    try std.testing.expectEqualStrings("a", table[0].value);
    try std.testing.expectEqual(@as(?Id, null), table[0].parent);
    try std.testing.expectEqualStrings("tr", table[1].value);
    try std.testing.expectEqual(@as(?Id, null), table[1].parent);
    try std.testing.expectEqual(@as(?Id, 1), table[4].parent);

    const textarea = try parseFragmentDom(a, "&amp;</textarea><b>", limits, .{ .local_name = "textarea" });
    try std.testing.expectEqual(@as(usize, 1), textarea.len);
    try std.testing.expectEqualStrings("&</textarea><b>", textarea[0].value);
    try std.testing.expectEqual(@as(?Id, null), textarea[0].parent);

    const foreign = try parseFragmentDom(a, "<font title=' color=red '></font><font SIZE=2>", limits, .{ .local_name = "path", .namespace = .svg });
    try std.testing.expectEqual(@as(usize, 2), foreign.len);
    try std.testing.expectEqualStrings(namespaceUri(.svg), foreign[0].namespace.?);
    try std.testing.expectEqualStrings(namespaceUri(.html), foreign[1].namespace.?);
    try std.testing.expectEqual(@as(usize, 33), foreign[1].start_tag.?.start);
}

test "fragment limit or invalid context returns an error rather than a partial result" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const limits: Limits = .{ .bytes = 20, .nodes = 1, .depth = 10 };
    try std.testing.expectError(error.NodeLimit, parseFragmentDom(a, "<p>", limits, .{ .local_name = "div" }));
    try std.testing.expectError(error.InvalidFragmentContext, parseFragmentDom(a, "", limits, .{ .local_name = "<svg>" }));
}

test "scripting-disabled head noscript closes before body content and preserves whitespace" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const source = "<!doctype html><head><noscript><html class=h><head><noscript></p>&#32; X</noscript><p>ok";
    const rows = try parseDom(a, source, .{});
    try std.testing.expectEqual(@as(usize, 8), rows.len);
    try std.testing.expectEqualStrings("h", rows[0].attributes[0].value);
    try std.testing.expectEqualStrings("noscript", rows[2].value);
    try std.testing.expectEqual(@as(?Id, 2), rows[3].parent);
    try std.testing.expectEqualStrings("  ", rows[3].value);
    try std.testing.expectEqualStrings("body", rows[4].value);
    try std.testing.expectEqualStrings("X", rows[5].value);
    try std.testing.expectEqualStrings("p", rows[6].value);

    const metadata = try parseDom(a, "<head><noscript><noframes>inside</noscript></noframes></noscript>", .{});
    try std.testing.expectEqualStrings("noframes", metadata[3].value);
    try std.testing.expectEqualStrings("inside</noscript>", metadata[4].value);
    try std.testing.expectEqualStrings("body", metadata[5].value);
}

test "initial selectedcontent clones selected option descendants and preserves original source identity" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src = "<select><button><selectedcontent>seed</selectedcontent></button><option disabled>no<option><b class=rich>yes</b>";
    const rows = try parseDom(a, src, .{});
    try std.testing.expectEqual(@as(usize, 13), rows.len);
    try std.testing.expectEqualStrings("selectedcontent", rows[5].value);
    try std.testing.expectEqualStrings("b", rows[6].value);
    try std.testing.expectEqual(@as(?Id, 5), rows[6].parent);
    try std.testing.expectEqual(Origin.reconstructed, rows[6].origin);
    try std.testing.expectEqual(@as(?Span, null), rows[6].start_tag);
    try std.testing.expectEqualStrings("rich", rows[6].attributes[0].value);
    try std.testing.expectEqualStrings("yes", rows[7].value);
    try std.testing.expectEqual(Origin.authored, rows[11].origin);
    try std.testing.expect(rows[11].start_tag != null);
    try std.testing.expectError(error.NodeLimit, parseDom(a, src, .{ .nodes = 13 }));
}

test "input uses effective table location and keeps its original attributes" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const rows = try parseDom(arena.allocator(), "<table><input type=' hidden'><input TYPE=HIDDEN type=text><tr><td><input></table>", .{});
    try std.testing.expectEqualStrings("input", rows[3].value);
    try std.testing.expectEqual(@as(?Id, 2), rows[3].parent);
    try std.testing.expectEqualStrings(" hidden", rows[3].attributes[0].value);
    try std.testing.expectEqualStrings("table", rows[4].value);
    try std.testing.expectEqual(@as(?Id, 4), rows[5].parent);
    try std.testing.expectEqualStrings("HIDDEN", rows[5].attributes[0].value);
    try std.testing.expectEqual(@as(usize, 1), rows[5].attributes.len);
    try std.testing.expectEqualStrings("input", rows[9].value);
    try std.testing.expectEqual(@as(?Id, 8), rows[9].parent);
}

test "input closes an authored select but not a synthetic select context" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const doc = try parseDom(a, "<select><option>before<input>after", .{});
    try std.testing.expectEqualStrings("input", doc[6].value);
    try std.testing.expectEqual(@as(?Id, 2), doc[6].parent);
    try std.testing.expectEqual(@as(?Id, 2), doc[7].parent);
    const fragment = try parseFragmentDom(a, "<input><option>after", .{}, .{ .local_name = "select" });
    try std.testing.expectEqual(@as(usize, 3), fragment.len);
    try std.testing.expectEqualStrings("input", fragment[0].value);
    try std.testing.expectEqual(@as(?Id, null), fragment[0].parent);
    try std.testing.expectEqualStrings("option", fragment[1].value);
    try std.testing.expectEqualStrings("after", fragment[2].value);
}

test "opt-in template projection keeps nested inert content separate from the live tree" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const source = "<body><template><tr></tr><template><col>x</template><td data-n=x>inner</td></template><p>live";
    const live = try parseDom(a, source, .{});
    try std.testing.expectEqual(@as(usize, 6), live.len);
    try std.testing.expectEqualStrings("p", live[4].value);
    const seen = try parseDomIncludingTemplateContents(a, source, .{});
    try std.testing.expectEqual(@as(usize, 12), seen.len);
    try std.testing.expectEqualStrings("template", seen[5].value);
    try std.testing.expectEqualStrings("col", seen[6].value);
    try std.testing.expectEqual(@as(?Id, 5), seen[6].parent);
    try std.testing.expectEqualStrings("tr", seen[7].value);
    try std.testing.expectEqual(@as(?Id, 3), seen[7].parent);
    try std.testing.expectEqualStrings("td", seen[8].value);
    try std.testing.expectEqual(@as(?Id, 7), seen[8].parent);
    try std.testing.expectEqualStrings("x", seen[8].attributes[0].value);
    try std.testing.expectEqualStrings("live", seen[11].value);
    try std.testing.expectError(error.NodeLimit, parseDomIncludingTemplateContents(a, source, .{ .nodes = 11 }));
}

test "diagnostic comments preserve document and element ordering without changing the live tree" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const source = "<!--first--><html></p><!--early--><body>a<!--inside-->b</body><!--late--></html><!--last-->";
    const doc = try parseDom(a, source, .{});
    try std.testing.expectEqual(@as(usize, 5), doc.len);
    try std.testing.expectEqualStrings("a", doc[3].value);
    try std.testing.expectEqualStrings("b", doc[4].value);
    const seen = try parseDomIncludingComments(a, source, .{});
    try std.testing.expectEqual(@as(usize, 10), seen.len);
    try std.testing.expectEqual(DiagnosticKind.comment, seen[0].kind);
    try std.testing.expectEqual(@as(?Id, null), seen[0].parent);
    try std.testing.expectEqualStrings("early", seen[2].value);
    try std.testing.expectEqual(@as(?Id, 1), seen[2].parent);
    try std.testing.expectEqualStrings("inside", seen[6].value);
    try std.testing.expectEqual(@as(?Id, 4), seen[6].parent);
    try std.testing.expectEqualStrings("late", seen[8].value);
    try std.testing.expectEqual(@as(?Id, 1), seen[8].parent);
    try std.testing.expectEqualStrings("last", seen[9].value);
    try std.testing.expectEqual(@as(?Id, null), seen[9].parent);
    try std.testing.expectError(error.NodeLimit, parseDomIncludingComments(a, source, .{ .nodes = 9 }));
}

test "processing instructions stay inert, distinct, and opt-in across tree projections" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src = "<?hello before><body>a<?_Data \x00\r\nb??>b<?XML></body></html><?Tail>";
    const detailed = try parseDomIncludingProcessingInstructions(a, src, .{});
    try std.testing.expectEqual(@as(usize, 9), detailed.len);
    try std.testing.expectEqual(DiagnosticKind.processing_instruction, detailed[0].kind);
    try std.testing.expectEqualStrings("hello", detailed[0].processing_target.?);
    try std.testing.expectEqual(@as(?Id, null), detailed[0].parent);
    try std.testing.expectEqualStrings("_Data", detailed[5].processing_target.?);
    try std.testing.expectEqualStrings("\xef\xbf\xbd\nb?", detailed[5].value);
    try std.testing.expectEqual(DiagnosticKind.comment, detailed[7].kind);
    try std.testing.expectEqualStrings("Tail", detailed[8].processing_target.?);
    const comments = try parseDomIncludingComments(a, src, .{});
    try std.testing.expectEqual(@as(usize, 6), comments.len);
    try std.testing.expectEqual(DiagnosticKind.comment, comments[5].kind);
    try std.testing.expectEqual(@as(usize, 5), (try parseDom(a, src, .{})).len);
}

test "doctype IDs remain inert, ordered, bounded and classify the document mode" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const limited = try observeDocument(a, "<!--lead--><?notice><!DOCTYPE HTML PUBLIC'-//W3C//DTD HTML 4.01 Transitional//EN''sample.dtd'><p>x<table>", .{});
    try std.testing.expectEqual(DocumentMode.limited_quirks, limited.mode);
    try std.testing.expectEqual(@as(usize, 2), limited.doctype.?.preceding_metadata);
    try std.testing.expectEqualStrings("html", limited.doctype.?.name);
    try std.testing.expectEqualStrings("sample.dtd", limited.doctype.?.system_id);
    try std.testing.expect(!limited.doctype.?.force_quirks);
    try std.testing.expectEqual(limited.rows[5].parent, limited.rows[7].parent);
    const quirks = try observeDocument(a, "<!DOCTYPE html PUBLIC '-//W3C//DTD HTML 4.01 Transitional//EN' ''><p>x<table>", .{});
    try std.testing.expectEqual(DocumentMode.quirks, quirks.mode);
    try std.testing.expectEqual(@as(?Id, 3), quirks.rows[5].parent);
    const ignored = try observeDocument(a, "<html><!doctype html>", .{});
    try std.testing.expectEqual(@as(?DoctypeObservation, null), ignored.doctype);
    try std.testing.expectEqual(DocumentMode.quirks, ignored.mode);
}

test "temporary after-head raw metadata does not swallow subsequent HTML comments" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const src = "<head></head><!--one--><style>x</style><!--two--><script>y</script><!--three--><body>z";
    const rows = try parseDomIncludingComments(arena.allocator(), src, .{});
    try std.testing.expectEqual(@as(usize, 11), rows.len);
    try std.testing.expectEqualStrings("style", rows[2].value);
    try std.testing.expectEqual(@as(?Id, 1), rows[2].parent);
    try std.testing.expectEqualStrings("script", rows[4].value);
    try std.testing.expectEqual(@as(?Id, 1), rows[4].parent);
    for ([_][]const u8{ "one", "two", "three" }, rows[6..9]) |value, row| {
        try std.testing.expectEqualStrings(value, row.value);
        try std.testing.expectEqual(@as(?Id, 0), row.parent);
    }
}

test "template fragment starts in template mode without projecting its synthetic root" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const context: FragmentContext = .{ .local_name = "template" };
    const source = "</template><tr></tr><td><b>x</b>";
    const rows = try parseFragmentDom(a, source, .{}, context);
    try std.testing.expectEqual(@as(usize, 5), rows.len);
    try std.testing.expectEqualStrings("tr", rows[0].value);
    try std.testing.expectEqual(@as(?Id, null), rows[0].parent);
    try std.testing.expectEqualStrings("tr", rows[1].value);
    try std.testing.expectEqual(.implied, rows[1].origin);
    try std.testing.expectEqualStrings("td", rows[2].value);
    try std.testing.expectEqual(@as(?Id, 1), rows[2].parent);
    try std.testing.expectEqualStrings("x", rows[4].value);
}

test "virtual column mode keeps all decoded HTML whitespace and no other text" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const context: FragmentContext = .{ .local_name = "template" };
    const source = "<col>A&#13;B&Tab;C&NewLine;D\r\nE&nbsp;F<col>G H";
    const rows = try parseFragmentDom(a, source, .{}, context);
    try std.testing.expectEqual(@as(usize, 4), rows.len);
    try std.testing.expectEqualStrings("col", rows[0].value);
    try std.testing.expectEqualStrings("\r\t\n\n", rows[1].value);
    try std.testing.expectEqualStrings("col", rows[2].value);
    try std.testing.expectEqualStrings(" ", rows[3].value);
}

test "only the opt-in fragment observer includes inert nested template contents" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const context: FragmentContext = .{ .local_name = "div" };
    const source = "<template><p>x</template><svg><template><circle/></template></svg>";
    const normal = try parseFragmentDom(a, source, .{}, context);
    const inspected = try parseFragmentDomIncludingTemplateContents(a, source, .{}, context);
    try std.testing.expectEqual(@as(usize, 4), normal.len);
    try std.testing.expectEqualStrings("svg", normal[1].value);
    try std.testing.expectEqual(@as(usize, 6), inspected.len);
    try std.testing.expectEqual(@as(?Id, 0), inspected[1].parent);
    try std.testing.expectEqualStrings("p", inspected[1].value);
    try std.testing.expectEqualStrings("x", inspected[2].value);
    try std.testing.expectEqualStrings("circle", inspected[5].value);
    try std.testing.expectEqual(@as(?Id, 4), inspected[5].parent);
}

test "HTML image aliases void img but authored source and foreign image stay intact" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const source = "<p><ImAgE ALT='x'><b>after</b><svg><image id=g /><foreignObject><image alt=y><i>again</i></foreignObject></svg>";
    const rows = try parseDom(a, source, .{});
    try std.testing.expectEqualStrings("img", rows[4].value);
    try std.testing.expectEqualStrings("http://www.w3.org/1999/xhtml", rows[4].namespace.?);
    try std.testing.expectEqualStrings("<ImAgE ALT='x'>", source[rows[4].start_tag.?.start..rows[4].start_tag.?.end]);
    try std.testing.expectEqualStrings("alt", rows[4].attributes[0].name);
    try std.testing.expectEqualStrings("x", rows[4].attributes[0].value);
    try std.testing.expectEqual(rows[4].parent, rows[5].parent);
    try std.testing.expectEqualStrings("image", rows[8].value);
    try std.testing.expectEqualStrings("http://www.w3.org/2000/svg", rows[8].namespace.?);
    try std.testing.expectEqualStrings("img", rows[10].value);
    try std.testing.expectEqual(rows[10].parent, rows[11].parent);

    const table = try parseDom(a, "<table><image><tr><td>cell", .{});
    try std.testing.expectEqualStrings("img", table[3].value);
    try std.testing.expectEqualStrings("table", table[4].value);
    try std.testing.expectEqual(table[3].parent, table[4].parent);

    const fragment = try parseFragmentDom(a, "<image><span>next", .{}, .{ .local_name = "div" });
    try std.testing.expectEqualStrings("img", fragment[0].value);
    try std.testing.expectEqualStrings("span", fragment[1].value);
    try std.testing.expectEqual(@as(?Id, null), fragment[1].parent);
}

test "literal NUL character handling distinguishes HTML, foreign codepoints, and references" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const html = try parseDom(a, "<p>a\x00b &am\x00p; &#0;", .{});
    try std.testing.expectEqualStrings("ab &amp; \xef\xbf\xbd", html[4].value);
    const rcdata = try parseDom(a, "<textarea>a\x00b", .{});
    try std.testing.expectEqualStrings("a\xef\xbf\xbdb", rcdata[4].value);
    const foreign = try parseDom(a, "<svg>a\x00b", .{});
    try std.testing.expectEqualStrings("a\xef\xbf\xbdb", foreign[4].value);
    const integration = try parseDom(a, "<svg><foreignObject>a\x00b", .{});
    try std.testing.expectEqualStrings("ab", integration[5].value);

    const html_frames = try parseDom(a, "<html> \x00 <frameset>", .{});
    try std.testing.expectEqualStrings("frameset", html_frames[2].value);
    const frames = try parseDom(a, "<svg>\x00</svg><frameset>", .{});
    try std.testing.expectEqualStrings("frameset", frames[2].value);
    const nonspace = try parseDom(a, "<svg>\x00&#xFFFD;</svg><frameset>", .{});
    try std.testing.expectEqualStrings("body", nonspace[2].value);
    try std.testing.expectEqualStrings("\xef\xbf\xbd\xef\xbf\xbd", nonspace[4].value);

    const fragment = try parseFragmentDom(a, "a\x00b", .{}, .{ .local_name = "ms", .namespace = .math });
    try std.testing.expectEqualStrings("ab", fragment[0].value);
}

test "in column group keeps decoded leading whitespace and reprocesses only the remainder" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const rows = try parseDom(a, "<table><colgroup>&#32;\r\n&#x9;word </colgroup></table>", .{});
    try std.testing.expectEqualStrings("word ", rows[3].value);
    try std.testing.expectEqual(@as(?u16, 2), rows[3].parent);
    try std.testing.expectEqualStrings("colgroup", rows[5].value);
    try std.testing.expectEqualStrings(" \n\t", rows[6].value);
    try std.testing.expectEqual(@as(?u16, 5), rows[6].parent);

    const foreign = try parseDom(a, "<svg><colgroup> foo</colgroup></svg>", .{});
    try std.testing.expectEqualStrings("colgroup", foreign[4].value);
    try std.testing.expectEqualStrings(" foo", foreign[5].value);
    try std.testing.expectEqual(@as(?u16, 4), foreign[5].parent);
}

test "parser executes explicit classic type and skips inert source at the real insertion point" {
    const Recorder = struct {
        hits: usize = 0,
        fn run(ctx: *anyopaque, script: []const u8, tree: ScriptTree) !void {
            const self: *@This() = @ptrCast(@alignCast(ctx));
            self.hits += 1;
            try std.testing.expectEqualStrings("marker", script);
            try tree.setAttribute(tree.getElementById("before").?, "id", "after");
            try std.testing.expect(tree.getElementById("not-parsed") == null);
        }
    };
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var r: Recorder = .{};
    const actual = try observeDocumentWithParserTree(a, "<p id=before></p>" ++
        "<script type=application/ld+json>not JS <p id=bad></script>" ++
        "<script type=' \t\n'>this is also inert</script>" ++
        "<script TYPE='\tTeXT/JAVASCRIPT\n'>marker</script><p id=not-parsed></p>", .{}, .{ .ctx = &r, .run = Recorder.run });
    try std.testing.expectEqual(@as(usize, 1), r.hits);
    var after = false;
    var inert = false;
    for (actual.rows) |row| {
        if (row.kind == .text and eq(row.value, "not JS <p id=bad>")) inert = true;
        for (row.attributes) |attr| {
            if (eq(attr.name, "id") and eq(attr.value, "after")) after = true;
            try std.testing.expect(!eq(attr.name, "id") or !eq(attr.value, "bad"));
        }
    }
    try std.testing.expect(after and inert);
    r.hits = 0;
    _ = try observeDocumentWithParserTree(a, "<p id=before></p><script type=''>marker</script>", .{}, .{ .ctx = &r, .run = Recorder.run });
    try std.testing.expectEqual(@as(usize, 1), r.hits);
}

test "parser refuses loading or unmodeled script type without invoking host" {
    const Refuse = struct {
        fn run(_: *anyopaque, _: []const u8, _: ScriptTree) !void {
            return error.UnexpectedExecution;
        }
    };
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var token_context: u8 = 0;
    const executor: ParserTreeExecutor = .{ .ctx = &token_context, .run = Refuse.run };
    for ([_][]const u8{
        "<script src=/x></script>",
        "<script type=module>ignored</script>",
        "<script type=importmap>{}</script>",
        "<script type=speculationrules>{}</script>",
        "<script type='future script keyword'>ignored</script>",
        "<script type=text/javascript nonce=x>ignored</script>",
    }) |source| try std.testing.expectError(error.UnsupportedParserScriptAttributes, observeDocumentWithParserTree(arena.allocator(), source, .{}, executor));
}

test "media-typed data blocks never consume the script callback budget" {
    const Recorder = struct {
        hits: usize = 0,
        fn run(ctx: *anyopaque, script: []const u8, _: ScriptTree) !void {
            const self: *@This() = @ptrCast(@alignCast(ctx));
            self.hits += 1;
            try std.testing.expectEqualStrings("actual", script);
        }
    };
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var r: Recorder = .{};
    const offline = "<script type='text/javascript; charset=utf-8'>not executed</script>";
    const source = offline ++ offline ++ offline ++ offline ++ offline ++ offline ++ offline ++ offline ++ offline ++ "<script type=text/x-template><p>template</script>" ++
        "<script type=application/xml><some/></script><script type=application/ecmascript>actual</script>";
    const obs = try observeDocumentWithParserTree(arena.allocator(), source, .{}, .{ .ctx = &r, .run = Recorder.run });
    var bodies: usize = 0;
    for (obs.rows) |row| {
        if (row.kind == .text and (eq(row.value, "not executed") or eq(row.value, "<p>template") or eq(row.value, "<some/>")))
            bodies += 1;
    }
    try std.testing.expectEqual(@as(usize, 11), bodies);
    try std.testing.expectEqual(@as(usize, 1), r.hits);
}

test "legacy script language uses a virtual text prefix and yields to any explicit type" {
    const Recorder = struct {
        hits: usize = 0,
        fn run(ctx: *anyopaque, script: []const u8, _: ScriptTree) !void {
            const self: *@This() = @ptrCast(@alignCast(ctx));
            self.hits += 1;
            try std.testing.expectEqualStrings("actual", script);
        }
    };
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var r: Recorder = .{};
    const source = "<script language=Octopus>inert</script><script language=' jscript '>inert</script>" ++
        "<script language=jscript type=' '>inert</script><script language=javascript type=application/xml>inert</script>" ++
        "<script language=JScript>actual</script><script language=Octopus type=''>actual</script>" ++
        "<script language=javascript1.3>actual</script><script language=''>actual</script>";
    _ = try observeDocumentWithParserTree(arena.allocator(), source, .{}, .{ .ctx = &r, .run = Recorder.run });
    try std.testing.expectEqual(@as(usize, 4), r.hits);
}

test "parser retains script identity and inert src but rejects active external script" {
    const Recorder = struct {
        hits: usize = 0,
        fn run(ctx: *anyopaque, script: []const u8, tree: ScriptTree) !void {
            const self: *@This() = @ptrCast(@alignCast(ctx));
            self.hits += 1;
            try std.testing.expectEqualStrings("actual", script);
            const identity = tree.getElementById("own") orelse return error.MissingIdentity;
            try std.testing.expectEqualStrings("known", (try tree.getAttribute(identity, "class")).?);
            const data = tree.getElementById("data") orelse return error.MissingData;
            try std.testing.expectEqualStrings("/never.js", (try tree.getAttribute(data, "src")).?);
        }
    };
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var r: Recorder = .{};
    const executor: ParserTreeExecutor = .{ .ctx = &r, .run = Recorder.run };
    const source = "<script id=data type=application/json src=/never.js>preserved</script>" ++
        "<script id=own class=known type=text/javascript>actual</script>";
    _ = try observeDocumentWithParserTree(arena.allocator(), source, .{}, executor);
    try std.testing.expectEqual(@as(usize, 1), r.hits);
    for ([_][]const u8{
        "<script id=own src=''>external</script>",
        "<script type=text/javascript src=/never.js>external</script>",
        "<script type=application/json onload='no()'>unproved</script>",
    }) |unsafe| try std.testing.expectError(error.UnsupportedParserScriptAttributes, observeDocumentWithParserTree(arena.allocator(), unsafe, .{}, executor));
    try std.testing.expectEqual(@as(usize, 1), r.hits);
}

test "modern parser does not run or load classic scripts with nomodule" {
    const Trace = struct {
        ran: usize = 0,
        fn run(ctx: *anyopaque, script: []const u8, _: ScriptTree) !void {
            const self: *@This() = @ptrCast(@alignCast(ctx));
            try std.testing.expectEqualStrings("live()", script);
            self.ran += 1;
        }
    };
    var trace: Trace = .{};
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const source = "<!doctype html><script nomodule=false>skip()</script><script type=text/javascript nomodule src=/unused.js></script><script type=application/json nomodule>raw</script><script>live()</script>";
    const result = try observeDocumentWithParserTree(arena.allocator(), source, .{}, .{ .ctx = &trace, .run = Trace.run });
    try std.testing.expectEqual(@as(usize, 1), trace.ran);
    var skipped: usize = 0;
    for (result.rows) |row| if (row.kind == .text and (eq(row.value, "skip()") or eq(row.value, "raw"))) {
        skipped += 1;
    };
    try std.testing.expectEqual(@as(usize, 2), skipped);
    try std.testing.expectError(error.UnsupportedParserScriptAttributes, observeDocumentWithParserTree(arena.allocator(), "<!doctype html><script type=module nomodule>active()</script>", .{}, .{ .ctx = &trace, .run = Trace.run }));
}

test "empty parser scripts do not claim a callback slot" {
    const Counter = struct {
        count: usize = 0,
        fn run(ctx: *anyopaque, script: []const u8, _: ScriptTree) !void {
            const self: *@This() = @ptrCast(@alignCast(ctx));
            try std.testing.expectEqualStrings("live()", script);
            self.count += 1;
        }
    };
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var rec: Counter = .{};
    const source = "<script></script><script></script><script></script><script></script><script></script><script></script><script></script><script></script><script></script><script></script><script>live()</script>";
    _ = try observeDocumentWithParserTree(arena.allocator(), source, .{}, .{ .ctx = &rec, .run = Counter.run });
    try std.testing.expectEqual(@as(usize, 1), rec.count);
}

test "known offline script preparation admits only bounded ignored branches" {
    const Counter = struct {
        count: usize = 0,
        fn run(ctx: *anyopaque, script: []const u8, _: ScriptTree) !void {
            const self: *@This() = @ptrCast(@alignCast(ctx));
            try std.testing.expectEqualStrings("live()", script);
            self.count += 1;
        }
    };
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var rec: Counter = .{};
    const source =
        "<script type=future-script-keyword>raw</script>" ++
        "<script for=window event=onclick>suppressed()</script>" ++
        "<script for=' WINDOW ' event=' OnLoAd() '>live()</script>" ++
        "<script defer async crossorigin referrerpolicy=no-referrer integrity=x fetchpriority=high>live()</script>";
    const result = try observeDocumentWithParserTree(arena.allocator(), source, .{}, .{ .ctx = &rec, .run = Counter.run });
    try std.testing.expectEqual(@as(usize, 2), rec.count);
    for (result.rows) |row| {
        if (row.kind == .text and eq(row.value, "raw")) return;
    }
    return error.TestUnexpectedResult;
}

test "synthetic table fragment foster target is the root, not its open row or section" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const table: FragmentContext = .{ .local_name = "table" };
    const rows = try parseFragmentDom(a, "<template><td>A</template><col><tbody>B<tr><td>C", .{}, table);
    try std.testing.expectEqual(@as(usize, 8), rows.len);
    try std.testing.expectEqualStrings("template", rows[0].value);
    try std.testing.expectEqualStrings("colgroup", rows[1].value);
    try std.testing.expectEqual(@as(?Id, 1), rows[2].parent);
    try std.testing.expectEqualStrings("tbody", rows[3].value);
    try std.testing.expectEqual(@as(?Id, 3), rows[4].parent);
    try std.testing.expectEqualStrings("C", rows[6].value);
    try std.testing.expectEqualStrings("B", rows[7].value);
    try std.testing.expectEqual(@as(?Id, null), rows[7].parent);

    const joined = try parseFragmentDom(a, "<tbody>A<tr>B<td>C</td></tr>X</tbody>Y", .{}, table);
    try std.testing.expectEqual(@as(usize, 5), joined.len);
    try std.testing.expectEqualStrings("ABXY", joined[4].value);
    try std.testing.expectEqual(@as(?Id, null), joined[4].parent);
    const fostered = try parseFragmentDom(a, "<tbody><b>A</b><tr><td>B</td></tr></tbody>", .{}, table);
    try std.testing.expectEqual(@as(usize, 6), fostered.len);
    try std.testing.expectEqualStrings("b", fostered[4].value);
    try std.testing.expectEqual(@as(?Id, null), fostered[4].parent);
    try std.testing.expectEqual(@as(?Id, 4), fostered[5].parent);

    const section = try parseFragmentDom(a, "<tr>A<td>B</td></tr>", .{}, .{ .local_name = "tbody" });
    try std.testing.expectEqual(@as(usize, 4), section.len);
    try std.testing.expectEqualStrings("A", section[3].value);
    try std.testing.expectEqual(@as(?Id, null), section[3].parent);
    const white = try parseFragmentDom(a, "<tbody> \n<tr><td>C</td></tr></tbody>", .{}, table);
    try std.testing.expectEqual(@as(usize, 5), white.len);
    try std.testing.expectEqualStrings(" \n", white[1].value);
    try std.testing.expectEqual(@as(?Id, 0), white[1].parent);
    const nested = try parseFragmentDom(a, "<tbody><tr><td><table><tbody>N<tr><td>I</td></tr></tbody></table></td></tr></tbody>", .{}, table);
    try std.testing.expectEqual(@as(usize, 9), nested.len);
    try std.testing.expectEqualStrings("N", nested[3].value);
    try std.testing.expectEqual(@as(?Id, 2), nested[3].parent);
    const actual = try parseFragmentDom(a, "<table><tbody>A<tr><td>B</td></tr></tbody></table>", .{}, .{ .local_name = "div" });
    try std.testing.expectEqualStrings("A", actual[0].value);
    try std.testing.expectEqualStrings("table", actual[1].value);
}

test "HR closes option containers only under an authored select, not a select context" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const raw = "<optgroup><option>A<hr>B<option>C";
    const synthetic = try parseFragmentDom(a, raw, .{}, .{ .local_name = "select" });
    try std.testing.expectEqual(@as(usize, 7), synthetic.len);
    try std.testing.expectEqualStrings("optgroup", synthetic[0].value);
    try std.testing.expectEqualStrings("hr", synthetic[3].value);
    try std.testing.expectEqual(@as(?Id, 1), synthetic[3].parent);
    try std.testing.expectEqual(@as(?Id, 1), synthetic[4].parent);
    try std.testing.expectEqual(@as(?Id, 0), synthetic[5].parent);
    const actual = try parseFragmentDom(a, "<select><optgroup><option>A<hr>B<option>C</select>", .{}, .{ .local_name = "div" });
    try std.testing.expectEqual(@as(usize, 8), actual.len);
    try std.testing.expectEqualStrings("hr", actual[4].value);
    try std.testing.expectEqual(@as(?Id, 0), actual[4].parent);
    try std.testing.expectEqual(@as(?Id, 0), actual[5].parent);
    try std.testing.expectEqual(@as(?Id, 0), actual[6].parent);
}

test "Chromium search is a block but not a special adoption or generic end fence" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const adoption = try parseDom(a, "<!doctype html><a><search>x</a>y", .{});
    try std.testing.expectEqual(@as(usize, 7), adoption.len);
    try std.testing.expectEqualStrings("search", adoption[4].value);
    try std.testing.expectEqual(@as(?Id, 3), adoption[4].parent);
    try std.testing.expectEqualStrings("y", adoption[6].value);
    try std.testing.expectEqual(@as(?Id, 2), adoption[6].parent);
    const generic = try parseDom(a, "<!doctype html><x><search></x>y", .{});
    try std.testing.expectEqualStrings("y", generic[5].value);
    try std.testing.expectEqual(@as(?Id, 2), generic[5].parent);
    const block = try parseDom(a, "<!doctype html><p>x<search>y", .{});
    try std.testing.expectEqual(@as(?Id, 2), block[5].parent);
    const list = try parseDom(a, "<!doctype html><li>x<search><li>y", .{});
    try std.testing.expectEqual(@as(?Id, 2), list[6].parent);
}

test "synthetic template uses form pointer without changing literal template isolation" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const context: FragmentContext = .{ .local_name = "template" };
    const joined = try parseFragmentDom(a, "<form><form>", .{}, context);
    try std.testing.expectEqual(@as(usize, 1), joined.len);
    try std.testing.expectEqualStrings("form", joined[0].value);
    const open_block = try parseFragmentDom(a, "<br>BC<form>D<div>E</form>F</div>G", .{}, context);
    try std.testing.expectEqual(@as(usize, 7), open_block.len);
    try std.testing.expectEqualStrings("EF", open_block[5].value);
    try std.testing.expectEqual(@as(?Id, 4), open_block[5].parent);
    try std.testing.expectEqualStrings("G", open_block[6].value);
    try std.testing.expectEqual(@as(?Id, null), open_block[6].parent);
    const isolated = try parseFragmentDomIncludingTemplateContents(a, "<form><template><form><form>x</template><form>y</form>z<form>w</form>", .{}, context);
    try std.testing.expectEqual(@as(usize, 9), isolated.len);
    try std.testing.expectEqualStrings("form", isolated[2].value);
    try std.testing.expectEqual(@as(?Id, 1), isolated[2].parent);
    try std.testing.expectEqualStrings("form", isolated[3].value);
    try std.testing.expectEqual(@as(?Id, 2), isolated[3].parent);
    try std.testing.expectEqualStrings("y", isolated[5].value);
    try std.testing.expectEqual(@as(?Id, 0), isolated[5].parent);
    try std.testing.expectEqualStrings("form", isolated[7].value);
    try std.testing.expectEqual(@as(?Id, null), isolated[7].parent);
}

test "inert Chromium text policy separates initial RCDATA from real elements" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const sample = "a\x00b<\x00\x00</a\x00&am\x00p;&#0;";
    const fragment = try fragmentProjectionWithPolicy(a, sample, .{}, .{ .local_name = "title" }, false, .chromium);
    try std.testing.expectEqualStrings("ab<�</a�&amp;�", fragment[0].value);
    const nested = try fragmentProjectionWithPolicy(a, "<title>" ++ sample, .{}, .{ .local_name = "div" }, false, .chromium);
    try std.testing.expectEqualStrings("a�b<��</a�&am�p;�", nested[1].value);
    const standard = try parseFragmentDom(a, sample, .{}, .{ .local_name = "title" });
    try std.testing.expectEqualStrings(nested[1].value, standard[0].value);
}

test "inert Chromium text policy does not conflate decoded and literal less-than" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const source = "a<\x00\x00b&lt;\x00&#0;";
    const compat = try projectedDocumentWithPolicy(a, source, .{}, false, .chromium);
    try std.testing.expectEqualStrings("a<�b<�", compat.rows[3].value);
    const standard = try parseDom(a, source, .{});
    try std.testing.expectEqualStrings("a<b<�", standard[3].value);
    const frames = try projectedDocumentWithPolicy(a, "&#65533;<frameset>", .{}, false, .chromium);
    try std.testing.expectEqualStrings("frameset", frames.rows[2].value);
    const body = try parseDom(a, "&#65533;<frameset>", .{});
    try std.testing.expectEqualStrings("body", body[2].value);
}

test "pre and listing suppress one initial LF unless a real token intervenes" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const Probe = struct { body: []const u8, expected: []const u8 };
    const probes: []const Probe = &.{
        .{ .body = "\r\ntext", .expected = "text" },
        .{ .body = "&#10;text", .expected = "text" },
        .{ .body = "&NewLine;text", .expected = "text" },
        .{ .body = "<!--x-->\ntext", .expected = "\ntext" },
        .{ .body = "<!doctype html>\ntext", .expected = "\ntext" },
        .{ .body = "<?example>\ntext", .expected = "\ntext" },
        .{ .body = "</>\ntext", .expected = "text" },
    };
    for ([_][]const u8{ "pre", "listing" }) |tag| {
        for (probes) |probe| {
            const raw = try std.fmt.allocPrint(a, "<{s}>{s}</{s}>", .{ tag, probe.body, tag });
            const rows = try parseDom(a, raw, .{});
            try std.testing.expectEqualStrings(probe.expected, rows[4].value);
        }
    }
}

test "emitted whitespace and html start preserve the after-body document location" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const source = "<!doctype html><body>text</body>&Tab;<html id=merged><!--html--></html>&#32;<!--doc-->";
    const result = try observeDocument(a, source, .{});
    try std.testing.expectEqualStrings("merged", result.rows[0].attributes[0].value);
    try std.testing.expectEqualStrings("text\t ", result.rows[3].value);
    try std.testing.expectEqualStrings("html", result.rows[4].value);
    try std.testing.expectEqual(@as(?Id, 0), result.rows[4].parent);
    try std.testing.expectEqualStrings("doc", result.rows[5].value);
    try std.testing.expectEqual(@as(?Id, null), result.rows[5].parent);
}

test {
    _ = @import("live_form_real_tree_test.zig");
}
