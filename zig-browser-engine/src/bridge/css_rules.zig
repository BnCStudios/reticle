//! `CSSRule` and the interfaces that inherit from it: the rules of style sheets, which script can
//! read and change.

const std = @import("std");
const css_mod = @import("css");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const inline_style = @import("inline_style.zig");
const interface_names = @import("interface_names.zig");
const media_list = @import("media_list.zig");
const members = @import("members.zig");
const node_lists = @import("node_lists.zig");
const owners = @import("owners.zig");
const style_declaration = @import("style_declaration.zig");
const style_sheets = @import("style_sheets.zig");

const Allocator = std.mem.Allocator;
const Bridge = bridge_mod.Bridge;
const Call = members.Call;
const Interface = interface_names.Interface;
const JsObject = js_mod.value.JsObject;
const NodeId = dom_runtime_mod.NodeId;
const Property = js_mod.value.Property;
const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;
const accessor = members.accessor;
const block = css_mod.block;
const constant = members.constant;
const eql = std.mem.eql;
const getter = members.getter;
const internal = js_mod.internal;
const method = members.method;
const number = members.number;
const rules_mod = css_mod.rules;

/// A rule in memory of the heap.
pub const Rule = struct {
    head: rules_mod.Head,
    items: []const block.Item = &.{},
    rules: std.ArrayListUnmanaged(*Rule) = .empty,
    /// The rule that it is in.
    parent: ?*Rule = null,
    /// The sheet of a rule that is in no other.
    sheet: ?*style_sheets.Sheet = null,
    /// Its text for the cascade, until something in it changes.
    written: ?[]const u8 = null,
    object: ?*JsObject = null,
    style: ?*JsObject = null,
    list: ?*JsObject = null,
    media: ?*JsObject = null,

    fn outermost(self: *Rule) *Rule {
        var rule = self;
        while (rule.parent) |outer| rule = outer;
        return rule;
    }

    fn depth(self: *const Rule) usize {
        var levels: usize = 0;
        var rule = self;
        while (rule.parent) |outer| : (rule = outer) levels += 1;
        return levels;
    }

    /// How selectors in it are read.
    fn place(self: *const Rule) rules_mod.Place {
        var next: ?*const Rule = self;
        while (next) |rule| : (next = rule.parent) switch (rule.head.kind) {
            .style => return .nested,
            .scope => return .scoped,
            else => {},
        };
        return .top;
    }

    fn descriptor(self: *const Rule, wanted: []const u8) ?[]const u8 {
        for (self.items) |item| if (eql(u8, item.name, wanted)) return item.value;
        return null;
    }
};

const Rules = internal.Slot(struct {
    pub const names: internal.Names = .{ .get = getKeyframe, .list = listKeyframes };

    rule: *Rule,
}, "CSSRule");

fn interfaceOf(kind: rules_mod.Kind) Interface {
    return switch (kind) {
        .style => .CSSStyleRule,
        .declarations => .CSSNestedDeclarations,
        .import => .CSSImportRule,
        .namespace => .CSSNamespaceRule,
        .media => .CSSMediaRule,
        .supports => .CSSSupportsRule,
        .container => .CSSContainerRule,
        .layer_block => .CSSLayerBlockRule,
        .layer_statement => .CSSLayerStatementRule,
        .scope => .CSSScopeRule,
        .starting_style => .CSSStartingStyleRule,
        .keyframes => .CSSKeyframesRule,
        .keyframe => .CSSKeyframeRule,
        .font_face => .CSSFontFaceRule,
        .font_feature_values => .CSSFontFeatureValuesRule,
        .font_palette_values => .CSSFontPaletteValuesRule,
        .page => .CSSPageRule,
        .margin => .CSSMarginRule,
        .property => .CSSPropertyRule,
        .counter_style => .CSSCounterStyleRule,
        .position_try => .CSSPositionTryRule,
        .view_transition => .CSSViewTransitionRule,
        // Scripts do not get these.
        .feature_names => .CSSRule,
    };
}

