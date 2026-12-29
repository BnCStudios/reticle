const std = @import("std");
const turret = @import("turret");
const dom_runtime = @import("dom_runtime");
const engine_mod = @import("engine");
const state_mod = @import("state.zig");
const actions = @import("actions.zig");
const cookies = @import("tools_cookies.zig");

const Call = turret.registry.Call;
const Dom = dom_runtime.Dom;
const NodeId = dom_runtime.NodeId;
const forms = dom_runtime.forms;

pub const Forms = struct {
    pub const docs = .{
        .fill = "Replace the text of one or more fields of an observation, one after the other",
        .select = "Choose an option by its value or label",
        .submit = "Submit the form that a control belongs to, with its default button",
    };

    const Field = struct { node: u32, text: ?[]const u8 = null, secret: ?turret.data.SecretHandle = null };
    const Filled = struct {
        done: actions.Done,
        /// Whether each field holds exactly what was typed. A page can shorten or refuse it.
        kept: []const bool,
    };

    pub fn fill(call: *Call, args: struct { at: []const u8, fields: []const Field, timeout_ms: u32 = state_mod.default_settle_ms }) !Filled {
        if (args.fields.len == 0) return call.raise(error.InvalidArguments, "`fields` is empty", .{});
        const tab = try actions.fresh(call, args.at);
        const engine = tab.engine();
        const texts = try call.arena.alloc([]const u8, args.fields.len);
        const identities = try call.arena.alloc(u64, args.fields.len);
        for (args.fields, texts, identities) |field, *text, *identity| {
            text.* = if (field.secret) |handle|
                (if (field.text == null) try cookies.valueFor(call, tab, handle) else return call.raise(error.InvalidArguments, "a field takes `text` or `secret`, not both", .{}))
            else
                field.text orelse return call.raise(error.InvalidArguments, "a field needs a `text`", .{});
            identity.* = try actions.identityOf(call, tab, field.node);
        }
        const document = engine.documentId();
        var last: engine_mod.input.Outcome = .{};
        for (args.fields, texts, identities, 0..) |field, text, identity, i| {
            // The page hears of every field and may put something else in place of the next one.
            if (i > 0 and try actions.identityOf(call, tab, field.node) != identity) return actions.changed(call);
            last = try actions.perform(call, tab, field.node, .{ .fill = text });
        }
        const kept = try call.arena.alloc(bool, args.fields.len);
        for (args.fields, texts, kept) |field, text, *same| {
            same.* = false;
            if (engine.documentId() != document or !engine.dom().isConnected(field.node)) continue;
            same.* = std.mem.eql(u8, text, try forms.getText(engine.dom(), call.arena, field.node));
        }
        return .{ .done = try actions.finish(call, tab, last, args.timeout_ms), .kept = kept };
    }

    pub fn select(call: *Call, args: struct { at: []const u8, node: u32, option: []const u8, timeout_ms: u32 = state_mod.default_settle_ms }) !actions.Done {
        const tab = try actions.fresh(call, args.at);
        return actions.finish(call, tab, try actions.perform(call, tab, args.node, .{ .select = args.option }), args.timeout_ms);
    }

    pub fn submit(call: *Call, args: struct { at: []const u8, node: u32, timeout_ms: u32 = state_mod.default_settle_ms }) !actions.Done {
        const tab = try actions.fresh(call, args.at);
        const doc = tab.engine().dom();
        const form = formOf(doc, args.node) orelse return call.raise(error.NoForm, "this control belongs to no form", .{});
        const outcome = if (isSubmitButton(doc, args.node))
            try actions.perform(call, tab, args.node, .click)
        else if (defaultButton(doc, doc.root, form, 0)) |button|
            try actions.perform(call, tab, button, .click)
        else
            try actions.perform(call, tab, args.node, .{ .press = engine_mod.input.keyDownFor("Enter").? });
        return actions.finish(call, tab, outcome, args.timeout_ms);
    }
};

fn formOf(doc: *const Dom, node: NodeId) ?NodeId {
    if (doc.get(node) == null) return null;
    return forms.formOwner(doc, node) orelse forms.findAncestorForm(doc, node);
}

fn isSubmitButton(doc: *const Dom, node: NodeId) bool {
    const n = doc.get(node) orelse return false;
    if (n.kind != .element) return false;
    const kind = doc.getAttribute(node, "type") orelse "";
    if (std.mem.eql(u8, n.tag, "button")) return !std.ascii.eqlIgnoreCase(kind, "button") and !std.ascii.eqlIgnoreCase(kind, "reset");
    return std.mem.eql(u8, n.tag, "input") and (std.ascii.eqlIgnoreCase(kind, "submit") or std.ascii.eqlIgnoreCase(kind, "image"));
}

/// HTML: the first submit button of the form in tree order.
fn defaultButton(doc: *const Dom, node: NodeId, form: NodeId, depth: usize) ?NodeId {
    if (depth > doc.limits.max_depth) return null;
    const n = doc.get(node) orelse return null;
    if (isSubmitButton(doc, node) and forms.formOwner(doc, node) == form) return node;
    var child = n.first_child;
    while (child != dom_runtime.none) : (child = doc.nodes.at(child).next_sibling) {
        if (defaultButton(doc, child, form, depth + 1)) |found| return found;
    }
    return null;
}
