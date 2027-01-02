//! The prototypes and constructors of the document's interfaces. Most pages need few of them, so
//! each is made when a page first meets it: by naming the constructor, or by getting an object.

const std = @import("std");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const animations = @import("animations.zig");
const aria_attributes = @import("aria_attributes.zig");
const attribute_nodes = @import("attribute_nodes.zig");
const attributes = @import("attributes.zig");
const box_metrics = @import("box_metrics.zig");
const character_data = @import("character_data.zig");
const class_list = @import("class_list.zig");
const crypto = @import("crypto.zig");
const css_rules = @import("css_rules.zig");
const cookies = @import("cookies.zig");
const custom_elements = @import("custom_elements.zig");
const dataset = @import("dataset.zig");
const document = @import("document.zig");
const documents = @import("documents.zig");
const dom_exception = @import("dom_exception.zig");
const document_facts = @import("document_facts.zig");
const font_set = @import("font_set.zig");
const dom_rect = @import("dom_rect.zig");
const editing_state = @import("editing_state.zig");
const event_classes = @import("event_classes.zig");
const event_target = @import("event_target.zig");
const file_elements = @import("file_elements.zig");
const handlers = @import("handlers.zig");
const host_fn_mod = @import("host_fn.zig");
const hyperlinks = @import("hyperlinks.zig");
const image_element = @import("image_element.zig");
const inner_text = @import("inner_text.zig");
const interface_names = @import("interface_names.zig");
const intersection_observer = @import("intersection_observer.zig");
const markup = @import("markup.zig");
const markup_writing = @import("markup_writing.zig");
const named_globals = @import("named_globals.zig");
const media_list = @import("media_list.zig");
const members = @import("members.zig");
const navigator = @import("navigator.zig");
const node_lists = @import("node_lists.zig");
const mutation_observer = @import("mutation_observer.zig");
const nodes = @import("nodes.zig");
const plain_target = @import("plain_target.zig");
const option_element = @import("option_element.zig");
const query = @import("query.zig");
const range = @import("range.zig");
const reflected = @import("reflected.zig");
const resize_observer = @import("resize_observer.zig");
const labels = @import("labels.zig");
const script_element = @import("script_element.zig");
const select_element = @import("select_element.zig");
const selection = @import("selection.zig");
const shadow = @import("shadow.zig");
const sheet_lists = @import("sheet_lists.zig");
const style_declaration = @import("style_declaration.zig");
const style_sheets = @import("style_sheets.zig");
const submission_attributes = @import("submission_attributes.zig");
const traversal = @import("traversal.zig");
const tree_reading = @import("tree_reading.zig");
const viewport_api = @import("viewport_api.zig");
const visibility = @import("visibility.zig");
const visual_viewport = @import("visual_viewport.zig");
const xml = @import("xml.zig");
const xml_http_request = @import("xml_http_request.zig");

const Bridge = bridge_mod.Bridge;
const JsObject = js_mod.value.JsObject;
const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;
const instances = js_mod.instances;
pub const Interface = interface_names.Interface;

pub const Table = struct {
    prototypes: std.EnumArray(Interface, ?*JsObject) = .initFill(null),
    constructors: std.EnumArray(Interface, ?*js_mod.value.JsNativeFn) = .initFill(null),
    /// `document.fonts`, and what its `ready` is.
    fonts: ?*JsObject = null,
    fonts_ready: ?*js_mod.value.JsPromise = null,
    visual_viewport: visual_viewport.Table = .{},
    crypto: ?*JsObject = null,
    selection: ?*JsObject = null,
    /// Whether a task is queued that fires `selectionchange`.
    tells_selection: bool = false,
    navigator: navigator.Table = .{},
    /// Why modules of the page cannot run, by the number that `engine/module_scripts.zig` gave them.
    module_errors: std.ArrayList(Value) = .empty,
    /// What script made `document.domain`.
    domain: ?*js_mod.value.JsString = null,
};

