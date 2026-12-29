//! `CSSStyleSheet`: the sheets of `<style>` and `<link>`, those that script makes, and
//! `adoptedStyleSheets`. The document knows the text of the sheet of an element, see
//! `style_sheets.zig` of `dom_runtime`; the rules here are made of it when script asks for them.
//! What script does to them becomes text again once somebody needs the styles: `flush`.

const std = @import("std");
const css_mod = @import("css");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const computed_style = @import("../computed_style.zig");
const css_rules = @import("css_rules.zig");
const host_fn_mod = @import("host_fn.zig");
const inline_style = @import("inline_style.zig");
const media_list = @import("media_list.zig");
const members = @import("members.zig");
const node_state = @import("node_state.zig");

const Bridge = bridge_mod.Bridge;
const Call = members.Call;
const JsArray = js_mod.value.JsArray;
const JsObject = js_mod.value.JsObject;
const NodeId = dom_runtime_mod.NodeId;
const Rule = css_rules.Rule;
const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;
const accessor = members.accessor;
const boolean = members.boolean;
const getter = members.getter;
const internal = js_mod.internal;
const method = members.method;
const rules_mod = css_mod.rules;

pub const base: []const members.Member = &.{
    getter("type", sheetType),
    getter("href", href),
    getter("ownerNode", ownerNode),
    getter("parentStyleSheet", noParent),
    getter("title", title),
    accessor("media", media, setMedia),
    accessor("disabled", disabled, setDisabled),
};

pub const own: []const members.Member = &.{
    getter("ownerRule", noParent),
    getter("cssRules", cssRules),
    getter("rules", cssRules),
    method("addRule", 0, addRule),
    method("deleteRule", 1, deleteRule),
    method("insertRule", 1, insertRule),
    method("removeRule", 0, removeRule),
    method("replace", 1, replace),
    method("replaceSync", 1, replaceSync),
};

/// Of a `<style>`.
pub const style_element: []const members.Member = &.{
    getter("sheet", sheetOfThis),
    accessor("disabled", elementDisabled, setElementDisabled),
    accessor("media", Attribute("media").get, Attribute("media").set),
    accessor("type", Attribute("type").get, Attribute("type").set),
};

/// Of the other nodes that have a sheet.
pub const linking_element: []const members.Member = &.{
    getter("sheet", sheetOfThis),
    accessor("media", Attribute("media").get, Attribute("media").set),
};

pub const instruction: []const members.Member = &.{getter("sheet", sheetOfThis)};

/// Of a document and a shadow root.
pub const scope: []const members.Member = &.{
    accessor("adoptedStyleSheets", adoptedStyleSheets, setAdoptedStyleSheets),
};

/// Where the numbers of the sheets that script made begin. Those before are of elements.
const first_made: u64 = 1 << 32;

pub const Sheet = struct {
    object: ?*JsObject = null,
    /// The element, or null for one that script made.
    owner: ?*JsObject = null,
    /// `sheet_version` of the element. When it has another one, this sheet is no longer its sheet.
    version: u32 = 0,
    is_readable: bool = true,
    href: ?[]const u8 = null,
    title: ?[]const u8 = null,
    /// What the rules are made of, until they are.
    text: []const u8 = "",
    is_parsed: bool = false,
    rules: std.ArrayListUnmanaged(*Rule) = .empty,
    list: ?*JsObject = null,
    /// The media list as text, and its queries.
    media_text: []const u8 = "",
    media: []const []const u8 = &.{},
    media_object: ?*JsObject = null,
    is_disabled: bool = false,
    /// It waits in `Bridge.changed_sheets`.
    is_listed: bool = false,
    /// Counts what script did to it.
    edits: u32 = 0,
    /// Of one that script made: no other has the same.
    number: u32 = 0,
    /// The rules of one that script made as the cascade reads them, as of `written_edits`.
    written: []const u8 = "",
    written_edits: ?u32 = null,
};

const Sheets = internal.Slot(struct { sheet: *Sheet }, "CSSStyleSheet");

pub fn of(val: Value) ?*Sheet {
    return if (Sheets.of(val)) |state| state.sheet else null;
}

/// The element that a sheet came from.
pub fn nodeOf(val: Value) ?NodeId {
    return ownerIn(of(val) orelse return null);
}

