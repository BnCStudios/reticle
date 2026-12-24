const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const content_mod = @import("content.zig");
const failures_mod = @import("failures.zig");
const strings_mod = @import("strings.zig");

const NodeId = dom_runtime_mod.NodeId;
const Value = js_mod.Value;
const JsObject = js_mod.value.JsObject;
const Bridge = bridge_mod.Bridge;
const ContentProperty = content_mod.ContentProperty;
const ContentText = content_mod.ContentText;
const MirroredText = strings_mod.MirroredText;
const isEngineFailure = failures_mod.isEngineFailure;

pub const WrapperEntry = struct {
    node_id: NodeId,
    obj: *JsObject,
    /// DOM generation the properties were last written for.
    generation: ?u64 = null,
    /// Last text handed out for each content property, indexed by `ContentProperty`.
    content: std.EnumArray(ContentProperty, ContentText) = .initFill(.{}),
    class_name: MirroredText = .{},
    id: MirroredText = .{},
    value: MirroredText = .{},
    /// The root of its tree and whether it stays, as the current collection found.
    tree: NodeId = dom_runtime_mod.none,
    kept: bool = false,
};

/// Commits any JS property assignments (`textContent`, `innerHTML`, `className`,
/// `id`, `value`, `document.title`) back into `dom_runtime_mod.Dom`.
pub fn syncWrappersToDom(self: *Bridge) !void {
    if (self.syncing) return;
    self.syncing = true;
    defer self.syncing = false;

    const vm = &self.js.inner;

    // 1. Sync document.title and document.cookie
    if (self.doc_obj) |doc_obj| {
        if (try self.title.pageAssigned(vm, doc_obj, "title")) |assigned| {
            try self.writeDomTitle(assigned.bytes);
            try self.title.write(vm, doc_obj, "title", assigned.bytes);
        }
        if (try self.cookie.pageAssigned(vm, doc_obj, "cookie")) |assigned| {
            _ = try self.profile.cookies.setCookie(
                self.current_url.*,
                assigned.bytes,
                self.epoch_s.*,
                false,
            );
            self.devtools.trace.record(
                self.epoch_s.*,
                self.timers.now_ms,
                .cookie,
                "document.cookie.set",
                self.current_url.*,
            ) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
            };
            try self.refreshDocumentCookie();
        }
    }

    // 2. Sync each wrapped element (index loop to avoid slice invalidation)
    var w_idx: usize = 0;
    while (w_idx < self.wrappers.items.len) : (w_idx += 1) {
        const entry = self.wrappers.items[w_idx];
        if (self.dom.get(entry.node_id) == null) continue;

        if (wrapperIsUntouched(&entry)) {
            if (entry.generation != self.dom.generation) try refreshWrapperEntryByIndex(self, w_idx);
            continue;
        }

        try self.applyShadowedContent(entry.obj, entry.node_id);
        // A page's own toString() may have wrapped more nodes and moved the entries.
        const w = &self.wrappers.items[w_idx];
        // Reported only after the refresh below, or the assignment would fail every later sync.
        var failure: ?anyerror = null;

        if (try w.class_name.pageAssigned(vm, w.obj, "className")) |text| {
            self.dom.setAttribute(w.node_id, "class", text.bytes) catch |err| {
                if (isEngineFailure(err)) failure = err;
            };
        }

        if (try w.id.pageAssigned(vm, w.obj, "id")) |text| {
            self.dom.setAttribute(w.node_id, "id", text.bytes) catch |err| {
                if (isEngineFailure(err)) failure = err;
            };
        }

        if (try w.value.pageAssigned(vm, w.obj, "value")) |text| {
            dom_runtime_mod.forms.setValue(self.dom, w.node_id, text.bytes) catch |err| {
                if (isEngineFailure(err)) failure = err;
            };
        }

        try refreshWrapperEntryByIndex(self, w_idx);
        if (failure) |err| return self.failDispatch(err);
    }

    if (self.host.document_changed) |f| f(self.host.ctx) catch |err| return self.noteFailure(err);

    // 3. Detect `location.href = "..."` and `location.hash = "..."` assignments
    if (self.location_obj) |loc_obj| {
        if (try self.location_hash.pageAssigned(vm, loc_obj, "hash")) |assigned| {
            try self.location_hash.write(vm, loc_obj, "hash", if (self.location_hash.js) |js| js.bytes else "");
            const name = if (std.mem.startsWith(u8, assigned.bytes, "#")) assigned.bytes[1..] else assigned.bytes;
            const url = self.current_url.*;
            const base = url[0 .. std.mem.indexOfScalar(u8, url, '#') orelse url.len];
            const target = try std.fmt.allocPrint(self.allocator, "{s}#{s}", .{ base, name });
            defer self.allocator.free(target);
            if (self.host.location_assign) |assign_fn| {
                assign_fn(self.host.ctx, target, false) catch |err| {
                    if (isEngineFailure(err)) return err;
                };
            }
        }
        if (try self.location_href.pageAssigned(vm, loc_obj, "href")) |target| {
            // `href` keeps naming the current document until the navigation happens, so one
            // assignment asks for exactly one navigation.
            try self.location_href.write(vm, loc_obj, "href", self.current_url.*);
            if (self.host.location_assign) |assign_fn| {
                assign_fn(self.host.ctx, target.bytes, false) catch |err| {
                    if (isEngineFailure(err)) return err;
                };
            }
        }
    }
}

/// A conversion of the page that throws here leaves the document behind the page's state, so
/// for a dispatch it is a failure and not an exception of the listener.
pub fn syncAroundListener(self: *Bridge) !void {
    self.syncWrappersToDom() catch |err| return if (err == error.JsException) error.WrapperSyncFailed else err;
}