/// Which interfaces get what the families of `registry.zig` put on `Bridge.element_proto`. A member
/// that is not here belongs to `Element`.
const homes = std.StaticStringMap([]const Interface).initComptime(blk: {
    @setEvalBranchQuota(100_000);
    const controls = [_]Interface{ .HTMLInputElement, .HTMLTextAreaElement, .HTMLSelectElement, .HTMLButtonElement };
    const fields = [_]Interface{ .HTMLInputElement, .HTMLTextAreaElement };
    const validated = controls ++ [_]Interface{ .HTMLFieldSetElement, .HTMLOutputElement, .HTMLObjectElement };
    const Home = struct { []const u8, []const Interface };
    var shown: []const Home = &.{};
    for (reflected.properties) |property| {
        if (property.tags.len > 0) shown = shown ++ &[_]Home{.{ property.property, interfacesOf(property.tags) }};
    }
    break :blk shown ++ [_]Home{
        .{ "addEventListener", &.{.EventTarget} },
        .{ "removeEventListener", &.{.EventTarget} },
        .{ "dispatchEvent", &.{.EventTarget} },
        .{ "textContent", &.{.Node} },
        .{ "innerHTML", &.{ .Element, .ShadowRoot } },
        .{ "host", &.{.ShadowRoot} },
        .{ "mode", &.{.ShadowRoot} },
        .{ "delegatesFocus", &.{.ShadowRoot} },
        .{ "clonable", &.{.ShadowRoot} },
        .{ "serializable", &.{.ShadowRoot} },
        .{ "slotAssignment", &.{.ShadowRoot} },
        .{ "dir", &.{.HTMLElement} },
        .{ "title", &.{.HTMLElement} },
        .{ "lang", &.{.HTMLElement} },
        .{ "accessKey", &.{.HTMLElement} },
        .{ "inert", &.{.HTMLElement} },
        .{ "hidden", &.{.HTMLElement} },
        .{ "tabIndex", &.{ .HTMLElement, .SVGElement, .MathMLElement } },
        .{ "autofocus", &.{ .HTMLElement, .SVGElement, .MathMLElement } },
        .{ "focus", &.{ .HTMLElement, .SVGElement } },
        .{ "blur", &.{ .HTMLElement, .SVGElement } },
        .{ "checked", &.{.HTMLInputElement} },
        .{ "value", &(controls ++ [_]Interface{ .HTMLOptionElement, .HTMLDataElement, .HTMLParamElement }) },
        .{ "checkValidity", &(validated ++ [_]Interface{.HTMLFormElement}) },
        .{ "reportValidity", &(validated ++ [_]Interface{.HTMLFormElement}) },
        .{ "validationMessage", &validated },
        .{ "submit", &.{.HTMLFormElement} },
        .{ "requestSubmit", &.{.HTMLFormElement} },
        .{ "reset", &.{.HTMLFormElement} },
        .{ "select", &fields },
        .{ "setSelectionRange", &fields },
        .{ "setRangeText", &fields },
        .{ "selectionStart", &fields },
        .{ "selectionEnd", &fields },
        .{ "selectionDirection", &fields },
    };
});

/// The interfaces of these elements, each once. What sound and video share is on that of both.
fn interfacesOf(comptime tags: []const []const u8) []const Interface {
    var out: []const Interface = &.{};
    for (tags) |tag| {
        const own = interface_names.ofHtml(tag);
        if (std.mem.indexOfScalar(Interface, out, own) == null) out = out ++ &[_]Interface{own};
    }
    if (std.mem.indexOfScalar(Interface, out, .HTMLAudioElement) == null) return out;
    var shared: []const Interface = &.{.HTMLMediaElement};
    for (out) |own| {
        if (own.parent() != .HTMLMediaElement) shared = shared ++ &[_]Interface{own};
    }
    return shared;
}

/// Whether `val` is a node that `interface` is for.
pub fn isNodeOf(self: *Bridge, val: Value, interface: Interface) bool {
    // An attribute is a node that the document has no number for.
    const id = host_fn_mod.extractNodeId(val) orelse return interface == .Node and attribute_nodes.isAttribute(val);
    return interface_names.isOf(self.dom.get(id) orelse return false, interface);
}

