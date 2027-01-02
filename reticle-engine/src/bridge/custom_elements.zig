//! `customElements`: HTML, "custom elements". Which elements are custom ones, and what they have to be
//! told, is known to the document (`custom_elements.zig` of the DOM); here are the constructors and
//! functions of script, and what runs them.
//!
//! - A native function that changes the document puts reactions on a stack. `settle` runs them when it
//!   is done, before script goes on: the standard's `[CEReactions]`. Scripts that run in the middle of
//!   one have a part of the stack for themselves.
//! - A definition has the same number here and in the document. Nodes take it along into other windows.
//! - Isolated worlds have no registry, as in Chrome, but what they change is told to the page's elements.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const host_fn_mod = @import("host_fn.zig");
const interface_names = @import("interface_names.zig");
const members = @import("members.zig");
const shared_mod = @import("shared.zig");
const strings = @import("strings.zig");

const Allocator = std.mem.Allocator;
const Bridge = bridge_mod.Bridge;
const Call = members.Call;
const Dom = dom_runtime_mod.Dom;
const Interface = interface_names.Interface;
const JsObject = js_mod.value.JsObject;
const JsPromise = js_mod.value.JsPromise;
const NodeId = dom_runtime_mod.NodeId;
const Number = custom.Number;
const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;
const custom = dom_runtime_mod.custom_elements;
const instances = js_mod.instances;
const method = members.method;
const names = dom_runtime_mod.names;
const none = dom_runtime_mod.none;

pub const registry: []const members.Member = &.{
    method("define", 2, define),
    method("get", 1, get),
    method("getName", 1, getName),
    method("upgrade", 1, upgrade),
    method("whenDefined", 1, whenDefined),
};

const window: []const members.Member = &.{members.getter("customElements", ofWindow)};

/// What `define` read from a constructor. Functions that are not there are undefined.
const Definition = struct {
    /// Null once nothing of it is left.
    window: ?*Bridge,
    constructor: Value,
    connected: Value = .undefined,
    disconnected: Value = .undefined,
    adopted: Value = .undefined,
    attribute_changed: Value = .undefined,
    has_no_shadow: bool = false,
    /// "Construction stack": the elements whose constructors run, the innermost last.
    constructing: std.ArrayList(Constructing) = .empty,

    const Constructing = struct {
        id: NodeId,
        /// Whether `super()` has returned it, which it does once.
        is_taken: bool = false,
    };

    fn held(self: *const Definition) [5]Value {
        return .{ self.constructor, self.connected, self.disconnected, self.adopted, self.attribute_changed };
    }
};

/// A definition whose constructor was called for an element, in the middle of `outer`.
const Running = struct {
    constructor: Value,
    number: Number,
    outer: ?*const Running,
};

/// Of all windows, by their numbers.
pub const Table = struct {
    definitions: std.ArrayList(Definition) = .empty,
    /// "Active custom element constructor map". The constructors of a window can come from others, where
    /// `super()` would not find them.
    running: ?*const Running = null,

    pub fn clear(self: *Table, allocator: Allocator) void {
        for (self.definitions.items) |*definition| definition.constructing.deinit(allocator);
        self.definitions.clearRetainingCapacity();
        self.running = null;
    }

    pub fn deinit(self: *Table, allocator: Allocator) void {
        self.clear(allocator);
        self.definitions.deinit(allocator);
    }

    /// The window goes, as script has nothing of it any more.
    pub fn forget(self: *Table, gone: *const Bridge) void {
        for (self.definitions.items, 0..) |*definition, number| if (definition.window == gone) {
            definition.constructing.deinit(gone.allocator);
            definition.* = .{ .window = null, .constructor = .undefined };
            gone.dom.nodes.custom.forget(gone.allocator, @intCast(number));
        };
    }
};

