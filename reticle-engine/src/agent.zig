//! Agent-facing view of the displayed page: `observe` lists the controls a person could use and
//! `act` performs one action on one of them through the same input path a person's events take.
//!
//! Every action names the document and revision it was planned against. Any difference refuses
//! the action before a single event is dispatched.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const html_mod = @import("html");
const layout_mod = @import("layout");
const render_mod = @import("render");
const devtools_mod = @import("devtools");
const engine_mod = @import("engine.zig");

const json_rpc = devtools_mod.json_rpc;
const a11y = devtools_mod.a11y;
const input = devtools_mod.input;
const BrowserEngine = engine_mod.BrowserEngine;
const Dom = dom_runtime_mod.Dom;
const NodeId = dom_runtime_mod.NodeId;
const none = dom_runtime_mod.none;
const forms = dom_runtime_mod.forms;
const Rects = dom_runtime_mod.NodeTable.PerNode(?layout_mod.Rect);

pub const max_controls: usize = 1024;

pub const Refusal = enum {
    stale_document,
    stale_revision,
    unknown_control,
    disabled,
    hidden,
    outside_viewport,
    covered,
    not_editable,
    not_focusable,
    no_such_option,

    pub fn message(self: Refusal) []const u8 {
        return switch (self) {
            .stale_document => "Refused: documentId does not match the displayed document",
            .stale_revision => "Refused: revision does not match the displayed page",
            .unknown_control => "Refused: nodeId is not a control on the displayed page",
            .disabled => "Refused: control is disabled",
            .hidden => "Refused: control is not displayed",
            .outside_viewport => "Refused: control is outside the viewport",
            .covered => "Refused: control is covered by another element",
            .not_editable => "Refused: control does not accept text",
            .not_focusable => "Refused: control cannot take focus",
            .no_such_option => "Refused: control has no enabled option with that value or label",
        };
    }
};

pub const Action = union(enum) {
    click,
    /// Clicks the control when it is not focused yet, then types until it loses focus.
    type_text: []const u8,
    /// Like `type_text`, but in place of what the field holds.
    fill: []const u8,
    /// Chooses the option of a `select` with this value, or else with this label.
    select: []const u8,
    /// Focuses the control when needed, then presses and releases one key.
    press: input.KeyInput,
};

pub const Request = struct {
    document_id: []const u8,
    revision: u64,
    /// What the client calls the node. Only in the document of `document_id` does it name one.
    node: u64,
    /// What the client calls node 0 of the displayed document.
    first_node: u64 = 0,
    action: Action,
};

pub const Result = union(enum) {
    refused: Refusal,
    performed: input.Outcome,
};

const DocumentIdBuffer = [32]u8;

fn formatDocumentId(buf: *DocumentIdBuffer, id: u64) []const u8 {
    return std.fmt.bufPrint(buf, "doc-{d}", .{id}) catch unreachable;
}

/// `first_node` is what the client calls node 0, as for `observeJson`.
pub fn parseAct(params: ?std.json.ObjectMap, first_node: u64) input.Parsed(Request) {
    const document_id = json_rpc.getStringParam(params, "documentId") orelse return .{ .invalid = "Missing documentId" };
    const revision_i = json_rpc.getIntParam(params, "revision") orelse return .{ .invalid = "Missing revision" };
    const revision = std.math.cast(u64, revision_i) orelse return .{ .invalid = "Invalid revision" };
    const node_i = json_rpc.getIntParam(params, "nodeId") orelse return .{ .invalid = "Missing nodeId" };
    const node = std.math.cast(u64, node_i) orelse return .{ .invalid = "Invalid nodeId" };
    // 0 is no node, unless the client counts from there.
    if (node == 0 and first_node != 0) return .{ .invalid = "Invalid nodeId" };
    const name = json_rpc.getStringParam(params, "action") orelse return .{ .invalid = "Missing action" };

    const action: Action = if (std.mem.eql(u8, name, "click"))
        .click
    else if (std.mem.eql(u8, name, "type"))
        .{ .type_text = json_rpc.getStringParam(params, "text") orelse return .{ .invalid = "Missing text" } }
    else if (std.mem.eql(u8, name, "fill"))
        .{ .fill = json_rpc.getStringParam(params, "text") orelse return .{ .invalid = "Missing text" } }
    else if (std.mem.eql(u8, name, "select"))
        .{ .select = json_rpc.getStringParam(params, "option") orelse return .{ .invalid = "Missing option" } }
    else if (std.mem.eql(u8, name, "press")) blk: {
        const key = json_rpc.getStringParam(params, "key") orelse return .{ .invalid = "Missing key" };
        break :blk .{ .press = input.keyDownFor(key) orelse return .{ .invalid = "Unsupported key" } };
    } else return .{ .invalid = "Unsupported action" };

    return .{ .ok = .{
        .document_id = document_id,
        .revision = revision,
        .node = node,
        .first_node = first_node,
        .action = action,
    } };
}