/// The members that are written for an interface.
fn ownMembers(comptime interface: Interface) []const members.Member {
    return switch (interface) {
        .Node => tree_reading.node ++ nodes.node ++ tree_reading.constants,
        .Element => attributes.element ++ class_list.element ++ query.element ++ query.parent ++ tree_reading.element ++ tree_reading.parent ++ tree_reading.sibling ++ nodes.parent ++ nodes.child ++ nodes.element ++ markup.element ++ markup.with_inside ++ attribute_nodes.element ++ box_metrics.element ++ visibility.element ++ aria_attributes.element ++ shadow.host ++ shadow.slottable ++ animations.owner,
        .HTMLElement => event_target.clicking ++ box_metrics.html_element ++ inner_text.element ++ dataset.element ++ style_declaration.element ++ script_element.with_nonce ++ editing_state.element,
        .CharacterData => character_data.character_data ++ tree_reading.sibling ++ nodes.child,
        .Text => character_data.text ++ shadow.slottable,
        .ProcessingInstruction => character_data.processing_instruction ++ style_sheets.instruction,
        .DocumentType => document.doctype ++ nodes.child,
        .DocumentFragment => query.parent ++ query.by_id ++ tree_reading.parent ++ nodes.parent,
        .ShadowRoot => markup.with_inside ++ sheet_lists.scope ++ style_sheets.scope ++ animations.owner,
        .Document => document.document ++ cookies.members ++ document_facts.members ++ sheet_lists.scope ++ style_sheets.scope ++ query.parent ++ query.by_id ++ query.document ++ tree_reading.parent ++ nodes.parent ++ viewport_api.document ++ event_classes.document ++ traversal.document ++ range.document ++ selection.document ++ markup_writing.document ++ animations.owner,
        .DOMImplementation => document.implementation,
        .DOMParser => documents.parser,
        .XMLSerializer => xml.serializer,
        .HTMLTemplateElement => documents.template ++ file_elements.template,
        .NodeList => node_lists.node_list,
        .HTMLCollection => node_lists.collection,
        .HTMLOptionsCollection => select_element.collection,
        .HTMLOptionElement => option_element.element,
        .HTMLSlotElement => shadow.slot,
        .HTMLSelectElement => select_element.element ++ labels.labelable,
        .HTMLTextAreaElement, .HTMLMeterElement, .HTMLOutputElement, .HTMLProgressElement => labels.labelable,
        .HTMLLabelElement => labels.label,
        .NamedNodeMap => attribute_nodes.map,
        .Attr => attribute_nodes.attribute,
        .DOMTokenList => class_list.token_list,
        .CSSStyleDeclaration => style_declaration.declaration,
        .SVGElement, .MathMLElement => dataset.element ++ style_declaration.element ++ script_element.with_nonce,
        .DOMException => dom_exception.members,
        .HTMLStyleElement => style_sheets.style_element,
        .SVGStyleElement => style_sheets.linking_element,
        .StyleSheet => style_sheets.base,
        .CSSStyleSheet => style_sheets.own,
        .StyleSheetList => sheet_lists.list,
        .MediaList => media_list.list,
        .CSSRuleList => css_rules.list,
        .CSSRule => css_rules.base,
        .CSSStyleRule => css_rules.style_rule,
        .CSSNestedDeclarations, .CSSFontFaceRule => css_rules.only_style,
        .CSSGroupingRule => css_rules.grouping,
        .CSSConditionRule => css_rules.condition,
        .CSSMediaRule => css_rules.with_media,
        .CSSContainerRule => css_rules.container,
        .CSSLayerBlockRule => css_rules.layer_block,
        .CSSLayerStatementRule => css_rules.layer_statement,
        .CSSScopeRule => css_rules.scope,
        .CSSImportRule => css_rules.import,
        .CSSNamespaceRule => css_rules.namespace,
        .CSSKeyframesRule => css_rules.keyframes,
        .CSSKeyframeRule => css_rules.keyframe,
        .CSSPageRule => css_rules.page,
        .CSSMarginRule, .CSSPositionTryRule => css_rules.named_style,
        .CSSPropertyRule => css_rules.property,
        .CSSCounterStyleRule => css_rules.counter_style,
        .CSSFontFeatureValuesRule => css_rules.font_feature_values,
        .CSSFontPaletteValuesRule => css_rules.font_palette_values,
        .CSSViewTransitionRule => css_rules.view_transition,
        .FontFaceSet => font_set.members,
        .IntersectionObserver => intersection_observer.members,
        .IntersectionObserverEntry => intersection_observer.entry_members,
        .ResizeObserver => resize_observer.members,
        .ResizeObserverEntry => resize_observer.entry_members,
        .ResizeObserverSize => resize_observer.size_members,
        .VisualViewport => visual_viewport.members,
        .MutationObserver => mutation_observer.observer,
        .MutationRecord => mutation_observer.record,
        .AbstractRange => range.abstract,
        .Range => range.range_members,
        .Selection => selection.members,
        .NodeIterator => traversal.iterator,
        .TreeWalker => traversal.walker,
        .Crypto => crypto.crypto,
        .CustomElementRegistry => custom_elements.registry,
        .Navigator => navigator.members,
        .XMLHttpRequestEventTarget => xml_http_request.event_target,
        .XMLHttpRequest => xml_http_request.request,
        .HTMLScriptElement => script_element.members,
        .DOMRectReadOnly => dom_rect.read_only,
        .DOMRect => dom_rect.rect_members,
        .DOMRectList => dom_rect.list_members,
        .HTMLImageElement => image_element.members,
        .HTMLAnchorElement => hyperlinks.anchor ++ class_list.with_rel,
        .HTMLFormElement => class_list.with_rel ++ submission_attributes.form,
        .SVGAElement => class_list.with_rel,
        .HTMLButtonElement => submission_attributes.button ++ labels.labelable,
        .HTMLInputElement => submission_attributes.button ++ labels.labelable ++ image_element.button,
        .HTMLTrackElement => file_elements.track,
        .HTMLAreaElement => hyperlinks.area ++ class_list.with_rel,
        .HTMLBaseElement => hyperlinks.base,
        .HTMLLinkElement => class_list.with_rel ++ file_elements.link ++ style_sheets.linking_element,
        .HTMLIFrameElement => file_elements.iframe ++ class_list.with_sandbox,
        else => if (comptime interface.is(.Event)) comptime event_classes.membersOf(interface) else &.{},
    };
}

