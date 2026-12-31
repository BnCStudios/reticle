const std = @import("std");
const tokenizer = @import("tokenizer.zig");
const document = @import("document.zig");
const elements = @import("elements.zig");
const tree_stack = @import("tree_stack.zig");
const tree_insert = @import("tree_insert.zig");
const tree_formatting = @import("tree_formatting.zig");
const tree_foreign = @import("tree_foreign.zig");
const mode_head = @import("mode_head.zig");
const mode_body = @import("mode_body.zig");
const mode_table = @import("mode_table.zig");
const mode_select = @import("mode_select.zig");
const mode_after_body = @import("mode_after_body.zig");

const NodeId = document.NodeId;
const none = document.none;
const Limits = document.Limits;
const Error = document.Error;
const Node = document.Node;
const Document = document.Document;
const isTableSection = elements.isTableSection;
const FormattingEntry = tree_formatting.FormattingEntry;

pub const InsertionMode = enum {
    initial,
    before_html,
    before_head,
    in_head,
    in_head_noscript,
    after_head,
    in_body,
    text,
    in_table,
    in_table_text,
    in_caption,
    in_column_group,
    in_table_body,
    in_row,
    in_cell,
    in_select,
    in_select_in_table,
    in_template,
    after_body,
    in_frameset,
    after_frameset,
    after_after_body,
    after_after_frameset,
};

pub const StepResult = enum {
    done,
    reprocess,
};