pub fn act(engine: *BrowserEngine, request: Request) !Result {
    const st = engine.state;
    var id_buf: DocumentIdBuffer = undefined;
    if (!std.mem.eql(u8, request.document_id, formatDocumentId(&id_buf, engine.documentId()))) {
        return refuse(engine, .stale_document);
    }
    if (request.revision != try engine.documentRevision()) return refuse(engine, .stale_revision);

    const index = std.math.sub(u64, request.node, request.first_node) catch return refuse(engine, .unknown_control);
    const node = std.math.cast(NodeId, index) orelse return refuse(engine, .unknown_control);
    if (!st.dom.isConnected(node) or !isControl(&st.dom, node)) return refuse(engine, .unknown_control);
    if (st.dom.isElementDisabled(node)) return refuse(engine, .disabled);
    var option: usize = 0;
    switch (request.action) {
        .click => {},
        .select => |wanted| option = try findOption(st.allocator, &st.dom, node, wanted) orelse return refuse(engine, .no_such_option),
        .type_text, .fill => if (!input.isTextEditable(&st.dom, node)) return refuse(engine, .not_editable),
        .press => if (!st.dom.isFocusable(node)) return refuse(engine, .not_focusable),
    }

    const page = try engine.ensureLayout();
    const rects = try paintedRects(st.allocator, &st.dom, page);
    defer rects.deinit(st.allocator);
    const point = switch (locate(engine, page, node, rects.get(node) orelse null)) {
        .refused => |reason| return refuse(engine, reason),
        .point => |p| p,
    };

    var buf: [32]u8 = undefined;
    const detail = std.fmt.bufPrint(&buf, "{s} node={d}", .{ @tagName(request.action), node }) catch unreachable;
    try st.devtools.trace.recordWithOrigin(st.epoch_s, st.timers.now_ms, .input, "Agent.act", detail, .agent);

    switch (request.action) {
        .click => return .{ .performed = try clickPoint(engine, point) },
        .select => return .{ .performed = try engine.chooseOption(node, option, .agent) },
        .type_text, .fill => |text| {
            var out = input.Outcome{ .hit = true, .target = node };
            if (st.dom.activeElement() != node) {
                out = try clickPoint(engine, point);
                // A listener may have navigated or moved focus; never type somewhere else.
                if (out.navigated or st.dom.activeElement() != node) return .{ .performed = out };
            }
            if (request.action == .fill) {
                const document = engine.documentId();
                try engine.selectFieldText(node, .agent);
                out.navigated = engine.documentId() != document;
                if (out.navigated or st.dom.activeElement() != node) return .{ .performed = out };
                if (text.len == 0) {
                    var erase = input.keyDownFor("Backspace").?;
                    erase.only_target = node;
                    out.navigated = (try engine.dispatchKeyInput(erase, .agent)).navigated;
                    if (out.navigated) return .{ .performed = out };
                    erase.kind = .key_up;
                    out.navigated = (try engine.dispatchKeyInput(erase, .agent)).navigated;
                    return .{ .performed = out };
                }
            }
            const typed = try engine.typeTextInto(node, text, .agent);
            out.typed_characters = typed.typed_characters;
            out.text_inserted = typed.text_inserted;
            out.default_prevented = out.default_prevented or typed.default_prevented;
            out.navigated = typed.navigated;
            out.submitted = out.submitted or typed.submitted;
            return .{ .performed = out };
        },
        .press => |key| {
            var key_down = key;
            key_down.only_target = node;
            const doc_id = engine.documentId();
            if (st.dom.activeElement() != node) {
                _ = try engine.focusNode(node);
                const replaced = engine.documentId() != doc_id;
                if (replaced or st.dom.activeElement() != node) {
                    return .{ .performed = .{ .target = node, .navigated = replaced } };
                }
            }
            var out = try engine.dispatchKeyInput(key_down, .agent);
            // The key is released wherever the press led, even on another page.
            var key_up = key_down;
            key_up.kind = .key_up;
            key_up.text = "";
            const up = try engine.dispatchKeyInput(key_up, .agent);
            if (out.navigated) return .{ .performed = out };
            out.clicked = out.clicked or up.clicked;
            out.default_prevented = out.default_prevented or up.default_prevented;
            out.navigated = up.navigated;
            out.submitted = out.submitted or up.submitted;
            return .{ .performed = out };
        },
    }
}

