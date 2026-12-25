//! The selection of text fields for scripts: `selectionStart` and the like, `select()`,
//! `setSelectionRange()` and `setRangeText()`; and how far their text is scrolled.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const host_fn_mod = @import("host_fn.zig");

const text_edit = dom_runtime_mod.text_edit;
const text_units = dom_runtime_mod.text_units;
const NodeId = dom_runtime_mod.NodeId;
const InputType = dom_runtime_mod.input_value.Type;
const Selection = text_edit.Selection;
const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;
const Bridge = bridge_mod.Bridge;
const addHostAccessor = host_fn_mod.addHostAccessor;
const addHostMethod = host_fn_mod.addHostMethod;
const bridgeFromCtx = host_fn_mod.bridgeFromCtx;
const extractNodeId = host_fn_mod.extractNodeId;
const vmFromOpaque = host_fn_mod.vmFromOpaque;

const Part = enum { selectionStart, selectionEnd, selectionDirection };

pub fn install(self: *Bridge) !void {
    const vm = &self.js.inner;
    const proto = self.element_proto.?;
    inline for (comptime std.enums.values(Part)) |part| {
        const Accessor = PartAccessor(part);
        try addHostAccessor(vm, proto, @tagName(part), self, Accessor.get, Accessor.set);
    }
    inline for (.{ "scrollLeft", "scrollTop" }, 0..) |name, axis| {
        const Accessor = ScrollAccessor(name, axis);
        try addHostAccessor(vm, proto, name, self, Accessor.get, Accessor.set);
    }
    try addHostMethod(vm, proto, "select", self, jsSelect);
    try addHostMethod(vm, proto, "setSelectionRange", self, jsSetSelectionRange);
    try addHostMethod(vm, proto, "setRangeText", self, jsSetRangeText);
}

/// A field that a script works on, with its value, which it owns.
const Field = struct {
    bridge: *Bridge,
    id: NodeId,
    value: []u8,

    fn of(vm: *Vm, bridge: *Bridge, this_val: Value) !?Field {
        const id = extractNodeId(this_val) orelse return null;
        const n = bridge.dom.get(id) orelse return null;
        if (n.kind != .element or !(std.mem.eql(u8, n.tag, "input") or std.mem.eql(u8, n.tag, "textarea"))) return null;
        try bridge.syncWrappersToDom();
        const value = try dom_runtime_mod.forms.getText(bridge.dom, bridge.allocator, id);
        errdefer bridge.allocator.free(value);
        try vm.chargeText(value.len);
        return .{ .bridge = bridge, .id = id, .value = value };
    }

    fn deinit(self: Field) void {
        self.bridge.allocator.free(self.value);
    }

    fn selection(self: Field) Selection {
        return text_edit.selectionIn(self.bridge.dom, self.id, self.value);
    }

    fn select(self: Field, wanted: Selection) !void {
        try text_edit.selectFromScript(self.bridge.dom, self.id, self.value, wanted);
    }

    fn length(self: Field) u32 {
        return std.math.lossyCast(u32, text_units.utf16Length(self.value));
    }

    fn hasApi(self: Field) bool {
        return text_edit.hasSelectionApi(self.bridge.dom, self.id);
    }

    fn unsupported(self: Field, vm: *Vm, comptime verb: []const u8, name: []const u8) anyerror {
        const kind = if (InputType.of(self.bridge.dom, self.id)) |kind| @tagName(kind) else "";
        const message = try std.fmt.allocPrint(self.bridge.allocator, "Failed to " ++ verb ++ " on 'HTMLInputElement': The input element's type ('{s}') does not support selection.", .{ name, kind });
        defer self.bridge.allocator.free(message);
        return vm.throwJsError("InvalidStateError", message);
    }
};

fn toOffset(vm: *Vm, val: Value) !u32 {
    const number = try vm.toNumber(val);
    if (!std.math.isFinite(number)) return 0;
    return @intFromFloat(@mod(@trunc(number), 4294967296));
}