pub fn install(self: *Bridge) !void {
    const vm = &self.js.inner;
    const names = comptime std.enums.values(Interface);
    const window = vm.realm.global_object;
    // At the end, so that scripts find their own globals before these.
    try window.props.ensureUnusedCapacity(vm.heap.alloc(), names.len + 1);
    for (names) |interface| addLazy(window, @tagName(interface));
    addLazy(window, image_element.constructor_name);
    window.updateIndex(vm.heap.alloc());
    window.proto = try prototype(self, .Window);
}

fn addLazy(window: *JsObject, name: []const u8) void {
    var compared: usize = 0;
    if (window.locate(name, &compared) != null) return;
    window.props.appendAssumeCapacity(.{ .key = name, .val = .undefined, .enumerable = false, .lazy = .host });
    window.has_lazy = true;
}

/// What the engine asks for when script first reads the name of an interface.
pub fn make(ctx: *anyopaque, name: []const u8) js_mod.Error!Value {
    const self: *Bridge = @ptrCast(@alignCast(ctx));
    if (std.mem.eql(u8, name, image_element.constructor_name)) {
        return image_element.makeConstructor(self) catch |err| return self.js.inner.mapNativeError(err);
    }
    const interface = std.meta.stringToEnum(Interface, name).?;
    _ = prototype(self, interface) catch |err| return self.js.inner.mapNativeError(err);
    return .{ .native_fn = self.interfaces.constructors.get(interface).? };
}