pub fn ownerIn(sheet: *const Sheet) ?NodeId {
    return host_fn_mod.extractNodeId(.{ .object = sheet.owner orelse return null });
}

pub fn isSheet(val: Value) bool {
    return Sheets.of(val) != null;
}

fn receiver(it: *Call) *Sheet {
    return of(it.this).?;
}

pub fn objectOf(bridge: *Bridge, sheet: *Sheet) !*JsObject {
    if (sheet.object == null) {
        sheet.object = (try Sheets.create(&bridge.js.inner, try bridge.interfacePrototype(.CSSStyleSheet), .{ .sheet = sheet })).object;
    }
    return sheet.object.?;
}

/// The element whose sheet this is now.
pub fn elementOf(bridge: *Bridge, sheet: *const Sheet) ?NodeId {
    const id = host_fn_mod.extractNodeId(.{ .object = sheet.owner orelse return null }).?;
    const node = bridge.dom.get(id) orelse return null;
    return if (node.sheet_version == sheet.version and bridge.dom.hasSheet(id) and bridge.dom.isInDocument(id)) id else null;
}

/// Whether `id` has a sheet: it is in the document and no policy of the page is against it.
pub fn elementHasSheet(bridge: *Bridge, id: NodeId) !bool {
    const doc = bridge.dom;
    if (!doc.hasSheet(id) or !doc.isInDocument(id)) return false;
    const decisions = if (bridge.host.style_decisions) |f| try f(bridge.host.ctx) else null;
    return computed_style.sheetApplies(doc, decisions, id);
}

/// The sheet of an element that has one.
pub fn sheetOf(bridge: *Bridge, id: NodeId) !*Sheet {
    const vm = &bridge.js.inner;
    const doc = bridge.dom;
    const owner = (try bridge.wrapNode(id)).object;
    const kept = try node_state.stateOf(bridge, owner);
    if (kept.sheet) |sheet| if (sheet.version == doc.get(id).?.sheet_version) return sheet;

    const alloc = vm.heap.alloc();
    const text = (try doc.sheetText(alloc, id)).?;
    try vm.chargeBytes(text.len);
    const linked = if (doc.get(id).?.sheet) |known| known.linked else null;
    const name = doc.sheetTitle(id);
    const sheet = try alloc.create(Sheet);
    sheet.* = .{
        .owner = owner,
        .version = doc.get(id).?.sheet_version,
        .text = text,
        .is_readable = if (linked) |file| file.is_readable else true,
        .href = if (linked) |file| try alloc.dupe(u8, file.address) else null,
        .title = if (name.len > 0) try alloc.dupe(u8, name) else null,
        .is_disabled = doc.isSheetDisabled(id),
    };
    kept.sheet = sheet;
    return sheet;
}

fn sheetOfThis(it: *Call) !Value {
    if (!try elementHasSheet(it.bridge, it.id)) return .null_val;
    return .{ .object = try objectOf(it.bridge, try sheetOf(it.bridge, it.id)) };
}

fn elementDisabled(it: *Call) !Value {
    return boolean(try elementHasSheet(it.bridge, it.id) and it.dom().isSheetDisabled(it.id));
}

fn setElementDisabled(it: *Call) !Value {
    const is_disabled = it.arg(0).isTruthy();
    if (try elementHasSheet(it.bridge, it.id)) try disable(it, try sheetOf(it.bridge, it.id), is_disabled);
    return .undefined;
}

fn Attribute(comptime name: []const u8) type {
    return struct {
        fn get(it: *Call) !Value {
            return it.shared(it.dom().getAttribute(it.id, name) orelse "");
        }

        fn set(it: *Call) !Value {
            const text = try it.text(0);
            it.dom().setAttribute(it.id, name, text) catch |err| return it.bridge.refused(err, .undefined);
            return .undefined;
        }
    };
}

// The rules.

/// The rules of the sheet, which are read from its text the first time.
pub fn rulesOf(bridge: *Bridge, sheet: *Sheet) !*std.ArrayListUnmanaged(*Rule) {
    if (sheet.is_parsed) return &sheet.rules;
    var rules: std.ArrayListUnmanaged(*Rule) = .empty;
    try readRules(bridge, sheet, sheet.text, &rules);
    sheet.rules = rules;
    sheet.is_parsed = true;
    sheet.text = "";
    return &sheet.rules;
}