/// What a window has.
pub const Registry = struct {
    object: ?*JsObject = null,
    /// By the address of the constructor, which stays where it is.
    numbers: std.AutoHashMapUnmanaged(usize, Number) = .empty,
    /// Whether the elements that are due come from the parser.
    is_parsing: bool = false,
    /// The promises of `whenDefined` for names that nobody has defined yet.
    awaited: std.StringArrayHashMapUnmanaged(*JsPromise) = .empty,
    /// "Element definition is running": while script can run in the middle of `define`.
    is_defining: bool = false,

    pub fn clear(self: *Registry, allocator: Allocator) void {
        self.object = null;
        self.numbers.clearRetainingCapacity();
        for (self.awaited.keys()) |name| allocator.free(name);
        self.awaited.clearRetainingCapacity();
        self.is_defining = false;
        self.is_parsing = false;
    }

    pub fn deinit(self: *Registry, allocator: Allocator) void {
        self.clear(allocator);
        self.numbers.deinit(allocator);
        self.awaited.deinit(allocator);
    }

    fn find(self: *const Registry, constructor: Value) ?Number {
        return self.numbers.get(addressOf(constructor) orelse return null);
    }
};

fn addressOf(constructor: Value) ?usize {
    return switch (constructor) {
        inline .function, .native_fn, .proxy => |cell| @intFromPtr(cell),
        else => null,
    };
}

pub fn install(self: *Bridge) !void {
    try members.add(self, self.window_obj.?, .Window, window);
}

fn ofWindow(it: *Call) !Value {
    if (it.bridge.world != 0) return .null_val;
    const own = &it.bridge.elements;
    if (own.object == null) own.object = try it.vm.heap.newObject(try it.bridge.interfacePrototype(.CustomElementRegistry));
    return .{ .object = own.object.? };
}

// For the collector.

/// What a window keeps, whether or not script has it.
pub fn visit(self: *const Bridge, tracer: *js_mod.Tracer) void {
    tracer.visit(.{ self.elements.object, self.elements.awaited.values() });
    for (self.shared.custom.definitions.items) |*definition| if (definition.window == self) tracer.visit(definition.held());
}

/// How many nodes `keep` is called for at most.
pub fn keptCount(dom: *const Dom) usize {
    var count: usize = 0;
    for (dom.nodes.custom.elements.items) |id| {
        count += 1;
        const own = (dom.get(id) orelse continue).rare.custom() orelse continue;
        count += 2 * own.waiting().len;
    }
    return count;
}

/// Calls `keep` for the nodes that reactions are about.
pub fn eachKept(dom: *const Dom, context: anytype, comptime keep: fn (@TypeOf(context), NodeId) void) void {
    for (dom.nodes.custom.elements.items) |id| {
        const n = dom.get(id) orelse continue;
        keep(context, id);
        const own = n.rare.custom() orelse continue;
        for (own.waiting()) |reaction| if (reaction == .adopted) {
            if (dom.get(reaction.adopted.from) != null) keep(context, reaction.adopted.from);
            if (dom.get(reaction.adopted.to) != null) keep(context, reaction.adopted.to);
        };
    }
}

// The registry.

fn notSupported(it: *Call, comptime format: []const u8, args: anytype) anyerror {
    return it.fail("NotSupportedError", format, args);
}

/// A function that the prototype or nobody has.
fn callbackOf(it: *Call, prototype: Value, comptime name: []const u8) !Value {
    const callback = try it.vm.getNamed(prototype, name);
    if (callback != .undefined and !callback.isCallable()) return it.fail("TypeError", "The provided value of '" ++ name ++ "' is not a function.", .{});
    return callback;
}

/// The texts of an iterable, for as long as no collection can come.
fn textsOf(it: *Call, comptime name: []const u8) ![]const Value {
    const given = try it.vm.getNamed(it.arg(1), name);
    if (given == .undefined) return &.{};
    const found = try members.sequence(it.vm, given) orelse return it.fail("TypeError", "The provided value of '" ++ name ++ "' cannot be converted to a sequence.", .{});
    const texts = try it.vm.heap.newArray();
    for (found) |val| try texts.items.append(it.vm.heap.alloc(), .{ .string = try it.vm.valueToString(val) });
    return texts.items.items;
}