/// The element that a rule, or a list of them, came from.
pub fn nodeOf(val: Value) ?NodeId {
    if (Rules.of(val)) |state| return ownerIn(state.rule);
    return switch ((Lists.of(val) orelse return null).of) {
        .sheet => |sheet| style_sheets.ownerIn(sheet),
        .rule => |rule| ownerIn(rule),
    };
}

pub fn ownerIn(rule: *Rule) ?NodeId {
    return style_sheets.ownerIn(rule.outermost().sheet orelse return null);
}

/// Whether `val` is a rule that has `interface`.
pub fn isRule(val: Value, interface: Interface) bool {
    const state = Rules.of(val) orelse return false;
    return interfaceOf(state.rule.head.kind).is(interface);
}

fn receiver(it: *Call) *Rule {
    return Rules.of(it.this).?.rule;
}

pub fn objectOf(bridge: *Bridge, rule: *Rule) !*JsObject {
    if (rule.object == null) {
        const proto = try bridge.interfacePrototype(interfaceOf(rule.head.kind));
        rule.object = (try Rules.create(&bridge.js.inner, proto, .{ .rule = rule })).object;
    }
    return rule.object.?;
}

// Memory.

pub fn copyTexts(alloc: Allocator, texts: []const []const u8) Allocator.Error![]const []const u8 {
    const out = try alloc.alloc([]const u8, texts.len);
    @memset(out, "");
    for (out, texts) |*to, from| to.* = try alloc.dupe(u8, from);
    return out;
}

fn copyHead(alloc: Allocator, head: rules_mod.Head) Allocator.Error!rules_mod.Head {
    var out = head;
    inline for (comptime std.meta.fieldNames(rules_mod.Head)) |part| {
        const field = &@field(out, part);
        switch (@TypeOf(field.*)) {
            []const u8 => field.* = try alloc.dupe(u8, field.*),
            ?[]const u8 => if (field.*) |text| {
                field.* = try alloc.dupe(u8, text);
            },
            []const []const u8 => field.* = try copyTexts(alloc, field.*),
            rules_mod.Kind, bool => {},
            else => |T| @compileError("cannot copy a " ++ @typeName(T)),
        }
    }
    return out;
}

/// A parsed rule for the heap.
pub fn make(vm: *Vm, parsed: rules_mod.Rule, parent: ?*Rule) !*Rule {
    try vm.chargeElements(new_cost);
    const alloc = vm.heap.alloc();
    const rule = try alloc.create(Rule);
    rule.* = .{ .head = .{ .kind = parsed.head.kind }, .parent = parent };
    rule.head = try copyHead(alloc, parsed.head);
    if (parsed.items.len > 0) rule.items = try block.copy(alloc, parsed.items);
    try rule.rules.ensureTotalCapacityPrecise(alloc, parsed.rules.len);
    for (parsed.rules) |inner| rule.rules.appendAssumeCapacity(try make(vm, inner, rule));
    return rule;
}

/// What a rule costs beside its text, in elements of a budget.
const new_cost = 64;

// Changes.

pub const beginChange = style_sheets.beginChange;

/// After script changed `rule`. `beginChange` has to come before the change.
pub fn noteChange(bridge: *Bridge, rule: *Rule) void {
    var next: ?*Rule = rule;
    while (next) |changed| : (next = changed.parent) changed.written = null;
    if (rule.outermost().sheet) |sheet| style_sheets.noteChange(bridge, sheet);
}

/// Makes `items` what the rule declares.
pub fn setItems(it: *Call, rule: *Rule, items: []const block.Item) !void {
    try it.vm.chargeElements(inline_style.itemsCost(items));
    const own = try block.copy(it.vm.heap.alloc(), items);
    try beginChange(it.bridge);
    rule.items = own;
    noteChange(it.bridge, rule);
}

fn setHeadText(it: *Call, rule: *Rule, text: []const u8) !void {
    if (eql(u8, rule.head.text, text)) return;
    const own = try it.vm.heap.alloc().dupe(u8, text);
    try beginChange(it.bridge);
    rule.head.text = own;
    noteChange(it.bridge, rule);
}