fn PartAccessor(comptime part: Part) type {
    return struct {
        const name = @tagName(part);

        fn get(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
            const vm = vmFromOpaque(vm_p);
            const bridge = bridgeFromCtx(ctx);
            const field = try Field.of(vm, bridge, this_val) orelse return .undefined;
            defer field.deinit();
            if (!field.hasApi()) return .null_val;
            const selection = field.selection();
            return switch (part) {
                .selectionStart => .{ .number = @floatFromInt(selection.start) },
                .selectionEnd => .{ .number = @floatFromInt(selection.end) },
                .selectionDirection => .{ .string = try bridge.internString(if (selection.backward) "backward" else "forward") },
            };
        }

        fn set(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
            const vm = vmFromOpaque(vm_p);
            const bridge = bridgeFromCtx(ctx);
            const val: Value = if (args.len > 0) args[0] else .undefined;
            // The conversion may run a script, so it comes before anything is looked up.
            const offset = if (part == .selectionDirection) 0 else try toOffset(vm, val);
            const backward = part == .selectionDirection and std.mem.eql(u8, (try vm.valueToString(val)).bytes, "backward");
            const field = try Field.of(vm, bridge, this_val) orelse {
                if (this_val == .object) try this_val.object.set(vm.heap.alloc(), name, val);
                return .undefined;
            };
            defer field.deinit();
            if (!field.hasApi()) return field.unsupported(vm, "set the '{s}' property", name);
            var selection = field.selection();
            selection.upstream = false;
            switch (part) {
                .selectionStart => {
                    selection.start = @min(offset, field.length());
                    selection.end = @max(selection.end, selection.start);
                },
                .selectionEnd => {
                    selection.end = @min(offset, field.length());
                    selection.start = @min(selection.start, selection.end);
                },
                .selectionDirection => selection.backward = backward,
            }
            try field.select(selection);
            return .undefined;
        }
    };
}

/// `scrollLeft` or `scrollTop` of a text field. On other elements it is a plain property so far.
fn ScrollAccessor(comptime name: []const u8, comptime axis: usize) type {
    return struct {
        fn fieldOf(bridge: *Bridge, this_val: Value) ?NodeId {
            const id = extractNodeId(this_val) orelse return null;
            return if (text_edit.isTextField(bridge.dom, id)) id else null;
        }

        fn scroll(bridge: *Bridge, id: NodeId, to: [2]?f32) !f64 {
            const f = bridge.host.scroll_field orelse return 0;
            const now = f(bridge.host.ctx, id, to) catch |err| return bridge.failDispatch(err);
            return @round(now[axis]);
        }

        fn get(_: *anyopaque, ctx: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
            const bridge = bridgeFromCtx(ctx);
            const id = fieldOf(bridge, this_val) orelse return .undefined;
            return .{ .number = try scroll(bridge, id, .{ null, null }) };
        }

        fn set(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
            const vm = vmFromOpaque(vm_p);
            const bridge = bridgeFromCtx(ctx);
            const val: Value = if (args.len > 0) args[0] else .undefined;
            const id = fieldOf(bridge, this_val) orelse {
                if (this_val == .object) try this_val.object.set(vm.heap.alloc(), name, val);
                return .undefined;
            };
            const number = try vm.toNumber(val);
            var to: [2]?f32 = .{ null, null };
            to[axis] = if (std.math.isFinite(number)) @floatCast(@round(std.math.clamp(number, 0, 1e9))) else 0;
            _ = try scroll(bridge, id, to);
            return .undefined;
        }
    };
}

fn jsSelect(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const bridge = bridgeFromCtx(ctx);
    {
        const field = try Field.of(vmFromOpaque(vm_p), bridge, this_val) orelse return .undefined;
        defer field.deinit();
        if (!text_edit.isTextField(bridge.dom, field.id)) return .undefined;
        try field.select(.{ .end = field.length() });
    }
    try bridge.focusFirst(&.{extractNodeId(this_val).?});
    return .undefined;
}