fn readRules(bridge: *Bridge, sheet: *Sheet, text: []const u8, out: *std.ArrayListUnmanaged(*Rule)) !void {
    const vm = &bridge.js.inner;
    try vm.chargeElements(inline_style.parseCost(text));
    var arena: std.heap.ArenaAllocator = .init(bridge.allocator);
    defer arena.deinit();
    const parsed = try rules_mod.parseSheet(arena.allocator(), text);
    try out.ensureTotalCapacity(vm.heap.alloc(), parsed.len);
    for (parsed) |rule| {
        if (sheet.owner == null and rule.head.kind == .import) continue;
        const made = try css_rules.make(vm, rule, null);
        made.sheet = sheet;
        out.appendAssumeCapacity(made);
    }
}

/// The rules for script, which sees none of a file of another origin.
fn readable(it: *Call) !*std.ArrayListUnmanaged(*Rule) {
    const sheet = receiver(it);
    if (!sheet.is_readable) return it.fail("SecurityError", "Cannot access rules", .{});
    return rulesOf(it.bridge, sheet);
}

/// Before script changes the sheet, so that nothing can fail after it.
pub fn beginChange(changer: *Bridge) !void {
    const bridge = changer.main();
    try bridge.changed_sheets.ensureUnusedCapacity(bridge.allocator, 1);
}

/// After script changed the rules.
pub fn noteChange(changer: *Bridge, sheet: *Sheet) void {
    const bridge = changer.main();
    sheet.edits +%= 1;
    if (sheet.owner == null) {
        if (bridge.adopted.count() > 0) bridge.dom.markDirty();
        return;
    }
    if (elementOf(bridge, sheet) == null) return;
    bridge.dom.markDirty();
    if (sheet.is_listed) return;
    sheet.is_listed = true;
    bridge.changed_sheets.appendAssumeCapacity(sheet);
}

fn cssRules(it: *Call) !Value {
    _ = try readable(it);
    const sheet = receiver(it);
    if (sheet.list == null) sheet.list = try css_rules.newList(it.bridge, .{ .sheet = sheet });
    return .{ .object = sheet.list.? };
}

fn insertRule(it: *Call) !Value {
    const text = try it.text(0);
    const index = if (it.arg(1) == .undefined) 0 else try it.index(1);
    try insert(it, text, index);
    return members.number(index);
}