fn define(it: *Call) !Value {
    const self = it.bridge;
    const own = &self.elements;
    const name = try it.text(0);
    const constructor = it.arg(1);
    if (!constructor.isCallable()) return it.wrongType(1, "Function");
    const options = it.arg(2);
    if (!options.isNullish() and !options.isObjectLike()) return it.wrongType(2, "ElementDefinitionOptions");
    const extended: Value = if (options.isNullish()) .undefined else try it.vm.getNamed(options, "extends");
    const local_name = if (extended == .undefined) name else (try it.vm.valueToString(extended)).bytes;

    if (!constructor.isConstructor()) return it.fail("TypeError", "The provided value is not a constructor.", .{});
    if (!custom.isValidName(name)) return it.fail("SyntaxError", "\"{s}\" is not a valid custom element name.", .{name});
    if (it.dom().defined.numbers.contains(name)) return notSupported(it, "the name \"{s}\" has already been used with this registry.", .{name});
    if (own.find(constructor) != null) return notSupported(it, "this constructor has already been used with this registry.", .{});
    if (extended != .undefined) {
        if (custom.isValidName(local_name)) return notSupported(it, "\"{s}\" is a valid custom element name.", .{local_name});
        if (interface_names.ofHtmlName(local_name) == .HTMLUnknownElement) return notSupported(it, "\"{s}\" is the tag name of an HTMLUnknownElement.", .{local_name});
    }
    if (own.is_defining) return notSupported(it, "an element is being defined already.", .{});

    var made: Definition = .{ .window = self, .constructor = constructor };
    const observed = read: {
        own.is_defining = true;
        defer own.is_defining = false;
        break :read try readConstructor(it, &made);
    };
    // Once the element is defined, its promise has to follow.
    if (own.awaited.get(name)) |promise| try it.vm.microtasks.ensureUnusedCapacity(it.vm.backing, @max(1, promise.reactions.items.len));
    try add(it, name, local_name, &made, observed);
    if (own.awaited.fetchSwapRemove(name)) |promise| {
        self.allocator.free(promise.key);
        try fulfil(it.vm, promise.value, constructor);
    }
    try settle(self, .undefined, .at_end);
    return .undefined;
}

/// Resolves the promise of an element that is defined now. Reading `then` of the constructor can run
/// script, and so end with an error that is no exception. As nothing would settle the promise later, it
/// is rejected then.
fn fulfil(vm: *Vm, promise: *JsPromise, constructor: Value) !void {
    vm.resolvePromise(promise, constructor) catch |err| {
        var buf: [100]u8 = undefined;
        const message = std.fmt.bufPrint(&buf, "The definition was stopped: {s}", .{@errorName(err)}) catch "The definition was stopped";
        const reason: Value = if (vm.heap.newError("Error", message)) |made| .{ .err = made } else |_| .undefined;
        // The caller learns of it now, others from the promise.
        promise.handled = true;
        vm.settlePromise(promise, false, reason) catch {};
        return err;
    };
}

/// Returns the names of the attributes that the element hears of.
fn readConstructor(it: *Call, made: *Definition) ![]const Value {
    const prototype = try it.vm.getNamed(made.constructor, "prototype");
    if (!prototype.isObjectLike()) return it.fail("TypeError", "constructor prototype is not an object.", .{});
    made.connected = try callbackOf(it, prototype, "connectedCallback");
    made.disconnected = try callbackOf(it, prototype, "disconnectedCallback");
    made.adopted = try callbackOf(it, prototype, "adoptedCallback");
    made.attribute_changed = try callbackOf(it, prototype, "attributeChangedCallback");
    const observed: []const Value = if (made.attribute_changed == .undefined) &.{} else try textsOf(it, "observedAttributes");
    for (try textsOf(it, "disabledFeatures")) |feature| {
        if (std.mem.eql(u8, feature.string.bytes, "shadow")) made.has_no_shadow = true;
    }
    // Nothing calls these, as there is no `ElementInternals`, but they have to be functions.
    if ((try it.vm.getNamed(made.constructor, "formAssociated")).isTruthy()) {
        inline for (.{ "formAssociatedCallback", "formResetCallback", "formDisabledCallback", "formStateRestoreCallback" }) |callback| {
            _ = try callbackOf(it, prototype, callback);
        }
    }
    return observed;
}