fn jsSetSelectionRange(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    if (args.len < 2) return missingArguments(vm, "setSelectionRange", 2, args.len);
    const start = try toOffset(vm, args[0]);
    const end = try toOffset(vm, args[1]);
    const backward = args.len > 2 and args[2] != .undefined and std.mem.eql(u8, (try vm.valueToString(args[2])).bytes, "backward");
    const field = try Field.of(vm, bridgeFromCtx(ctx), this_val) orelse return .undefined;
    defer field.deinit();
    if (!field.hasApi()) return field.unsupported(vm, "execute '{s}'", "setSelectionRange");
    const last = @min(end, field.length());
    try field.select(.{ .start = @min(start, last), .end = last, .backward = backward });
    return .undefined;
}

fn jsSetRangeText(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    if (args.len == 0) return missingArguments(vm, "setRangeText", 1, 0);
    if (args.len == 2) return vm.throwJsError("TypeError", "Failed to execute 'setRangeText': 3 arguments required, but only 2 present.");
    const inserted = (try vm.valueToString(args[0])).bytes;
    const range: ?[2]u32 = if (args.len > 2) .{ try toOffset(vm, args[1]), try toOffset(vm, args[2]) } else null;
    const Mode = enum { select, start, end, preserve };
    const mode: Mode = if (args.len > 3 and args[3] != .undefined)
        std.meta.stringToEnum(Mode, (try vm.valueToString(args[3])).bytes) orelse
            return vm.throwJsError("TypeError", "Failed to execute 'setRangeText': The provided value is not a valid enum value of type SelectionMode.")
    else
        .preserve;
    const bridge = bridgeFromCtx(ctx);
    const field = try Field.of(vm, bridge, this_val) orelse return .undefined;
    defer field.deinit();
    if (!field.hasApi()) return field.unsupported(vm, "execute '{s}'", "setRangeText");
    if (range) |r| if (r[0] > r[1]) {
        return vm.throwJsError("IndexSizeError", "Failed to execute 'setRangeText': The provided start value is larger than the provided end value.");
    };

    const before = field.selection();
    const len = field.length();
    const start = if (range) |r| @min(r[0], len) else before.start;
    const end = if (range) |r| @min(r[1], len) else before.end;
    const from = text_units.caretOffset(field.value, start);
    const to = text_units.caretOffset(field.value, end);
    const multiline = std.mem.eql(u8, bridge.dom.get(field.id).?.tag, "textarea");
    const joined = try std.mem.concat(bridge.allocator, u8, &.{ field.value[0..from], inserted, field.value[to..] });
    defer bridge.allocator.free(joined);
    const next = try dom_runtime_mod.forms.normalizeLineBreaks(bridge.allocator, joined, multiline);
    defer bridge.allocator.free(next);

    // As in HTML and Chrome, line breaks count as they were given, not as the field keeps them.
    const added = std.math.lossyCast(u32, text_units.utf16Length(inserted));
    const new_end = start +| added;
    const selection: Selection = switch (mode) {
        .select => .{ .start = start, .end = new_end },
        .start => .caret(start),
        .end => .caret(new_end),
        .preserve => .{
            .start = if (before.start > end) before.start - (end - start) +| added else if (before.start > start) start else before.start,
            .end = if (before.end > end) before.end - (end - start) +| added else if (before.end > start) new_end else before.end,
        },
    };
    _ = try dom_runtime_mod.forms.storeValue(bridge.dom, field.id, next);
    text_edit.forgetEdits(bridge.dom, field.id);
    try text_edit.selectFromScript(bridge.dom, field.id, next, selection);
    try bridge.refreshAllWrappers();
    return .undefined;
}

fn missingArguments(vm: *Vm, comptime name: []const u8, required: usize, given: usize) anyerror {
    var buf: [128]u8 = undefined;
    const message = std.fmt.bufPrint(&buf, "Failed to execute '" ++ name ++ "': {d} argument{s} required, but only {d} present.", .{ required, if (required == 1) "" else "s", given }) catch unreachable;
    return vm.throwJsError("TypeError", message);
}
