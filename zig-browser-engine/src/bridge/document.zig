const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const event_target_mod = @import("event_target.zig");
const host_fn_mod = @import("host_fn.zig");
const query_mod = @import("query.zig");

const NodeId = dom_runtime_mod.NodeId;
const DomEvent = dom_runtime_mod.Event;
const Value = js_mod.Value;
const Bridge = bridge_mod.Bridge;
const addHostAccessor = host_fn_mod.addHostAccessor;
const addHostMethod = host_fn_mod.addHostMethod;
const bridgeFromCtx = host_fn_mod.bridgeFromCtx;
const jsDocGetElementById = query_mod.jsDocGetElementById;
const jsDocQuerySelector = query_mod.jsDocQuerySelector;
const jsDocQuerySelectorAll = query_mod.jsDocQuerySelectorAll;
const jsElemAddEventListener = event_target_mod.jsElemAddEventListener;
const jsElemDispatchEvent = event_target_mod.jsElemDispatchEvent;
const vmFromOpaque = host_fn_mod.vmFromOpaque;

pub fn setReadyState(self: *Bridge, state_name: []const u8) !void {
    self.ready_state = state_name;
    if (self.doc_obj) |doc_obj| {
        const vm = &self.js.inner;
        try doc_obj.set(vm.heap.alloc(), "readyState", .{ .string = try vm.heap.newString(state_name) });
    }
}

pub fn dispatchDocumentLifecycleEvent(self: *Bridge, event_type: []const u8) !void {
    if (self.dom.root == dom_runtime_mod.none) return;
    var ev = DomEvent{
        .type_name = event_type,
        .bubbles = true,
        .cancelable = false,
        .is_trusted = true,
    };
    _ = try self.events.dispatch(self.dom, self.dom.root, &ev);
    try self.dispatchWindowEvent(event_type, null);
}

pub fn readDomTitleAlloc(self: *const Bridge) ![]u8 {
    const titles = try self.dom.getElementsByTagName(self.allocator, "title");
    defer self.allocator.free(titles);
    if (titles.len > 0) {
        return self.dom.getTextContent(self.allocator, titles[0]);
    }
    return self.allocator.dupe(u8, "");
}

pub fn writeDomTitle(self: *Bridge, new_title: []const u8) !void {
    const titles = try self.dom.getElementsByTagName(self.allocator, "title");
    defer self.allocator.free(titles);
    if (titles.len > 0) {
        try self.dom.setTextContent(titles[0], new_title);
        return;
    }
    const parent = if (self.dom.head_id != dom_runtime_mod.none)
        self.dom.head_id
    else if (self.dom.html_id != dom_runtime_mod.none)
        self.dom.html_id
    else
        self.dom.root;
    if (parent != dom_runtime_mod.none) {
        const tid = try self.dom.createElement("title");
        try self.dom.setTextContent(tid, new_title);
        try self.dom.appendChild(parent, tid);
    }
}

pub fn install(self: *Bridge) !void {
    const vm = &self.js.inner;
    const ha = vm.heap.alloc();
    const doc_obj = try vm.heap.newObject(vm.object_proto);
    try addHostMethod(vm, doc_obj, "getElementById", self, jsDocGetElementById);
    try addHostMethod(vm, doc_obj, "querySelector", self, jsDocQuerySelector);
    try addHostMethod(vm, doc_obj, "querySelectorAll", self, jsDocQuerySelectorAll);
    try addHostMethod(vm, doc_obj, "createElement", self, jsDocCreateElement);
    try addHostMethod(vm, doc_obj, "addEventListener", self, jsElemAddEventListener);
    try addHostMethod(vm, doc_obj, "removeEventListener", self, event_target_mod.jsElemRemoveEventListener);
    try addHostMethod(vm, doc_obj, "dispatchEvent", self, jsElemDispatchEvent);
    try addHostAccessor(vm, doc_obj, "activeElement", self, jsDocActiveElement, null);
    try addHostAccessor(vm, doc_obj, "title", self, jsDocTitle, jsDocSetTitle);
    try doc_obj.set(ha, "__zbe_nid", .{ .number = @floatFromInt(self.dom.root) });

    try doc_obj.set(ha, "readyState", .{ .string = try vm.heap.newString(self.ready_state) });

    if (self.dom.body_id != dom_runtime_mod.none) {
        const body_val = try self.wrapNode(self.dom.body_id);
        try doc_obj.set(ha, "body", body_val);
    } else {
        try doc_obj.set(ha, "body", .null_val);
    }
    if (self.dom.html_id != dom_runtime_mod.none) {
        const html_val = try self.wrapNode(self.dom.html_id);
        try doc_obj.set(ha, "documentElement", html_val);
    } else {
        try doc_obj.set(ha, "documentElement", .null_val);
    }

    self.doc_obj = doc_obj;
}

fn jsDocTitle(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, _: []const Value) anyerror!Value {
    const bridge = bridgeFromCtx(ctx);
    const title = try bridge.readDomTitleAlloc();
    defer bridge.allocator.free(title);
    return .{ .string = try vmFromOpaque(vm_p).heap.newString(title) };
}

fn jsDocSetTitle(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const title = try vmFromOpaque(vm_p).valueToString(host_fn_mod.assigned(args));
    const bridge = bridgeFromCtx(ctx);
    bridge.writeDomTitle(title.bytes) catch |err| return bridge.refused(err, .undefined);
    return .undefined;
}

fn jsDocActiveElement(_: *anyopaque, ctx: ?*anyopaque, _: Value, _: []const Value) anyerror!Value {
    const bridge = bridgeFromCtx(ctx);
    const doc = bridge.dom;
    // An element that was disabled keeps the focus until the next frame.
    const id = doc.active_element;
    if (doc.isConnected(id)) {
        // Outside its shadow tree, focus shows only as the host.
        return bridge.wrapNode(dom_runtime_mod.shadow.retarget(doc, id, doc.root));
    }
    for ([_]NodeId{ doc.body_id, doc.html_id }) |fallback| {
        if (doc.isConnected(fallback)) return bridge.wrapNode(fallback);
    }
    return .null_val;
}

fn jsDocCreateElement(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    if (args.len == 0) return .null_val;
    const tag_s = try vm.valueToString(args[0]);
    const nid = bridge.dom.createElement(tag_s.bytes) catch |err| return bridge.refused(err, .null_val);
    return try bridge.wrapNode(nid);
}