// Text.

/// The text of the rule for the cascade. `a` is for what only the caller needs.
pub fn effective(bridge: *Bridge, a: Allocator, rule: *Rule) Allocator.Error![]const u8 {
    if (rule.written) |text| return text;
    const text = try textOf(bridge, a, rule, .effective);
    // Without memory in the heap it is made again the next time.
    if (rule.parent == null) rule.written = bridge.js.inner.heap.alloc().dupe(u8, text) catch null;
    return text;
}

fn textOf(bridge: *Bridge, a: Allocator, rule: *Rule, how: rules_mod.How) Allocator.Error![]const u8 {
    const vm = &bridge.js.inner;
    const inner = try a.alloc([]const u8, rule.rules.items.len);
    for (inner, rule.rules.items) |*text, below| {
        text.* = if (how == .effective) try effective(bridge, a, below) else try textOf(bridge, a, below, how);
    }
    const text = try rules_mod.text(a, rule.head, rule.items, inner, how);
    if (vm.isRunning()) vm.noteElements(inline_style.itemsCost(rule.items) +| text.len / 4);
    return text;
}

/// The namespaces that a sheet with `rules` declares. They come before all other rules.
pub fn namespacesOf(it: *Call, a: Allocator, rules: []const *Rule) !rules_mod.Namespaces {
    var out: rules_mod.Namespaces = .{};
    var looked_at: usize = 0;
    for (rules) |rule| {
        switch (rule.head.kind) {
            .import, .layer_statement => {},
            .namespace => try out.add(a, rule.head.name),
            else => break,
        }
        looked_at += 1;
    }
    try it.vm.chargeElements(16 *| looked_at);
    return out;
}

fn namespacesAround(it: *Call, a: Allocator, rule: *Rule) !rules_mod.Namespaces {
    const sheet = rule.outermost().sheet orelse return .{};
    return namespacesOf(it, a, sheet.rules.items);
}

// CSSRule.

const codes = .{
    .{ "STYLE_RULE", 1 },                .{ "CHARSET_RULE", 2 },    .{ "IMPORT_RULE", 3 },         .{ "MEDIA_RULE", 4 },
    .{ "FONT_FACE_RULE", 5 },            .{ "PAGE_RULE", 6 },       .{ "KEYFRAMES_RULE", 7 },      .{ "KEYFRAME_RULE", 8 },
    .{ "MARGIN_RULE", 9 },               .{ "NAMESPACE_RULE", 10 }, .{ "COUNTER_STYLE_RULE", 11 }, .{ "SUPPORTS_RULE", 12 },
    .{ "FONT_FEATURE_VALUES_RULE", 14 },
};

pub const constants: []const members.Member = blk: {
    var out: [codes.len]members.Member = undefined;
    for (codes, &out) |code, *member| member.* = constant(code[0], code[1]);
    const all = out;
    break :blk &all;
};

pub const base: []const members.Member = [_]members.Member{
    accessor("cssText", cssText, setCssText),
    getter("parentRule", parentRule),
    getter("parentStyleSheet", parentStyleSheet),
    getter("type", ruleType),
} ++ constants;

fn cssText(it: *Call) !Value {
    var arena: std.heap.ArenaAllocator = .init(it.bridge.allocator);
    defer arena.deinit();
    const text = try textOf(it.bridge, arena.allocator(), receiver(it), .shown);
    return it.string(text);
}

/// As the standard has it, this changes nothing.
fn setCssText(it: *Call) !Value {
    _ = try it.text(0);
    return .undefined;
}

fn parentRule(it: *Call) !Value {
    return .{ .object = try objectOf(it.bridge, receiver(it).parent orelse return .null_val) };
}

fn parentStyleSheet(it: *Call) !Value {
    return .{ .object = try style_sheets.objectOf(it.bridge, receiver(it).outermost().sheet orelse return .null_val) };
}