/// Null for a control that is no `select`. A disabled option cannot be chosen.
fn findOption(allocator: std.mem.Allocator, doc: *const Dom, node: NodeId, wanted: []const u8) !?usize {
    const n = doc.get(node).?;
    if (!std.mem.eql(u8, n.tag, "select")) return null;
    var labelled: ?usize = null;
    var index: usize = 0;
    var next = forms.nextOption(doc, node, null);
    while (next) |option| : (next = forms.nextOption(doc, node, option)) {
        defer index += 1;
        if (forms.isDisabled(doc, option)) continue;
        const value = try forms.optionValue(doc, allocator, option);
        defer allocator.free(value);
        if (std.mem.eql(u8, value, wanted)) return index;
        const label = try doc.getTextContent(allocator, option);
        defer allocator.free(label);
        if (labelled == null and std.mem.eql(u8, std.mem.trim(u8, label, " \t\r\n"), wanted)) labelled = index;
    }
    return labelled;
}

fn clickPoint(engine: *BrowserEngine, point: [2]f32) !input.Outcome {
    const res = try engine.clickAs(point[0], point[1], .agent);
    return .{
        .hit = res.hit,
        .target = res.dom_node,
        .clicked = res.clicked,
        .default_prevented = res.default_prevented,
        .navigated = res.navigated,
        .submitted = res.submitted,
    };
}

fn refuse(engine: *BrowserEngine, reason: Refusal) !Result {
    const st = engine.state;
    try st.devtools.trace.recordWithOrigin(st.epoch_s, st.timers.now_ms, .input, "Agent.refused", @tagName(reason), .agent);
    return .{ .refused = reason };
}

/// Writes `{documentId, revision, url, controls, truncated}`. Controls that are not displayed
/// are left out; displayed ones that cannot be used right now carry a `blocked` reason.
pub fn observeJson(engine: *BrowserEngine, allocator: std.mem.Allocator, first_node: u64) ![]u8 {
    const st = engine.state;
    const revision = try engine.documentRevision();
    const page = try engine.ensureLayout();
    const rects = try paintedRects(allocator, &st.dom, page);
    defer rects.deinit(allocator);

    var w = json_rpc.JsonWriter.init(allocator);
    errdefer w.deinit();
    var id_buf: DocumentIdBuffer = undefined;
    try w.raw("{\"documentId\":");
    try w.string(formatDocumentId(&id_buf, engine.documentId()));
    try w.raw(",\"revision\":");
    try w.int(revision);
    try w.raw(",\"url\":");
    try w.string(st.current_url);
    try w.raw(",\"controls\":[");

    var controls: std.ArrayList(NodeId) = .empty;
    defer controls.deinit(allocator);
    try collectControls(allocator, &st.dom, st.dom.root, rects, &controls, 0);
    const truncated = controls.items.len > max_controls;
    for (controls.items[0..@min(controls.items.len, max_controls)], 0..) |id, i| {
        if (i > 0) try w.byte(',');
        try writeControl(engine, allocator, &w, page, id, first_node + id, rects.ptr(id).*.?);
    }
    try w.raw("],\"truncated\":");
    try w.boolean(truncated);
    try w.byte('}');
    return w.toOwnedSlice();
}