pub fn prototype(self: *Bridge, interface: Interface) anyerror!*JsObject {
    if (self.interfaces.prototypes.get(interface)) |made| return made;
    const before = self.enter();
    defer self.leave(before);
    const vm = &self.js.inner;
    const alloc = vm.heap.alloc();
    const parent = interface.parent();
    const inherited = if (parent) |p| try prototype(self, p) else if (interface == .DOMException) vm.realm.error_proto else vm.realm.object_proto;
    const above = if (interface == .Window) try named_globals.create(self, inherited) else inherited;
    const proto = try vm.heap.newObject(above);

    const home = self.homes.getPtr(interface);
    home.* = .{ .bridge = self, .interface = interface };
    if (self.element_proto) |families| for (families.props.items) |member| {
        const all: []const Interface = homes.get(member.key) orelse &.{.Element};
        if (std.mem.indexOfScalar(Interface, all, interface) == null) continue;
        var own = member.whole();
        own.val = try host_fn_mod.atHome(vm, own.val, home);
        if (own.getter) |get| own.getter = try host_fn_mod.atHome(vm, get, home);
        if (own.setter) |set| own.setter = try host_fn_mod.atHome(vm, set, home);
        try proto.append(alloc, try .from(alloc, own));
    };
    const iterable = .{ "entries", "keys", "values", "forEach" };
    if (interface == .NodeList) try node_lists.addArrayMethods(vm, proto, &iterable);
    switch (interface) {
        inline else => |known| {
            @setEvalBranchQuota(100_000);
            const list = comptime ownMembers(known);
            if (list.len > 0) try members.add(self, proto, known, list);
        },
    }
    switch (interface) {
        .HTMLElement, .SVGElement, .MathMLElement => try handlers.addProperties(self, proto, .element),
        .HTMLBodyElement, .HTMLFrameSetElement => try handlers.addProperties(self, proto, .body),
        .Document => try handlers.addProperties(self, proto, .document),
        else => {},
    }
    if (interface == .DOMTokenList) try node_lists.addArrayMethods(vm, proto, &iterable);
    if (interface == .CSSStyleDeclaration) try style_declaration.addProperties(self, proto);
    switch (interface) {
        .NodeList, .DOMTokenList, .HTMLCollection, .NamedNodeMap, .CSSStyleDeclaration, .StyleSheetList, .MediaList, .CSSRuleList, .CSSKeyframesRule, .DOMRectList => try node_lists.addIterator(vm, proto),
        else => {},
    }
    if (interface == .Crypto and crypto.isSecure(self)) try members.add(self, proto, .Crypto, crypto.secure);
    try js_mod.install.toStringTag(vm, proto, @tagName(interface));

    const constructor = switch (interface) {
        inline else => |known| try js_mod.install.hiddenConstructor(vm, @tagName(known), if (comptime isEvent(known)) event_classes.lengthOf(known) else 0, Constructor(known).call, self, proto),
    };
    if (takesCallback(interface)) constructor.length = 1;
    const statics = try js_mod.install.statics(vm, constructor);
    if (parent) |p| statics.proto = try js_mod.install.statics(vm, self.interfaces.constructors.get(p).?);
    switch (interface) {
        .Node => try members.add(self, statics, .Node, tree_reading.constants),
        .HTMLScriptElement => try script_element.addStatics(self, statics),
        .HTMLTrackElement => try members.add(self, statics, .HTMLTrackElement, file_elements.track_states),
        .Document => try members.add(self, statics, .Document, documents.statics),
        .DOMException => try members.add(self, statics, .DOMException, dom_exception.constants),
        .CSSRule => try members.add(self, statics, .CSSRule, css_rules.constants),
        .NodeFilter => try members.add(self, statics, .NodeFilter, traversal.filter_constants),
        .Range => try members.add(self, statics, .Range, range.constants),
        .XMLHttpRequest => try members.add(self, statics, .XMLHttpRequest, xml_http_request.constants),
        inline .Event, .WheelEvent, .KeyboardEvent => |known| try members.add(self, statics, known, event_classes.constantsOf(known)),
        inline .DOMRectReadOnly, .DOMRect => |known| try members.add(self, statics, known, dom_rect.statics(known == .DOMRect)),
        else => {},
    }
    self.interfaces.constructors.set(interface, constructor);
    self.interfaces.prototypes.set(interface, proto);
    return proto;
}