fn ruleType(it: *Call) !Value {
    return number(@as(u8, switch (receiver(it).head.kind) {
        .style => 1,
        .import => 3,
        .media => 4,
        .font_face => 5,
        .page => 6,
        .keyframes => 7,
        .keyframe => 8,
        .margin => 9,
        .namespace => 10,
        .counter_style => 11,
        .supports => 12,
        .font_feature_values => 14,
        else => 0,
    }));
}

// What several of them have.

const style_member = accessor("style", style, setStyle);

fn styleOf(it: *Call) !*JsObject {
    const rule = receiver(it);
    if (rule.style == null) rule.style = try style_declaration.create(it.bridge, .{ .rule = rule });
    return rule.style.?;
}

fn style(it: *Call) !Value {
    return .{ .object = try styleOf(it) };
}

fn setStyle(it: *Call) !Value {
    const text = try it.text(0);
    try style_declaration.setText(it, try styleOf(it), text);
    return .undefined;
}

fn name(it: *Call) !Value {
    return it.string(receiver(it).head.text);
}

const inner_rules = [_]members.Member{
    getter("cssRules", cssRules),
    method("deleteRule", 1, deleteRule),
    method("insertRule", 1, insertRule),
};

fn cssRules(it: *Call) !Value {
    const rule = receiver(it);
    if (rule.list == null) rule.list = try newList(it.bridge, .{ .rule = rule });
    return .{ .object = rule.list.? };
}