/// Defines the element here and in the document, or nowhere if there is an error.
fn add(it: *Call, name: []const u8, local_name: []const u8, made: *const Definition, observed: []const Value) !void {
    const self = it.bridge;
    const allocator = self.allocator;
    const definitions = &self.shared.custom.definitions;
    const attributes = try allocator.alloc([]const u8, observed.len);
    defer allocator.free(attributes);
    for (observed, attributes) |text, *attribute| attribute.* = text.string.bytes;
    try definitions.ensureUnusedCapacity(allocator, 1);
    try self.elements.numbers.ensureUnusedCapacity(allocator, 1);
    const number = try custom.define(it.dom(), name, local_name, attributes, .{
        .connected = made.connected != .undefined,
        .disconnected = made.disconnected != .undefined,
        .adopted = made.adopted != .undefined,
        .attribute = made.attribute_changed != .undefined,
    });
    std.debug.assert(number == definitions.items.len);
    definitions.appendAssumeCapacity(made.*);
    self.elements.numbers.putAssumeCapacity(addressOf(made.constructor).?, number);
}

fn named(it: *Call, name: []const u8) ?*const Definition {
    return &it.bridge.shared.custom.definitions.items[it.dom().defined.numbers.get(name) orelse return null];
}

fn get(it: *Call) !Value {
    return if (named(it, try it.text(0))) |definition| definition.constructor else .undefined;
}

fn getName(it: *Call) !Value {
    if (!it.arg(0).isCallable()) return it.wrongType(0, "Function");
    const number = it.bridge.elements.find(it.arg(0)) orelse return .null_val;
    return try it.shared(it.dom().nodes.custom.definitions.items[number].name);
}

fn whenDefined(it: *Call) !Value {
    return .{ .promise = promiseOf(it) catch |err| failed: {
        if (err != error.JsException) return err;
        const promise = try it.vm.heap.newPromise();
        const reason = it.vm.thrown orelse .undefined;
        it.vm.thrown = null;
        try it.vm.settlePromise(promise, false, reason);
        break :failed promise;
    } };
}

fn promiseOf(it: *Call) !*JsPromise {
    const name = try it.text(0);
    if (!custom.isValidName(name)) return it.fail("SyntaxError", "\"{s}\" is not a valid custom element name.", .{name});
    const awaited = &it.bridge.elements.awaited;
    if (awaited.get(name)) |known| return known;
    const promise = try it.vm.heap.newPromise();
    if (named(it, name)) |definition| {
        try it.vm.resolvePromise(promise, definition.constructor);
        return promise;
    }
    try it.vm.chargeBytes(name.len);
    const allocator = it.bridge.allocator;
    try awaited.ensureUnusedCapacity(allocator, 1);
    awaited.putAssumeCapacity(try allocator.dupe(u8, name), promise);
    return promise;
}

fn upgrade(it: *Call) !Value {
    try custom.upgradeIn(it.dom(), try it.nodeArg(0));
    try settle(it.bridge, .undefined, .at_end);
    return .undefined;
}

// Constructors.

/// HTML, "[HTMLConstructor]": what `new` and `super()` do with the constructor of `interface`.
/// Null where that is an illegal constructor.
pub fn construct(vm: *Vm, self: *Bridge, interface: Interface, new_target: Value) !?Value {
    if (new_target == .native_fn and new_target.native_fn == self.interfaces.constructors.get(interface)) return null;
    const number = known: {
        var running = self.shared.custom.running;
        while (running) |known| : (running = known.outer) if (known.constructor.strictEquals(new_target)) break :known known.number;
        break :known self.elements.find(new_target) orelse return null;
    };
    const nodes = self.dom.nodes;
    {
        const known = &nodes.custom.definitions.items[number];
        if (interface != if (known.isAutonomous()) .HTMLElement else interface_names.ofHtmlName(known.local_name)) return null;
    }
    const proto = try instances.ownProto(vm, new_target) orelse try shared_mod.ofFunction(self, new_target).interfacePrototype(interface);

    const constructing = self.shared.custom.definitions.items[number].constructing.items;
    if (constructing.len == 0) {
        const definition = nodes.custom.definitions.items[number];
        const id = try self.dom.createElementNs(names.html, definition.local_name);
        if (!definition.isAutonomous()) try custom.setIs(self.dom, self.dom.getMut(id).?, definition.name);
        try custom.noteCustom(self.dom, id, number);
        const made = try self.wrapNode(id);
        made.object.proto = proto;
        return made;
    }
    const top = &constructing[constructing.len - 1];
    if (top.is_taken) return vm.throwJsError("TypeError", "This instance is already constructed");
    top.is_taken = true;
    const known = try self.wrapNode(top.id);
    _ = try js_mod.objects.setProto(vm, known, proto);
    return known;
}