fn insert(it: *Call, text: []const u8, index: usize) !void {
    const rules = try readable(it);
    const sheet = receiver(it);
    if (index > rules.items.len) {
        return it.fail("IndexSizeError", "The index provided ({d}) is larger than the maximum index ({d}).", .{ index, rules.items.len });
    }
    try it.vm.chargeElements(inline_style.parseCost(text) +| rules.items.len / 8);
    var arena: std.heap.ArenaAllocator = .init(it.bridge.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const parsed = try rules_mod.parseRule(a, text, .top, try css_rules.namespacesOf(it, a, rules.items)) orelse
        return it.fail("SyntaxError", "Failed to parse the rule '{s}'.", .{text});
    const kind = parsed.head.kind;
    if (kind == .import and sheet.owner == null) return it.fail("SyntaxError", "Can't insert @import rules into a constructed stylesheet.", .{});
    const order: Order = .read(rules.items);
    if (kind == .namespace and order.has_others) return it.fail("InvalidStateError", "Failed to insert the rule", .{});
    if (!order.allows(kind, index)) return it.fail("HierarchyRequestError", "Failed to insert the rule.", .{});

    const made = try css_rules.make(it.vm, parsed, null);
    try rules.ensureUnusedCapacity(it.vm.heap.alloc(), 1);
    try beginChange(it.bridge);
    made.sheet = sheet;
    rules.insertAssumeCapacity(index, made);
    noteChange(it.bridge, sheet);
}

/// Imports have to be first in a sheet, and namespaces next. Only `@layer a;` can come before.
const Order = struct {
    first_import: ?usize = null,
    imports_end: usize = 0,
    namespaces_end: usize = 0,
    /// Whether there is anything but imports, namespaces and layer statements.
    has_others: bool = false,

    fn read(rules: []const *Rule) Order {
        var self: Order = .{};
        for (rules, 0..) |rule, i| switch (rule.head.kind) {
            .import => {
                if (self.first_import == null) self.first_import = i;
                self.imports_end = i + 1;
                self.namespaces_end = i + 1;
            },
            .namespace => self.namespaces_end = i + 1,
            .layer_statement => {},
            else => {
                self.has_others = true;
                break;
            },
        };
        return self;
    }

    fn allows(self: Order, kind: rules_mod.Kind, index: usize) bool {
        return switch (kind) {
            .import => index <= self.imports_end,
            .namespace => index >= self.imports_end and (index <= self.namespaces_end or self.namespaces_end == 0),
            .layer_statement => index >= self.namespaces_end or index <= self.first_import orelse self.namespaces_end,
            else => index >= self.namespaces_end,
        };
    }
};

fn deleteRule(it: *Call) !Value {
    try delete(it, try it.index(0));
    return .undefined;
}

fn delete(it: *Call, index: usize) !void {
    const rules = try readable(it);
    const sheet = receiver(it);
    if (rules.items.len == 0) return it.fail("IndexSizeError", "Style sheet is empty (length 0).", .{});
    if (index >= rules.items.len) {
        return it.fail("IndexSizeError", "The index provided ({d}) is larger than the maximum index ({d}).", .{ index, rules.items.len - 1 });
    }
    if (rules.items[index].head.kind == .namespace and Order.read(rules.items).has_others) {
        return it.fail("InvalidStateError", "Failed to delete rule", .{});
    }
    try it.vm.chargeElements(rules.items.len / 8);
    try beginChange(it.bridge);
    rules.orderedRemove(index).sheet = null;
    noteChange(it.bridge, sheet);
}

fn addRule(it: *Call) !Value {
    const selector = if (it.arg(0) == .undefined) "undefined" else try it.text(0);
    const style = if (it.arg(1) == .undefined) "undefined" else try it.text(1);
    const given = if (it.arg(2) == .undefined) null else try it.index(2);
    const text = try std.fmt.allocPrint(it.bridge.allocator, "{s} {{ {s} }}", .{ selector, style });
    defer it.bridge.allocator.free(text);
    try insert(it, text, given orelse (try readable(it)).items.len);
    return members.number(@as(i32, -1));
}

fn removeRule(it: *Call) !Value {
    try delete(it, if (it.arg(0) == .undefined) 0 else try it.index(0));
    return .undefined;
}

fn replaceSync(it: *Call) !Value {
    const text = try it.text(0);
    try replaceAll(it, text);
    return .undefined;
}

fn replaceAll(it: *Call, text: []const u8) !void {
    const sheet = receiver(it);
    if (sheet.owner != null) return it.fail("NotAllowedError", "Can't call {s} on non-constructed CSSStyleSheets.", .{it.place.name});
    var rules: std.ArrayListUnmanaged(*Rule) = .empty;
    try readRules(it.bridge, sheet, text, &rules);
    for (sheet.rules.items) |rule| rule.sheet = null;
    sheet.rules = rules;
    sheet.is_parsed = true;
    noteChange(it.bridge, sheet);
}

/// Nothing has to be loaded for it, so the promise is settled at once.
fn replace(it: *Call) !Value {
    const promise = try it.vm.heap.newPromise();
    const text = try it.text(0);
    if (replaceAll(it, text)) |_| {
        try it.vm.resolvePromise(promise, it.this);
    } else |err| switch (err) {
        error.JsException => {
            const reason = it.vm.thrown orelse .undefined;
            it.vm.thrown = null;
            try it.vm.settlePromise(promise, false, reason);
        },
        else => return err,
    }
    return .{ .promise = promise };
}

// What a sheet says about itself.

fn sheetType(it: *Call) !Value {
    return it.shared("text/css");
}

fn href(it: *Call) !Value {
    return if (receiver(it).href) |text| it.string(text) else .null_val;
}

fn title(it: *Call) !Value {
    return if (receiver(it).title) |text| it.string(text) else .null_val;
}

fn ownerNode(it: *Call) !Value {
    return it.wrap(elementOf(it.bridge, receiver(it)) orelse return .null_val);
}

/// The sheets of imports are not loaded, so none is in another.
fn noParent(_: *Call) !Value {
    return .null_val;
}

fn media(it: *Call) !Value {
    const sheet = receiver(it);
    if (sheet.media_object == null) sheet.media_object = try media_list.create(it.bridge, .{ .sheet = sheet });
    return .{ .object = sheet.media_object.? };
}

fn setMedia(it: *Call) !Value {
    const text = try it.textOrEmpty(0);
    try media_list.setText(it, .{ .sheet = receiver(it) }, text);
    return .undefined;
}

fn disabled(it: *Call) !Value {
    const sheet = receiver(it);
    if (elementOf(it.bridge, sheet)) |id| return boolean(it.dom().isSheetDisabled(id));
    return boolean(sheet.is_disabled);
}

fn setDisabled(it: *Call) !Value {
    try disable(it, receiver(it), it.arg(0).isTruthy());
    return .undefined;
}

fn disable(it: *Call, sheet: *Sheet, is_disabled: bool) !void {
    if (elementOf(it.bridge, sheet)) |id| try it.dom().setSheetDisabled(id, is_disabled);
    if (sheet.is_disabled == is_disabled) return;
    sheet.is_disabled = is_disabled;
    if (sheet.owner == null) noteChange(it.bridge, sheet);
}

/// `new CSSStyleSheet(options)`.
pub fn construct(bridge: *Bridge, proto: *JsObject, args: []const Value) !Value {
    const vm = &bridge.js.inner;
    const alloc = vm.heap.alloc();
    const sheet = try alloc.create(Sheet);
    sheet.* = .{ .is_parsed = true, .number = bridge.main().made_sheets };
    bridge.main().made_sheets +%= 1;
    const made = try Sheets.create(vm, proto, .{ .sheet = sheet });
    sheet.object = made.object;
    const options: Value = if (args.len > 0) args[0] else .undefined;
    switch (options) {
        .undefined, .null_val => return made,
        .number, .string, .bool_val, .symbol, .bigint => {
            return vm.throwJsError("TypeError", "Failed to construct 'CSSStyleSheet': The provided value is not of type 'CSSStyleSheetInit'.");
        },
        else => {},
    }
    const record = vm.hold(&made);
    vm.holds = &record;
    defer vm.holds = record.outer;
    sheet.is_disabled = (try vm.getNamed(options, "disabled")).isTruthy();
    const wanted = try vm.getNamed(options, "media");
    if (wanted == .undefined) return made;
    const text = if (try media_list.textOf(bridge, wanted)) |known| known else (try vm.valueToString(wanted)).bytes;
    try media_list.read(bridge, sheet, text);
    return made;
}

// Sheets that a document or a shadow root adopts.

/// What a tree has adopted.
pub const Adopted = struct {
    /// Script can change the array itself, so it is read again each time.
    array: *JsArray,
    seen: []const Seen = &.{},
    /// The sheets that apply.
    texts: []const Text = &.{},

    pub const Text = struct { name: css_mod.StyleCache.Name, text: []const u8 };

    const Seen = struct { sheet: *Sheet, edits: u32, applies: bool };
};

pub const AdoptedTable = std.AutoHashMapUnmanaged(NodeId, Adopted);

fn adoptedStyleSheets(it: *Call) !Value {
    return .{ .array = (try adoptedBy(it)).array };
}

fn adoptedBy(it: *Call) !*Adopted {
    const table = &it.bridge.adopted;
    if (table.getPtr(it.id)) |known| return known;
    const array = try it.vm.heap.newArray();
    try table.put(it.bridge.allocator, it.id, .{ .array = array });
    return table.getPtr(it.id).?;
}

fn setAdoptedStyleSheets(it: *Call) !Value {
    const vm = it.vm;
    const given = it.arg(0);
    if (given != .array and given != .object) return it.fail("TypeError", "The provided value cannot be converted to a sequence.", .{});
    const items = try vm.collectIterable(given);
    try vm.chargeElements(4 *| items.items.items.len);
    for (items.items.items) |item| {
        const sheet = of(item) orelse return it.fail("TypeError", "Failed to convert value to 'CSSStyleSheet'.", .{});
        if (sheet.owner != null) return it.fail("NotAllowedError", "Can't adopt non-constructed stylesheets.", .{});
    }
    if (items.items.items.len > 0 and it.dom().isInert(it.id)) {
        return it.fail("NotAllowedError", "Sharing constructed stylesheets in multiple documents is not allowed", .{});
    }
    const list = &(try adoptedBy(it)).array.items;
    try list.ensureTotalCapacity(vm.heap.alloc(), items.items.items.len);
    list.clearRetainingCapacity();
    list.appendSliceAssumeCapacity(items.items.items);
    return .undefined;
}

// From rules to styles.

/// Gives the document what script made of style sheets since the last time. To be called before
/// anything looks at styles.
pub fn flush(bridge: *Bridge, media_context: css_mod.MediaContext) !void {
    while (bridge.changed_sheets.getLastOrNull()) |sheet| {
        if (elementOf(bridge, sheet)) |id| {
            var arena: std.heap.ArenaAllocator = .init(bridge.allocator);
            defer arena.deinit();
            try bridge.dom.setSheetText(id, try write(bridge, arena.allocator(), sheet));
        }
        sheet.is_listed = false;
        _ = bridge.changed_sheets.pop();
    }
    if (bridge.adopted.count() == 0) return;
    var trees = bridge.adopted.valueIterator();
    while (trees.next()) |tree| try refresh(bridge, tree, media_context);
}

/// What it costs to put the rules of all sheets together again, in elements of a budget.
const cascade_cost = 24 * 1024;

/// The rules as text for the cascade.
fn write(bridge: *Bridge, a: std.mem.Allocator, sheet: *Sheet) ![]const u8 {
    const vm = &bridge.js.inner;
    var out: std.ArrayListUnmanaged(u8) = .empty;
    for ((try rulesOf(bridge, sheet)).items) |rule| {
        try out.appendSlice(a, try css_rules.effective(bridge, a, rule));
        try out.append(a, '\n');
    }
    // The cascade reads all of it again.
    if (vm.isRunning()) vm.noteElements(cascade_cost +| inline_style.parseCost(out.items));
    return out.items;
}

/// `write` for a sheet that several trees can use.
fn written(bridge: *Bridge, sheet: *Sheet) ![]const u8 {
    if (sheet.written_edits != sheet.edits) {
        var arena: std.heap.ArenaAllocator = .init(bridge.allocator);
        defer arena.deinit();
        sheet.written = try bridge.js.inner.heap.alloc().dupe(u8, try write(bridge, arena.allocator(), sheet));
        sheet.written_edits = sheet.edits;
    }
    return sheet.written;
}

fn refresh(bridge: *Bridge, tree: *Adopted, media_context: css_mod.MediaContext) !void {
    const vm = &bridge.js.inner;
    const items = tree.array.items.items;
    if (vm.isRunning()) vm.noteElements(items.len);
    var count: usize = 0;
    var is_same = true;
    for (items) |item| {
        const sheet = of(item) orelse continue;
        const applies = try appliesTo(bridge, sheet, media_context);
        if (count >= tree.seen.len or !std.meta.eql(tree.seen[count], .{ .sheet = sheet, .edits = sheet.edits, .applies = applies })) is_same = false;
        count += 1;
    }
    if (is_same and count == tree.seen.len) return;

    const alloc = vm.heap.alloc();
    const seen = try alloc.alloc(Adopted.Seen, count);
    var texts: std.ArrayListUnmanaged(Adopted.Text) = .empty;
    var at: usize = 0;
    for (items) |item| {
        const sheet = of(item) orelse continue;
        const applies = try appliesTo(bridge, sheet, media_context);
        seen[at] = .{ .sheet = sheet, .edits = sheet.edits, .applies = applies };
        at += 1;
        if (applies) try texts.append(alloc, .{ .name = .{ .owner = first_made + sheet.number, .version = sheet.edits }, .text = try written(bridge, sheet) });
    }
    tree.seen = seen;
    tree.texts = texts.items;
    bridge.dom.markDirty();
}

fn appliesTo(bridge: *Bridge, sheet: *const Sheet, media_context: css_mod.MediaContext) !bool {
    if (sheet.is_disabled) return false;
    const vm = &bridge.js.inner;
    if (vm.isRunning()) vm.noteElements(inline_style.parseCost(sheet.media_text));
    return sheet.media_text.len == 0 or try computed_style.evalMatchMedia(bridge.allocator, sheet.media_text, media_context);
}