fn writeControl(
    engine: *BrowserEngine,
    allocator: std.mem.Allocator,
    w: *json_rpc.JsonWriter,
    page: *const render_mod.PageContext,
    id: NodeId,
    number: u64,
    rect: layout_mod.Rect,
) !void {
    const doc = &engine.state.dom;
    const n = doc.get(id).?;
    try w.raw("{\"nodeId\":");
    try w.int(number);
    try w.raw(",\"role\":");
    try w.string(a11y.computeRole(doc, id, n));
    try w.raw(",\"name\":");
    const name = try controlName(allocator, doc, id);
    defer allocator.free(name);
    try w.string(name);

    if (hasValue(doc, id)) {
        const value = try dom_runtime_mod.forms.getValue(doc, allocator, id);
        defer allocator.free(value);
        try w.raw(",\"value\":");
        try w.string(value);
    }
    if (isCheckable(doc, id)) {
        try w.raw(",\"checked\":");
        try w.boolean(dom_runtime_mod.forms.isChecked(doc, id));
    }
    try w.raw(",\"focused\":");
    try w.boolean(doc.activeElement() == id);
    try w.raw(",\"editable\":");
    try w.boolean(input.isTextEditable(doc, id));
    const disabled = doc.isElementDisabled(id);
    try w.raw(",\"disabled\":");
    try w.boolean(disabled);
    const blocked: ?Refusal = if (disabled) .disabled else switch (locate(engine, page, id, rect)) {
        .refused => |reason| reason,
        .point => null,
    };
    if (blocked) |reason| {
        try w.raw(",\"blocked\":");
        try w.string(@tagName(reason));
    }
    try w.raw(",\"boundingBox\":{\"x\":");
    try w.float(rect.x);
    try w.raw(",\"y\":");
    try w.float(rect.y);
    try w.raw(",\"width\":");
    try w.float(rect.w);
    try w.raw(",\"height\":");
    try w.float(rect.h);
    try w.raw("}}");
}

fn typeIs(doc: *const Dom, id: NodeId, name: []const u8) bool {
    return std.ascii.eqlIgnoreCase(doc.getAttribute(id, "type") orelse "text", name);
}

fn isInputTag(doc: *const Dom, id: NodeId) bool {
    return std.mem.eql(u8, doc.get(id).?.tag, "input");
}

fn isCheckable(doc: *const Dom, id: NodeId) bool {
    return isInputTag(doc, id) and (typeIs(doc, id, "checkbox") or typeIs(doc, id, "radio"));
}

fn hasValue(doc: *const Dom, id: NodeId) bool {
    const tag = doc.get(id).?.tag;
    if (std.mem.eql(u8, tag, "textarea") or std.mem.eql(u8, tag, "select")) return true;
    // The screen shows a password only as dots, so its value is not part of the observation.
    return isInputTag(doc, id) and !isCheckable(doc, id) and !typeIs(doc, id, "password");
}

fn isControl(doc: *const Dom, id: NodeId) bool {
    const n = doc.get(id) orelse return false;
    if (n.kind != .element) return false;
    if (input.isFormControl(doc, id)) return !(isInputTag(doc, id) and typeIs(doc, id, "hidden"));
    if (doc.isFocusable(id)) return true;
    const role = doc.getAttribute(id, "role") orelse return false;
    const interactive_roles = [_][]const u8{
        "button", "link",   "checkbox", "radio",   "switch",   "tab",
        "option", "slider", "menuitem", "textbox", "combobox",
    };
    for (interactive_roles) |r| {
        if (std.ascii.eqlIgnoreCase(role, r)) return true;
    }
    return false;
}

fn collectControls(
    allocator: std.mem.Allocator,
    doc: *const Dom,
    cur: NodeId,
    rects: Rects,
    out: *std.ArrayList(NodeId),
    depth: usize,
) !void {
    if (depth > doc.limits.max_depth or out.items.len > max_controls) return;
    const n = doc.get(cur) orelse return;
    if (rects.ptr(cur).* != null and isControl(doc, cur)) try out.append(allocator, cur);
    var child = n.first_child;
    while (child != none) : (child = doc.nodes.at(child).next_sibling) {
        try collectControls(allocator, doc, child, rects, out, depth + 1);
    }
}