/// Runs the constructor of a definition. Nothing of its caller that is not held elsewhere may be needed
/// afterwards.
fn runConstructor(self: *Bridge, constructor: Value, number: Number) !Value {
    const vm = &self.js.inner;
    const running: Running = .{ .constructor = constructor, .number = number, .outer = self.shared.custom.running };
    self.shared.custom.running = &running;
    defer self.shared.custom.running = running.outer;
    const table = &self.dom.nodes.custom;
    const outer = table.open();
    defer table.close(outer);
    return try vm.constructVisible(constructor, &.{}, constructor);
}

/// The value of `createElement`'s option `is`.
pub fn isOption(it: *Call, i: usize) !?[]const u8 {
    const options = it.arg(i);
    if (!options.isObjectLike()) return null;
    const is = try it.vm.getNamed(options, "is");
    return if (is == .undefined) null else (try it.vm.valueToString(is)).bytes;
}

/// What `createElement` and `createElementNS` make of a name of HTML that script has defined, or null
/// for any other. The document of `this` gets it.
pub fn create(it: *Call, prefix: []const u8, local_name: []const u8, is: ?[]const u8) !?Value {
    const number = custom.lookUp(it.dom(), it.id, local_name, is) orelse return null;
    const self = it.bridge;
    const constructor = self.shared.custom.definitions.items[number].constructor;
    // Script can free what the texts belong to.
    const own_prefix = try self.allocator.dupe(u8, prefix);
    defer self.allocator.free(own_prefix);
    const held = .{constructor};
    const record = it.vm.hold(&held);
    it.vm.holds = &record;
    defer it.vm.holds = record.outer;

    if (!self.dom.nodes.custom.definitions.items[number].isAutonomous()) {
        const id = try createPlain(it, own_prefix, local_name, is);
        const made = try it.wrap(id);
        const also = .{made};
        const second = it.vm.hold(&also);
        it.vm.holds = &second;
        defer it.vm.holds = second.outer;
        try becomeVisible(it.vm, upgradeElement, .{ self, id, number, false });
        return made;
    }
    const id = becomeVisible(it.vm, constructNew, .{ self, it.id, number }) catch |err| {
        try shared_mod.ofFunction(self, constructor).reportException(err);
        const unknown = try createPlain(it, own_prefix, self.dom.nodes.custom.definitions.items[number].local_name, null);
        try custom.noteUnknown(self.dom, unknown);
        return try it.wrap(unknown);
    };
    if (own_prefix.len > 0) try self.dom.getMut(id).?.rare.set(self.allocator, .prefix, own_prefix);
    return try it.wrap(id);
}

/// Calls a function from a native one whose values are all held, so that there can be collections.
fn becomeVisible(vm: *Vm, comptime func: anytype, args: anytype) @typeInfo(@TypeOf(func)).@"fn".return_type.? {
    const is_native = vm.blind > 0;
    vm.blind -= @intFromBool(is_native);
    defer vm.blind += @intFromBool(is_native);
    return @call(.auto, func, args);
}

fn createPlain(it: *Call, prefix: []const u8, local_name: []const u8, is: ?[]const u8) !NodeId {
    const id = try names.createNamed(it.dom(), names.html, prefix, local_name);
    if (is) |text| try custom.setIs(it.dom(), it.dom().getMut(id).?, text);
    try it.dom().adopt(id, it.id);
    return id;
}

/// DOM, "create an element" with a constructor that runs at once. Its wrapper is the result of that.
fn constructNew(self: *Bridge, document: NodeId, number: Number) anyerror!NodeId {
    const vm = &self.js.inner;
    const constructor = self.shared.custom.definitions.items[number].constructor;
    const result = try runConstructor(self, constructor, number);
    const id = host_fn_mod.extractNodeId(result) orelse return vm.throwJsError("TypeError", "The result must implement HTMLElement interface");
    const n = self.dom.get(id) orelse return error.InvalidNode;
    if (n.kind != .element or !names.isHtml(n)) return vm.throwJsError("TypeError", "The result must implement HTMLElement interface");
    const wrong = if (n.attrs.items.len > 0)
        "The result must not have attributes"
    else if (n.first_child != none)
        "The result must not have children"
    else if (n.parent != none)
        "The result must not have a parent"
    else if (self.dom.documentOf(id) != document)
        "The result must be in the same document"
    else if (!std.mem.eql(u8, n.tag, self.dom.nodes.custom.definitions.items[number].local_name))
        "The result must have the same localName"
    else
        return id;
    return @import("dom_exception.zig").throw(self, "NotSupportedError", wrong);
}