fn isEvent(comptime interface: Interface) bool {
    @setEvalBranchQuota(10_000);
    return interface.is(.Event);
}

fn Constructor(comptime interface: Interface) type {
    return struct {
        fn call(vm: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
            const self = host_fn_mod.bridgeFromCtx(ctx);
            return construct(@ptrCast(@alignCast(vm)), self, interface, args) catch |err| return self.noteFailure(err);
        }
    };
}

fn takesCallback(interface: Interface) bool {
    return interface == .MutationObserver or interface == .ResizeObserver or interface == .IntersectionObserver;
}

fn construct(vm: *Vm, self: *Bridge, interface: Interface, args: []const Value) anyerror!Value {
    const new_target = instances.takeNewTarget(vm);
    const failed = "Failed to construct '{s}': ";
    const has_own = switch (interface) {
        .Text, .Comment, .Document, .DocumentFragment, .DOMParser, .XMLSerializer, .EventTarget, .DOMException, .CSSStyleSheet, .DOMRectReadOnly, .DOMRect, .XMLHttpRequest, .Range, .StaticRange => true,
        .BeforeUnloadEvent, .TextEvent => false,
        else => interface.is(.Event) or takesCallback(interface),
    };
    if (new_target == .undefined) {
        if (!has_own and !interface.is(.HTMLElement)) return vm.throwJsError("TypeError", "Illegal constructor");
        return fail(vm, self, failed ++ "Please use the 'new' operator, this DOM object constructor cannot be called as a function.", interface);
    }
    if (interface.is(.HTMLElement)) if (try custom_elements.construct(vm, self, interface, new_target)) |element| return element;
    if (!has_own) return fail(vm, self, failed ++ "Illegal constructor", interface);

    if (takesCallback(interface)) {
        if (args.len == 0) return fail(vm, self, failed ++ "1 argument required, but only 0 present.", interface);
        if (!args[0].isCallable()) return fail(vm, self, failed ++ "parameter 1 is not of type 'Function'.", interface);
    }

    // Conversions run script, so the prototype is found first.
    const proto = try instances.ownProto(vm, new_target) orelse try prototype(self, interface);
    if (interface.is(.Event)) switch (interface) {
        inline else => |known| if (comptime isEvent(known)) return try event_classes.construct(self, known, proto, args),
    };
    if (interface == .DOMException) return try dom_exception.construct(vm, proto, args);
    if (interface == .CSSStyleSheet) return try style_sheets.construct(self, proto, args);
    if (interface.is(.DOMRectReadOnly)) return try dom_rect.construct(vm, proto, args);
    if (interface == .MutationObserver) return try mutation_observer.construct(self, proto, args[0]);
    if (interface == .ResizeObserver) return try resize_observer.construct(self, proto, args[0]);
    if (interface == .IntersectionObserver) return try intersection_observer.construct(self, proto, args);
    if (interface == .DOMParser) return try documents.constructParser(self, proto);
    if (interface == .XMLSerializer) return try xml.constructSerializer(self, proto);
    if (interface == .XMLHttpRequest) return try xml_http_request.construct(self, proto);
    if (interface == .Range) return try range.construct(self, proto);
    if (interface == .StaticRange) return try range.constructStatic(self, proto, args);
    if (interface == .EventTarget) return try plain_target.PlainTarget.create(vm, proto, .{});
    const text = if (interface == .Document or args.len == 0 or args[0] == .undefined) "" else (try vm.valueToString(args[0])).bytes;
    const id = switch (interface) {
        .Text => try self.dom.createTextNode(text),
        .Comment => try self.dom.createComment(text),
        .Document => try documents.construct(self),
        else => try self.dom.createDocumentFragment(),
    };
    const made = try self.wrapNode(id);
    made.object.proto = proto;
    return made;
}

fn fail(vm: *Vm, self: *Bridge, comptime format: []const u8, interface: Interface) anyerror {
    const message = try std.fmt.allocPrint(self.allocator, format, .{@tagName(interface)});
    defer self.allocator.free(message);
    return vm.throwJsError("TypeError", message);
}