fn controlName(allocator: std.mem.Allocator, doc: *const Dom, id: NodeId) ![]u8 {
    const own = try a11y.computeAccessibleName(allocator, doc, id, doc.get(id).?);
    if (own.len > 0) return own;
    allocator.free(own);
    if (isInputTag(doc, id) and (typeIs(doc, id, "submit") or typeIs(doc, id, "button") or typeIs(doc, id, "reset"))) {
        return allocator.dupe(u8, doc.getAttribute(id, "value") orelse "");
    }
    const label = try findLabel(allocator, doc, id) orelse return allocator.dupe(u8, "");
    var text: std.ArrayList(u8) = .empty;
    defer text.deinit(allocator);
    try appendLabelText(allocator, doc, label, id, &text, 0);
    return allocator.dupe(u8, std.mem.trim(u8, text.items, " \t\r\n"));
}

/// The options of a select and the text in a textarea do not name the control, even inside its label.
fn appendLabelText(allocator: std.mem.Allocator, doc: *const Dom, cur: NodeId, labeled: NodeId, text: *std.ArrayList(u8), depth: usize) !void {
    if (cur == labeled or depth > doc.limits.max_depth) return;
    const n = doc.get(cur) orelse return;
    if (n.kind == .text) return text.appendSlice(allocator, n.text);
    var child = n.first_child;
    while (child != none) : (child = doc.nodes.at(child).next_sibling) try appendLabelText(allocator, doc, child, labeled, text, depth + 1);
}

fn findLabel(allocator: std.mem.Allocator, doc: *const Dom, id: NodeId) !?NodeId {
    var cur = doc.get(id).?.parent;
    var steps: usize = 0;
    while (cur != none and steps <= doc.limits.max_depth) : (steps += 1) {
        const n = doc.get(cur) orelse break;
        if (n.kind == .element and std.mem.eql(u8, n.tag, "label")) return cur;
        cur = n.parent;
    }
    const elem_id = doc.getAttribute(id, "id") orelse return null;
    const labels = try doc.getElementsByTagName(allocator, "label");
    defer allocator.free(labels);
    for (labels) |label| {
        if (std.mem.eql(u8, doc.getAttribute(label, "for") orelse continue, elem_id)) return label;
    }
    return null;
}

const Location = union(enum) {
    refused: Refusal,
    point: [2]f32,
};

/// Picks a viewport point where a press lands on `node` itself or its contents, but not on
/// another control inside it.
fn locate(
    engine: *const BrowserEngine,
    page: *const render_mod.PageContext,
    node: NodeId,
    painted: ?layout_mod.Rect,
) Location {
    const rect = painted orelse return .{ .refused = .hidden };
    const st = engine.state;
    const visible = rect.intersect(.{
        .w = @floatFromInt(st.options.viewport_width),
        .h = @floatFromInt(st.options.viewport_height),
    });
    if (visible.w <= 0 or visible.h <= 0) return .{ .refused = .outside_viewport };

    // Centre first, then a grid, so a partly covered control stays usable where it shows.
    const fractions = [_]f32{ 0.5, 0.25, 0.75, 0.1, 0.9 };
    for (fractions) |fy| {
        for (fractions) |fx| {
            const x = visible.x + visible.w * fx;
            const y = visible.y + visible.h * fy;
            const hit = engine_mod.hitTestLaidOut(page, x, y) orelse continue;
            if (reachesControl(&st.dom, hit, node)) return .{ .point = .{ x, y } };
        }
    }
    return .{ .refused = .covered };
}

/// Whether a press on `hit` belongs to `node` and not to another control nested inside it.
fn reachesControl(doc: *const Dom, hit: NodeId, node: NodeId) bool {
    var cur = hit;
    var steps: usize = 0;
    while (steps <= 2 * doc.limits.max_depth) : (steps += 1) {
        if (cur == node) return true;
        const n = doc.get(cur) orelse return false;
        if (isControl(doc, cur)) return false;
        // A label passes its click on to the control it names.
        if (n.kind == .element and std.mem.eql(u8, n.tag, "label")) {
            const labeled = dom_runtime_mod.forms.labeledControl(doc, cur);
            // A click on a meter, say, does nothing.
            if (labeled) |control| if (control != node and isControl(doc, control)) return false;
        }
        cur = dom_runtime_mod.shadow.flatParent(doc, cur);
    }
    return false;
}