/// HTML, "upgrade an element". What goes wrong is reported. The parser has such an element in its place
/// already, where it would have made it with the constructor.
fn upgradeElement(self: *Bridge, id: NodeId, number: Number, is_parsed: bool) anyerror!void {
    const definition = &self.shared.custom.definitions.items[number];
    const own = definition.window orelse return;
    const constructor = definition.constructor;
    if (!shared_mod.isActive(self, constructor)) return;
    if (!try custom.beginUpgrade(self.dom, id, number)) return;
    const vm = &self.js.inner;
    const held = .{constructor};
    const record = vm.hold(&held);
    vm.holds = &record;
    defer vm.holds = record.outer;
    becomeCustom(own, id, number, constructor) catch |err| {
        custom.failUpgrade(self.dom, id);
        if (is_parsed and self.dom.nodes.custom.definitions.items[number].isAutonomous()) try becomeUnknown(own, id);
        try shared_mod.ofFunction(self, constructor).reportException(err);
    };
}

/// What `createElement` makes in place of an element whose constructor fails.
fn becomeUnknown(self: *Bridge, id: NodeId) !void {
    try custom.noteUnknown(self.dom, id);
    const element = try self.wrapNode(id);
    _ = try js_mod.objects.setProto(&self.js.inner, element, try self.interfacePrototype(.HTMLUnknownElement));
}

fn becomeCustom(self: *Bridge, id: NodeId, number: Number, constructor: Value) !void {
    const vm = &self.js.inner;
    const definitions = &self.shared.custom.definitions;
    const element = try self.wrapNode(id);
    const held = .{element};
    const record = vm.hold(&held);
    vm.holds = &record;
    defer vm.holds = record.outer;
    try definitions.items[number].constructing.append(self.allocator, .{ .id = id });
    defer _ = definitions.items[number].constructing.pop();
    if (definitions.items[number].has_no_shadow and self.dom.get(id).?.shadow_root != none) {
        return @import("dom_exception.zig").throw(self, "NotSupportedError", "The element already has a ShadowRoot though it is disabled by disabledFeatures static field.");
    }
    custom.notePrecustomized(self.dom, id);
    const result = try runConstructor(self, constructor, number);
    if (!result.strictEquals(element)) return vm.throwJsError("TypeError", "The custom element constructor did not produce the element being upgraded.");
    try custom.noteCustom(self.dom, id, number);
}

/// Whether `attachShadow` may give the element a shadow tree, as far as its definition goes.
pub fn mayHaveShadow(self: *const Bridge, id: NodeId) bool {
    const n = self.dom.get(id) orelse return true;
    if (self.dom.nodes.custom.isUnused() or n.kind != .element or !names.isHtml(n)) return true;
    const number = custom.lookUp(self.dom, self.dom.documentOf(id), n.tag, if (n.rare.custom()) |own| own.is else null) orelse return true;
    return !self.shared.custom.definitions.items[number].has_no_shadow;
}

// Reactions.

/// When reactions run.
pub const When = enum {
    /// A native function is done but for its `result`.
    at_end,
    /// Native code goes on afterwards.
    between,
};

/// Runs the reactions to what was changed since script ran last. `result` is what the function that
/// changed it returns afterwards.
pub fn settle(self: *Bridge, result: Value, when: When) !void {
    const table = &self.dom.nodes.custom;
    const vm = &self.js.inner;
    if (table.steps > 0) {
        vm.noteElements(table.steps);
        table.steps = 0;
    }
    if (!table.isDue()) return;
    // What the function threw is still on its way to the caller.
    const thrown = vm.thrown;
    const held = .{ result, thrown orelse .undefined };
    const record = vm.hold(&held);
    vm.holds = &record;
    defer {
        vm.holds = record.outer;
        vm.thrown = thrown;
    }
    vm.thrown = null;
    const failure = switch (when) {
        .at_end => becomeVisible(vm, reactAll, .{self}),
        .between => between: {
            const outer = self.dom.holdNodes();
            defer self.dom.nodes.held_below = outer;
            break :between reactAll(self);
        },
    };
    failure catch |err| return self.noteFailure(err);
}