fn wrapperIsUntouched(w: *const WrapperEntry) bool {
    for (std.enums.values(ContentProperty)) |property| {
        if (w.obj.getOwnProp(@tagName(property)) != null) return false;
    }
    if (w.obj.getOwnProp("checked") != null) return false;
    return w.class_name.isUntouched(w.obj, "className") and
        w.id.isUntouched(w.obj, "id") and
        w.value.isUntouched(w.obj, "value");
}

pub fn refreshAllWrappers(self: *Bridge) !void {
    var idx: usize = 0;
    while (idx < self.wrappers.items.len) : (idx += 1) {
        if (self.wrappers.items[idx].generation == self.dom.generation) continue;
        try refreshWrapperEntryByIndex(self, idx);
    }
    if (self.doc_obj) |doc_obj| {
        const vm = &self.js.inner;
        const cur_title = try self.readDomTitleAlloc();
        defer self.allocator.free(cur_title);
        try self.title.write(vm, doc_obj, "title", cur_title);
        try self.refreshDocumentCookie();
    }
    try self.refreshStorageLengths();
    if (self.host.document_changed) |f| f(self.host.ctx) catch |err| return self.noteFailure(err);
}

fn findWrapperObj(self: *const Bridge, node_id: NodeId) ?*JsObject {
    for (self.wrappers.items) |w| {
        if (w.node_id == node_id) return w.obj;
    }
    return null;
}

pub fn wrapNode(self: *Bridge, node_id: NodeId) anyerror!Value {
    if (node_id == dom_runtime_mod.none or self.dom.get(node_id) == null) {
        return .null_val;
    }
    for (self.wrappers.items, 0..) |w, idx| {
        if (w.node_id == node_id) {
            if (w.generation != self.dom.generation) try refreshWrapperEntryByIndex(self, idx);
            return .{ .object = self.wrappers.items[idx].obj };
        }
    }
    self.hurryWhenFull(self.wrappers.items.len, self.wrappers_due);
    if (self.wrappers.items.len >= self.max_wrappers) {
        return error.HeapLimitExceeded;
    }

    const vm = &self.js.inner;
    const ha = vm.heap.alloc();
    const obj = try vm.heap.newObject(self.element_proto);
    try obj.set(ha, "__zbe_nid", .{ .number = @floatFromInt(node_id) });

    const n = self.dom.get(node_id).?;
    var upper_buf: [64]u8 = undefined;
    const tag_len = @min(n.tag.len, upper_buf.len);
    for (n.tag[0..tag_len], 0..) |c, i| upper_buf[i] = std.ascii.toUpper(c);
    try obj.set(ha, "tagName", .{ .string = try vm.heap.newString(upper_buf[0..tag_len]) });

    const cl_obj = try vm.heap.newObject(self.class_list_proto);
    try cl_obj.set(ha, "__zbe_nid", .{ .number = @floatFromInt(node_id) });
    try obj.set(ha, "classList", .{ .object = cl_obj });
    if (findWrapperObj(self, n.shadow_root)) |sr_obj| try sr_obj.set(ha, "host", .{ .object = obj });

    try self.wrappers.append(self.allocator, .{ .node_id = node_id, .obj = obj });
    const new_idx = self.wrappers.items.len - 1;
    errdefer _ = self.wrappers.pop();

    try refreshWrapperEntryByIndex(self, new_idx);
    return .{ .object = obj };
}

fn refreshWrapperEntryByIndex(self: *Bridge, idx: usize) !void {
    const vm = &self.js.inner;
    const ha = vm.heap.alloc();
    const entry = &self.wrappers.items[idx];
    const node_id = entry.node_id;
    const obj = entry.obj;
    const generation = self.dom.generation;

    try entry.class_name.write(vm, obj, "className", self.dom.getAttribute(node_id, "class") orelse "");
    try entry.id.write(vm, obj, "id", self.dom.getAttribute(node_id, "id") orelse "");

    const val_str = dom_runtime_mod.forms.getValue(self.dom, self.allocator, node_id) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.InvalidNode => try self.allocator.dupe(u8, ""),
    };
    defer self.allocator.free(val_str);
    try entry.value.write(vm, obj, "value", val_str);

    if (self.dom.get(node_id)) |node| {
        if (node.isShadowRoot()) {
            const mode_str: []const u8 = switch (node.shadow_mode) {
                .open => "open",
                .closed => "closed",
            };
            try obj.set(ha, "mode", .{ .string = try self.internString(mode_str) });
            try obj.set(ha, "delegatesFocus", .{ .bool_val = node.shadow_delegates_focus });
            try obj.set(ha, "clonable", .{ .bool_val = node.shadow_clonable });
            try obj.set(ha, "serializable", .{ .bool_val = node.shadow_serializable });
            if (findWrapperObj(self, node.shadow_host)) |host_obj| {
                try obj.set(ha, "host", .{ .object = host_obj });
            } else {
                try obj.set(ha, "host", .null_val);
            }
        } else if (self.dom.shadowRoot(node_id)) |sr_id| {
            // WHATWG DOM: element.shadowRoot returns the ShadowRoot only when mode == "open".
            if (self.dom.shadowMode(sr_id) == .open) {
                const sr_val: Value = if (findWrapperObj(self, sr_id)) |existing|
                    .{ .object = existing }
                else
                    try self.wrapNode(sr_id);
                try obj.set(ha, "shadowRoot", sr_val);
            } else {
                try obj.set(ha, "shadowRoot", .null_val);
            }
        } else {
            try obj.set(ha, "shadowRoot", .null_val);
        }
    }
    // Wrapping a shadow root above may have moved the entry.
    self.wrappers.items[idx].generation = generation;
}