/// Painted viewport bounds of every live element, by its node. An element's bounds
/// include its descendants. Elements that paint nothing visible stay null, as do those that an
/// opacity on them or around them makes invisible.
fn paintedRects(
    allocator: std.mem.Allocator,
    doc: *const Dom,
    page: *const render_mod.PageContext,
) !Rects {
    const rects = try doc.nodes.perNode(?layout_mod.Rect, allocator, null);
    errdefer rects.deinit(allocator);

    var transforms: std.ArrayList(render_mod.Affine2D) = .empty;
    defer transforms.deinit(allocator);
    var opacities: std.ArrayList(f32) = .empty;
    defer opacities.deinit(allocator);
    for (page.render_list.commands.items) |cmd| {
        const opacity = if (opacities.items.len > 0) opacities.items[opacities.items.len - 1] else 1.0;
        const top = if (transforms.items.len > 0) transforms.items[transforms.items.len - 1] else render_mod.Affine2D.identity;
        switch (cmd.kind) {
            .push_transform => try transforms.append(allocator, top.multiply(cmd.matrix)),
            .pop_transform => _ = transforms.pop(),
            .push_layer => try opacities.append(allocator, opacity * layerOpacity(cmd)),
            .pop_layer => _ = opacities.pop(),
            .fill_rect, .rounded_rect, .stroke_rect, .draw_text, .draw_image => {
                if (cmd.rect.w <= 0 or cmd.rect.h <= 0) continue;
                // Less than half of the smallest step a pixel can take.
                if (opacity * 255 < 0.5) continue;
                if (cmd.node_id >= page.layout_to_dom.items.len) continue;
                if (!page.tree.nodes.items[cmd.node_id].style.visible) continue;
                const render_id = page.layout_to_dom.items[cmd.node_id];
                if (render_id == html_mod.tree.none) continue;
                const painted = transformedBounds(top, cmd.rect);
                var cur = engine_mod.resolveRenderHitToDom(page, render_id) orelse continue;
                var steps: usize = 0;
                while (cur != none and steps <= 2 * doc.limits.max_depth) : (steps += 1) {
                    const rect = rects.ptr(cur);
                    rect.* = if (rect.*) |old| unite(old, painted) else painted;
                    cur = dom_runtime_mod.shadow.flatParent(doc, cur);
                }
            },
            else => {},
        }
    }
    return rects;
}

/// What a layer lets through of what is painted in it.
fn layerOpacity(cmd: render_mod.RenderCommand) f32 {
    var opacity = cmd.opacity;
    for (cmd.filters.ops[0..cmd.filters.len]) |op| switch (op) {
        .opacity => |amount| opacity *= amount,
        else => {},
    };
    return opacity;
}

fn transformedBounds(m: render_mod.Affine2D, r: layout_mod.Rect) layout_mod.Rect {
    const corners = [_]@TypeOf(m.apply(0, 0)){
        m.apply(r.x, r.y),
        m.apply(r.right(), r.y),
        m.apply(r.x, r.bottom()),
        m.apply(r.right(), r.bottom()),
    };
    var x0 = corners[0].x;
    var y0 = corners[0].y;
    var x1 = x0;
    var y1 = y0;
    for (corners[1..]) |c| {
        x0 = @min(x0, c.x);
        y0 = @min(y0, c.y);
        x1 = @max(x1, c.x);
        y1 = @max(y1, c.y);
    }
    return .{ .x = x0, .y = y0, .w = x1 - x0, .h = y1 - y0 };
}

fn unite(a: layout_mod.Rect, b: layout_mod.Rect) layout_mod.Rect {
    const x = @min(a.x, b.x);
    const y = @min(a.y, b.y);
    return .{ .x = x, .y = y, .w = @max(a.right(), b.right()) - x, .h = @max(a.bottom(), b.bottom()) - y };
}