/// `settle` for elements that the parser has made. HTML, "create an element for a token", has the
/// "throw-on-dynamic-markup-insertion counter" up while constructors and `attributeChangedCallback`
/// run, so that `document.open`, `write`, `writeln` and `close` throw in place of erasing the document
/// that is being read. Here `connectedCallback` runs along with them, so it cannot write either, while
/// HTML has the counter down again before it inserts the element.
///
/// Nothing else raises the counter. When script inserts an element, while the page loads or later, the
/// callbacks may open and write the document, as in HTML.
pub fn settleParsed(self: *Bridge) !void {
    self.elements.is_parsing = true;
    defer self.elements.is_parsing = false;
    self.dom.defined.no_writing += 1;
    defer self.dom.defined.no_writing -= 1;
    try settle(self, .undefined, .between);
}

/// HTML, "invoke custom element reactions" for the elements on top of the stack.
fn reactAll(self: *Bridge) anyerror!void {
    const dom = self.dom;
    const table = &dom.nodes.custom;
    const base = table.base;
    defer table.elements.shrinkRetainingCapacity(base);
    errdefer custom.dropDue(dom);
    const is_parsed = self.elements.is_parsing;
    self.elements.is_parsing = false;
    // They stay on the stack until the end, which keeps the nodes.
    var i = base;
    while (i < table.elements.items.len) : (i += 1) {
        while (custom.take(dom, table.elements.items[i])) |reaction| {
            defer reaction.deinit(dom.allocator);
            try react(self, table.elements.items[i], reaction, is_parsed);
        }
    }
}

fn react(self: *Bridge, id: NodeId, reaction: custom.Reaction, is_parsed: bool) !void {
    const vm = &self.js.inner;
    if (reaction == .upgrade) {
        try upgradeElement(self, id, reaction.upgrade, is_parsed);
        return drainMicrotasks(self);
    }
    const own = self.dom.get(id).?.rare.custom().?;
    if (own.state != .custom) return;
    const definition = self.shared.custom.definitions.items[own.definition];
    const home = definition.window orelse return;
    const callback = switch (reaction) {
        .upgrade => unreachable,
        .connected => definition.connected,
        .disconnected => definition.disconnected,
        .adopted => definition.adopted,
        .attribute => definition.attribute_changed,
    };
    if (callback == .undefined or !shared_mod.isActive(self, callback)) return;

    var args: [4]Value = @splat(.undefined);
    var count: usize = 0;
    const element = try home.wrapNode(id);
    const held = .{ callback, element, @as([]const Value, &args) };
    const record = vm.hold(&held);
    vm.holds = &record;
    defer vm.holds = record.outer;
    switch (reaction) {
        .attribute => |change| {
            count = 4;
            args[0] = .{ .string = try home.internString(change.name) };
            for ([_]?[]const u8{ change.old, change.new, change.namespace }, args[1..]) |text, *arg| {
                arg.* = if (text) |known| .{ .string = try strings.newCharged(vm, known) } else .null_val;
            }
        },
        .adopted => |documents| {
            count = 2;
            args[0] = try home.wrapNode(documents.from);
            args[1] = try home.wrapNode(documents.to);
        },
        else => {},
    }
    {
        const table = &self.dom.nodes.custom;
        const outer = table.open();
        defer table.close(outer);
        _ = vm.callVisible(callback, element, args[0..count]) catch |err| try shared_mod.ofFunction(self, callback).reportException(err);
    }
    try drainMicrotasks(self);
}

/// Runs them if no script is running that the callback was called from.
fn drainMicrotasks(self: *Bridge) !void {
    const table = &self.dom.nodes.custom;
    const outer = table.open();
    defer table.close(outer);
    self.js.inner.drainMicrotasks() catch |err| try self.reportException(err);
}