pub const Builder = struct {
    doc: *Document,
    limits: Limits,
    stack: std.ArrayListUnmanaged(NodeId) = .empty,
    active_formatting: std.ArrayListUnmanaged(FormattingEntry) = .empty,
    template_modes: std.ArrayListUnmanaged(InsertionMode) = .empty,
    /// Only text nodes that have grown need a buffer. Foster parenting can revisit several.
    text_buffers: std.AutoHashMapUnmanaged(NodeId, []u8) = .empty,
    pending_table_chars: std.ArrayListUnmanaged(u8) = .empty,
    pending_table_has_non_ws: bool = false,
    mode: InsertionMode = .initial,
    original_mode: InsertionMode = .initial,
    foster_parenting: bool = false,
    frameset_ok: bool = true,
    /// The next token does not start with a line feed: `<pre>` and `<textarea>` may begin on a line
    /// of their own.
    skip_line_feed: bool = false,
    form_id: NodeId = none,
    fragment_context: NodeId = none,
    shadow_depth: usize = 0,

    pub fn arenaAlloc(self: *Builder) std.mem.Allocator {
        return self.doc.arena.allocator();
    }

    pub fn createNode(self: *Builder, node: Node) Error!NodeId {
        if (self.doc.nodes.items.len >= self.limits.max_nodes) return error.TooManyNodes;
        const id: NodeId = @intCast(self.doc.nodes.items.len);
        try self.doc.nodes.append(self.arenaAlloc(), node);
        return id;
    }

    pub fn current(self: *Builder) NodeId {
        if (self.stack.items.len == 0) return self.doc.root;
        return self.stack.items[self.stack.items.len - 1];
    }

    pub fn resetInsertionModeAppropriately(self: *Builder) void {
        if (self.stack.items.len == 0) {
            self.mode = .in_body;
            return;
        }
        var idx = self.stack.items.len;
        while (idx > 0) {
            idx -= 1;
            const last = idx == 0;
            const node_id = if (last and self.fragment_context != none)
                self.fragment_context
            else
                self.stack.items[idx];
            const node = self.doc.get(node_id);
            if (node.kind == .element and node.namespace == .html) {
                if (std.mem.eql(u8, node.tag, "select")) {
                    var anc = idx;
                    while (anc > 0) {
                        anc -= 1;
                        const an = self.doc.get(self.stack.items[anc]);
                        if (an.namespace == .html and std.mem.eql(u8, an.tag, "template")) break;
                        if (an.namespace == .html and std.mem.eql(u8, an.tag, "table")) {
                            self.mode = .in_select_in_table;
                            return;
                        }
                    }
                    self.mode = .in_select;
                    return;
                }
                if ((std.mem.eql(u8, node.tag, "td") or std.mem.eql(u8, node.tag, "th")) and !last) {
                    self.mode = .in_cell;
                    return;
                }
                if (std.mem.eql(u8, node.tag, "tr")) {
                    self.mode = .in_row;
                    return;
                }
                if (isTableSection(node.tag)) {
                    self.mode = .in_table_body;
                    return;
                }
                if (std.mem.eql(u8, node.tag, "caption")) {
                    self.mode = .in_caption;
                    return;
                }
                if (std.mem.eql(u8, node.tag, "colgroup")) {
                    self.mode = .in_column_group;
                    return;
                }
                if (std.mem.eql(u8, node.tag, "table")) {
                    self.mode = .in_table;
                    return;
                }
                if (std.mem.eql(u8, node.tag, "template")) {
                    if (self.template_modes.items.len > 0) {
                        self.mode = self.template_modes.items[self.template_modes.items.len - 1];
                    } else {
                        self.mode = .in_template;
                    }
                    return;
                }
                if (std.mem.eql(u8, node.tag, "head") and !last) {
                    self.mode = .in_head;
                    return;
                }
                if (std.mem.eql(u8, node.tag, "body")) {
                    self.mode = .in_body;
                    return;
                }
                if (std.mem.eql(u8, node.tag, "frameset")) {
                    self.mode = .in_frameset;
                    return;
                }
                if (std.mem.eql(u8, node.tag, "html")) {
                    self.mode = if (self.doc.head_id == none) .before_head else .after_head;
                    return;
                }
            }
            if (last) {
                self.mode = .in_body;
                return;
            }
        }
    }

    // ---- Main Dispatcher ----

    pub fn processToken(self: *Builder, token: tokenizer.Token, lex: *tokenizer.Tokenizer) Error!void {
        defer {
            lex.allow_cdata = if (self.adjustedCurrentNode()) |id| self.doc.get(id).namespace != .html else false;
        }
        var tok = token;
        if (self.skip_line_feed) {
            self.skip_line_feed = false;
            if (tok == .text) {
                if (std.mem.startsWith(u8, tok.text, "\n")) {
                    tok.text = tok.text[1..];
                }
                if (tok.text.len == 0) return;
            }
        }
        // These modes consume leading spaces differently from the first
        // non-space character. The tokenizer coalesces both into one run.
        if (tok == .text) switch (self.mode) {
            .initial, .before_html, .before_head, .in_head, .in_head_noscript, .after_head, .in_column_group => {
                const rest = std.mem.trimStart(u8, tok.text, " \n\t\r\x0c");
                if (rest.len > 0 and rest.len < tok.text.len) {
                    try self.processToken(.{ .text = tok.text[0 .. tok.text.len - rest.len] }, lex);
                    tok.text = rest;
                }
            },
            else => {},
        };
        var reprocess_count: usize = 0;
        while (reprocess_count < 16) : (reprocess_count += 1) {
            const step = if (self.shouldUseForeignContentRules(tok))
                try self.processForeignToken(tok)
            else
                try self.processInMode(self.mode, tok, lex);
            if (step == .done) return;
        }
    }

    pub fn processInMode(self: *Builder, mode: InsertionMode, tok: tokenizer.Token, lex: ?*tokenizer.Tokenizer) Error!StepResult {
        return switch (mode) {
            .initial => try self.modeInitial(tok),
            .before_html => try self.modeBeforeHtml(tok),
            .before_head => try self.modeBeforeHead(tok),
            .in_head => try self.modeInHead(tok, lex),
            .in_head_noscript => try self.modeInHeadNoscript(tok, lex),
            .after_head => try self.modeAfterHead(tok, lex),
            .in_body => try self.modeInBody(tok, lex),
            .text => try self.modeText(tok),
            .in_table => try self.modeInTable(tok, lex),
            .in_table_text => try self.modeInTableText(tok),
            .in_caption => try self.modeInCaption(tok, lex),
            .in_column_group => try self.modeInColumnGroup(tok, lex),
            .in_table_body => try self.modeInTableBody(tok, lex),
            .in_row => try self.modeInRow(tok, lex),
            .in_cell => try self.modeInCell(tok, lex),
            .in_select => try self.modeInSelect(tok, lex),
            .in_select_in_table => try self.modeInSelectInTable(tok, lex),
            .in_template => try self.modeInTemplate(tok, lex),
            .after_body => try self.modeAfterBody(tok, lex),
            .in_frameset => try self.modeInFrameset(tok, lex),
            .after_frameset => try self.modeAfterFrameset(tok, lex),
            .after_after_body => try self.modeAfterAfterBody(tok, lex),
            .after_after_frameset => try self.modeAfterAfterFrameset(tok, lex),
        };
    }

    pub const pushStack = tree_stack.pushStack;
    pub const popStack = tree_stack.popStack;
    pub const currentIsHtml = tree_stack.currentIsHtml;
    pub const findOpenHtmlIndex = tree_stack.findOpenHtmlIndex;
    pub const stackIndexOf = tree_stack.stackIndexOf;
    pub const hasInScope = tree_stack.hasInScope;
    pub const hasNodeInDefaultScope = tree_stack.hasNodeInDefaultScope;
    pub const hasHeadingInScope = tree_stack.hasHeadingInScope;
    pub const popUntilHtml = tree_stack.popUntilHtml;
    pub const generateImpliedEndTags = tree_stack.generateImpliedEndTags;
    pub const generateImpliedEndTagsThoroughly = tree_stack.generateImpliedEndTagsThoroughly;
    pub const closePElement = tree_stack.closePElement;
    pub const clearStackBackToTableContext = tree_stack.clearStackBackToTableContext;
    pub const clearStackBackToTableBodyContext = tree_stack.clearStackBackToTableBodyContext;
    pub const clearStackBackToTableRowContext = tree_stack.clearStackBackToTableRowContext;

    pub const appropriateInsertionLocation = tree_insert.appropriateInsertionLocation;
    pub const insertNodeAt = tree_insert.insertNodeAt;
    pub const insertTextAt = tree_insert.insertTextAt;
    pub const insertMiscAt = tree_insert.insertMiscAt;
    pub const withoutNulls = tree_insert.withoutNulls;
    pub const closeTemplateElement = tree_insert.closeTemplateElement;
    pub const insertHtmlElement = tree_insert.insertHtmlElement;
    pub const insertHtmlVoidElement = tree_insert.insertHtmlVoidElement;
    pub const insertImplicitHtml = tree_insert.insertImplicitHtml;
    pub const cloneAttrs = tree_insert.cloneAttrs;
    pub const mergeMissingAttrs = tree_insert.mergeMissingAttrs;

    pub const pushActiveFormattingMarker = tree_formatting.pushActiveFormattingMarker;
    pub const pushActiveFormattingElement = tree_formatting.pushActiveFormattingElement;
    pub const clearActiveFormattingToLastMarker = tree_formatting.clearActiveFormattingToLastMarker;
    pub const findActiveFormattingTag = tree_formatting.findActiveFormattingTag;
    pub const findActiveFormattingNode = tree_formatting.findActiveFormattingNode;
    pub const reconstructActiveFormattingElements = tree_formatting.reconstructActiveFormattingElements;
    pub const runAdoptionAgency = tree_formatting.runAdoptionAgency;
    pub const anyOtherEndTagInBody = tree_formatting.anyOtherEndTagInBody;

    pub const adjustedCurrentNode = tree_foreign.adjustedCurrentNode;
    pub const shouldUseForeignContentRules = tree_foreign.shouldUseForeignContentRules;
    pub const adjustForeignAttrs = tree_foreign.adjustForeignAttrs;
    pub const processForeignToken = tree_foreign.processForeignToken;

    pub const modeInitial = mode_head.modeInitial;
    pub const modeBeforeHtml = mode_head.modeBeforeHtml;
    pub const modeBeforeHead = mode_head.modeBeforeHead;
    pub const modeInHead = mode_head.modeInHead;
    pub const modeInHeadNoscript = mode_head.modeInHeadNoscript;
    pub const modeAfterHead = mode_head.modeAfterHead;
    pub const modeText = mode_head.modeText;

    pub const modeInBody = mode_body.modeInBody;

    pub const modeInTable = mode_table.modeInTable;
    pub const modeInTableText = mode_table.modeInTableText;
    pub const modeInCaption = mode_table.modeInCaption;
    pub const modeInColumnGroup = mode_table.modeInColumnGroup;
    pub const modeInTableBody = mode_table.modeInTableBody;
    pub const modeInRow = mode_table.modeInRow;
    pub const closeCell = mode_table.closeCell;
    pub const modeInCell = mode_table.modeInCell;

    pub const modeInSelect = mode_select.modeInSelect;
    pub const modeInSelectInTable = mode_select.modeInSelectInTable;
    pub const modeInTemplate = mode_select.modeInTemplate;

    pub const modeAfterBody = mode_after_body.modeAfterBody;
    pub const modeInFrameset = mode_after_body.modeInFrameset;
    pub const modeAfterFrameset = mode_after_body.modeAfterFrameset;
    pub const modeAfterAfterBody = mode_after_body.modeAfterAfterBody;
    pub const modeAfterAfterFrameset = mode_after_body.modeAfterAfterFrameset;
};