fn insertRule(it: *Call) !Value {
    const text = try it.text(0);
    const index = if (it.arg(1) == .undefined) 0 else try it.index(1);
    const rule = receiver(it);
    const len = rule.rules.items.len;
    if (index > len) return it.fail("IndexSizeError", "the index {d} must be less than or equal to the length of the rule list.", .{index});
    try it.vm.chargeElements(inline_style.parseCost(text) +| len / 8);
    var arena: std.heap.ArenaAllocator = .init(it.bridge.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const invalid = "the rule '{s}' is invalid and cannot be parsed.";
    const parsed = try rules_mod.parseRule(a, text, rule.place(), try namespacesAround(it, a, rule)) orelse return it.fail("SyntaxError", invalid, .{text});
    switch (parsed.head.kind) {
        .import, .namespace => |kind| return it.fail("HierarchyRequestError", "'@{s}' rules cannot be inserted inside a group rule.", .{@tagName(kind)}),
        else => {},
    }
    if (rule.depth() + 1 + rules_mod.depthOf(parsed) > rules_mod.max_depth) return it.fail("SyntaxError", invalid, .{text});
    try addAt(it, rule, index, parsed);
    return number(index);
}

fn addAt(it: *Call, rule: *Rule, index: usize, parsed: rules_mod.Rule) !void {
    const made = try make(it.vm, parsed, rule);
    try rule.rules.ensureUnusedCapacity(it.vm.heap.alloc(), 1);
    try beginChange(it.bridge);
    rule.rules.insertAssumeCapacity(index, made);
    noteChange(it.bridge, rule);
}

fn removeAt(it: *Call, rule: *Rule, index: usize) !void {
    try it.vm.chargeElements(rule.rules.items.len / 8);
    try beginChange(it.bridge);
    rule.rules.orderedRemove(index).parent = null;
    noteChange(it.bridge, rule);
}

fn deleteRule(it: *Call) !Value {
    const index = try it.index(0);
    const rule = receiver(it);
    if (index >= rule.rules.items.len) return it.fail("IndexSizeError", "the index {d} is greater than the length of the rule list.", .{index});
    try removeAt(it, rule, index);
    return .undefined;
}

// CSSStyleRule and CSSNestedDeclarations.

pub const style_rule: []const members.Member = &([_]members.Member{
    accessor("selectorText", name, setSelectorText),
    style_member,
} ++ inner_rules);

pub const only_style: []const members.Member = &.{style_member};

fn setSelectorText(it: *Call) !Value {
    const text = try it.text(0);
    const rule = receiver(it);
    try it.vm.chargeElements(inline_style.parseCost(text));
    var arena: std.heap.ArenaAllocator = .init(it.bridge.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const place: rules_mod.Place = if (rule.parent) |outer| outer.place() else .top;
    const read = if (rule.head.kind == .page)
        try rules_mod.pageSelector(a, text)
    else
        try rules_mod.selectorList(a, text, place, try namespacesAround(it, a, rule));
    if (read) |selector| try setHeadText(it, rule, selector);
    return .undefined;
}

// Groups.

pub const grouping: []const members.Member = &inner_rules;

pub const condition: []const members.Member = &.{getter("conditionText", conditionText)};

fn conditionText(it: *Call) !Value {
    var arena: std.heap.ArenaAllocator = .init(it.bridge.allocator);
    defer arena.deinit();
    return it.string(try receiver(it).head.condition(arena.allocator()));
}

pub const with_media: []const members.Member = &.{accessor("media", media, setMedia)};

fn media(it: *Call) !Value {
    const rule = receiver(it);
    if (rule.media == null) rule.media = try media_list.create(it.bridge, .{ .rule = rule });
    return .{ .object = rule.media.? };
}

fn setMedia(it: *Call) !Value {
    const text = try it.textOrEmpty(0);
    try media_list.setText(it, .{ .rule = receiver(it) }, text);
    return .undefined;
}

/// A getter for a text in the head of a rule. Null where there is none.
fn headText(comptime property_name: []const u8, comptime field: []const u8) members.Member {
    return getter(property_name, struct {
        fn get(it: *Call) !Value {
            const text: ?[]const u8 = @field(receiver(it).head, field);
            return it.string(text orelse return .null_val);
        }
    }.get);
}

pub const container: []const members.Member = &.{ headText("containerName", "name"), headText("containerQuery", "text") };
pub const layer_block: []const members.Member = &.{getter("name", name)};
pub const layer_statement: []const members.Member = &.{getter("nameList", nameList)};
pub const scope: []const members.Member = &.{ headText("start", "scope_start"), headText("end", "scope_end") };
pub const namespace: []const members.Member = &.{ headText("namespaceURI", "text"), headText("prefix", "name") };
pub const import: []const members.Member = with_media ++ [_]members.Member{
    headText("href", "text"),
    headText("layerName", "layer"),
    headText("supportsText", "supports"),
    getter("styleSheet", importedSheet),
};

/// Imports are not loaded.
fn importedSheet(_: *Call) !Value {
    return .null_val;
}

fn frozen(it: *Call, texts: []const []const u8) !Value {
    try it.vm.chargeElements(24 *| texts.len);
    const array = try it.vm.heap.newArray();
    for (texts) |text| try array.items.append(it.vm.heap.alloc(), try it.string(text));
    _ = try js_mod.integrity.set(it.vm, .{ .array = array }, .frozen);
    return .{ .array = array };
}

fn nameList(it: *Call) !Value {
    return frozen(it, receiver(it).head.list);
}

// CSSKeyframesRule and CSSKeyframeRule.

pub const keyframes: []const members.Member = &.{
    accessor("name", name, setName),
    getter("length", keyframeCount),
    getter("cssRules", cssRules),
    method("appendRule", 1, appendRule),
    method("deleteRule", 1, deleteKeyframe),
    method("findRule", 1, findRule),
};

pub const keyframe: []const members.Member = &.{ accessor("keyText", name, setKeyText), style_member };

fn setName(it: *Call) !Value {
    const text = try it.text(0);
    try setHeadText(it, receiver(it), text);
    return .undefined;
}

fn keyframeCount(it: *Call) !Value {
    return number(receiver(it).rules.items.len);
}

fn appendRule(it: *Call) !Value {
    const text = try it.text(0);
    try it.vm.chargeElements(inline_style.parseCost(text));
    var arena: std.heap.ArenaAllocator = .init(it.bridge.allocator);
    defer arena.deinit();
    const rule = receiver(it);
    if (try rules_mod.parseKeyframe(arena.allocator(), text)) |parsed| try addAt(it, rule, rule.rules.items.len, parsed);
    return .undefined;
}

/// The last keyframe with the keys that the argument says.
fn wantedKeyframe(it: *Call) !?usize {
    const text = try it.text(0);
    const rule = receiver(it);
    try it.vm.chargeElements(inline_style.parseCost(text) +| 4 *| rule.rules.items.len);
    var arena: std.heap.ArenaAllocator = .init(it.bridge.allocator);
    defer arena.deinit();
    const keys = try rules_mod.keyframeKeys(arena.allocator(), text) orelse return null;
    var i = rule.rules.items.len;
    while (i > 0) {
        i -= 1;
        if (eql(u8, rule.rules.items[i].head.text, keys)) return i;
    }
    return null;
}

fn deleteKeyframe(it: *Call) !Value {
    if (try wantedKeyframe(it)) |i| try removeAt(it, receiver(it), i);
    return .undefined;
}

fn findRule(it: *Call) !Value {
    const i = try wantedKeyframe(it) orelse return .null_val;
    return .{ .object = try objectOf(it.bridge, receiver(it).rules.items[i]) };
}

fn setKeyText(it: *Call) !Value {
    const text = try it.text(0);
    try it.vm.chargeElements(inline_style.parseCost(text));
    var arena: std.heap.ArenaAllocator = .init(it.bridge.allocator);
    defer arena.deinit();
    const keys = try rules_mod.keyframeKeys(arena.allocator(), text) orelse return it.fail("SyntaxError", "The key '{s}' is invalid and cannot be parsed", .{text});
    try setHeadText(it, receiver(it), keys);
    return .undefined;
}

fn keyframesOf(obj: *const JsObject) []const *Rule {
    const rule = Rules.of(.{ .object = @constCast(obj) }).?.rule;
    return if (rule.head.kind == .keyframes) rule.rules.items else &.{};
}

fn getKeyframe(vm: *Vm, obj: *const JsObject, key: []const u8) js_mod.Error!?Property {
    return listedRule(vm, obj, keyframesOf(obj), key);
}

fn listKeyframes(vm: *Vm, obj: *const JsObject, out: *js_mod.value.JsArray) js_mod.Error!void {
    return node_lists.listIndices(vm, out, keyframesOf(obj).len);
}

// Rules of descriptors.

/// A getter for what a rule declares, which is empty without it.
fn declared(comptime property_name: []const u8, comptime descriptor: []const u8) members.Member {
    return getter(property_name, struct {
        fn get(it: *Call) !Value {
            return it.string(receiver(it).descriptor(descriptor) orelse "");
        }
    }.get);
}

fn changeable(comptime property_name: []const u8, comptime descriptor: []const u8) members.Member {
    return accessor(property_name, declared(property_name, descriptor).get.?.*, struct {
        fn set(it: *Call) !Value {
            const text = try it.text(0);
            const rule = receiver(it);
            try it.vm.chargeElements(inline_style.setCost(descriptor, text, rule.items));
            var arena: std.heap.ArenaAllocator = .init(it.bridge.allocator);
            defer arena.deinit();
            if (try rules_mod.items.set(arena.allocator(), rule.head.kind, rule.items, descriptor, text, false)) |items| try setItems(it, rule, items);
            return .undefined;
        }
    }.set);
}

pub const page: []const members.Member = &.{ accessor("selectorText", name, setSelectorText), style_member };
pub const named_style: []const members.Member = &.{ getter("name", name), style_member };
pub const font_feature_values: []const members.Member = &.{getter("fontFamily", name)};
pub const font_palette_values: []const members.Member = &.{
    getter("name", name),
    declared("fontFamily", "font-family"),
    declared("basePalette", "base-palette"),
    declared("overrideColors", "override-colors"),
};
pub const view_transition: []const members.Member = &.{ declared("navigation", "navigation"), getter("types", transitionTypes) };
pub const property: []const members.Member = &.{
    getter("name", name),
    getter("syntax", syntax),
    getter("inherits", inherits),
    getter("initialValue", initialValue),
};
pub const counter_style: []const members.Member = &.{
    accessor("name", name, setCounterName),
    changeable("system", "system"),
    changeable("symbols", "symbols"),
    changeable("additiveSymbols", "additive-symbols"),
    changeable("negative", "negative"),
    changeable("prefix", "prefix"),
    changeable("suffix", "suffix"),
    changeable("range", "range"),
    changeable("pad", "pad"),
    changeable("speakAs", "speak-as"),
    changeable("fallback", "fallback"),
};

fn setCounterName(it: *Call) !Value {
    const text = try it.text(0);
    try it.vm.chargeElements(inline_style.parseCost(text));
    var arena: std.heap.ArenaAllocator = .init(it.bridge.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // A name is good when a rule could have it.
    const read = try rules_mod.parseRule(a, try std.mem.concat(a, u8, &.{ "@counter-style ", text, "{}" }), .top, .{}) orelse return .undefined;
    if (read.head.kind == .counter_style) try setHeadText(it, receiver(it), read.head.text);
    return .undefined;
}

fn transitionTypes(it: *Call) !Value {
    var types: std.ArrayListUnmanaged([]const u8) = .empty;
    defer types.deinit(it.bridge.allocator);
    var words = std.mem.tokenizeScalar(u8, receiver(it).descriptor("types") orelse "", ' ');
    while (words.next()) |word| if (!eql(u8, word, "none")) try types.append(it.bridge.allocator, word);
    return frozen(it, types.items);
}

fn syntax(it: *Call) !Value {
    var arena: std.heap.ArenaAllocator = .init(it.bridge.allocator);
    defer arena.deinit();
    return it.string(try css_mod.parser.unescapeString(arena.allocator(), receiver(it).descriptor("syntax").?));
}

fn inherits(it: *Call) !Value {
    return members.boolean(eql(u8, receiver(it).descriptor("inherits").?, "true"));
}

fn initialValue(it: *Call) !Value {
    return it.string(receiver(it).descriptor("initial-value") orelse return .null_val);
}

// CSSRuleList.

/// Whose rules a list has.
pub const Of = union(enum) {
    sheet: *style_sheets.Sheet,
    rule: *Rule,
};

const List = struct {
    pub const names: internal.Names = .{ .get = getListed, .list = listNames };

    of: Of,

    /// Script gets a list only once the rules are read.
    fn items(self: *const List) []const *Rule {
        return switch (self.of) {
            .sheet => |sheet| sheet.rules.items,
            .rule => |rule| rule.rules.items,
        };
    }
};

const Lists = internal.Slot(List, "CSSRuleList");

pub const list: []const members.Member = &.{ getter("length", listLength), method("item", 1, listItem) };

pub fn newList(bridge: *Bridge, of: Of) !*JsObject {
    return (try Lists.create(&bridge.js.inner, try bridge.interfacePrototype(.CSSRuleList), .{ .of = of })).object;
}

pub fn isList(val: Value) bool {
    return Lists.of(val) != null;
}

fn listLength(it: *Call) !Value {
    return number(Lists.of(it.this).?.items().len);
}

fn listItem(it: *Call) !Value {
    const i = try it.index(0);
    const items = Lists.of(it.this).?.items();
    return if (i < items.len) .{ .object = try objectOf(it.bridge, items[i]) } else .null_val;
}

fn listedRule(vm: *Vm, obj: *const JsObject, items: []const *Rule, key: []const u8) js_mod.Error!?Property {
    const i = js_mod.objects.arrayIndex(key) orelse return null;
    if (i >= items.len) return null;
    const found = objectOf(owners.bridgeOf(vm, obj), items[i]) catch |err| return vm.mapNativeError(err);
    return node_lists.listed(key, .{ .object = found }, true);
}

fn getListed(vm: *Vm, obj: *const JsObject, key: []const u8) js_mod.Error!?Property {
    return listedRule(vm, obj, Lists.of(.{ .object = @constCast(obj) }).?.items(), key);
}

fn listNames(vm: *Vm, obj: *const JsObject, out: *js_mod.value.JsArray) js_mod.Error!void {
    const items = Lists.of(.{ .object = @constCast(obj) }).?.items();
    try vm.chargeElements(64 *| items.len);
    return node_lists.listIndices(vm, out, items.len);
}
