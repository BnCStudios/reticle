const std = @import("std");
const js_mod = @import("js");
const forms_mod = @import("../forms.zig");
const bridge_mod = @import("../bridge/host_fn.zig");
const guard = @import("../guard.zig");
const host_mod = @import("host.zig");
const Bridge = @import("../bridge.zig").Bridge;
const dom_exception = @import("../bridge/dom_exception.zig");
const form_api = @import("../bridge/form_api.zig");
const form_entries = @import("../bridge/form_entries.zig");
const shared_mod = @import("../bridge/shared.zig");

const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;
const FetchHost = host_mod.FetchHost;
const addMethod = host_mod.addMethod;
const hostFromCtx = host_mod.hostFromCtx;
const setCtorProto = host_mod.setCtorProto;
const vmFromOpaque = host_mod.vmFromOpaque;

/// As many as a form can have.
pub const max_form_data_entries = forms_mod.max_form_entries;

pub fn install(host: *FetchHost) !void {
    const vm = &host.js.inner;
    const fd_proto = try vm.heap.newObject(vm.realm.object_proto);
    try addMethod(vm, fd_proto, "append", host, jsFormDataAppend);
    try addMethod(vm, fd_proto, "set", host, jsFormDataSet);
    try addMethod(vm, fd_proto, "get", host, jsFormDataGet);
    try addMethod(vm, fd_proto, "getAll", host, jsFormDataGetAll);
    try addMethod(vm, fd_proto, "has", host, jsFormDataHas);
    try addMethod(vm, fd_proto, "delete", host, jsFormDataDelete);
    try addMethod(vm, fd_proto, "forEach", host, jsFormDataForEach);
    try addMethod(vm, fd_proto, "entries", host, jsFormDataEntries);
    _ = try fd_proto.defineSymbolProperty(vm.heap.alloc(), vm.sym_iterator, .hidden(fd_proto.getOwn("entries").?));
    try addMethod(vm, fd_proto, "keys", host, jsFormDataKeys);
    try addMethod(vm, fd_proto, "values", host, jsFormDataValues);
    host.form_data_proto = fd_proto;

    const fd_ctor = try vm.heap.newNativeFn("FormData", guard.guarded(FetchHost, jsFormDataCtor), host);
    try setCtorProto(vm, fd_ctor, fd_proto);
    try vm.setGlobal("FormData", .{ .native_fn = fd_ctor });
}

/// Pairs of a name and a value. Script never gets these arrays.
const Slot = js_mod.Slot(struct { entries: *js_mod.value.JsArray }, "FormData");

pub fn getFormDataArray(val: Value) ?*js_mod.value.JsArray {
    return if (Slot.of(val)) |state| state.entries else null;
}

fn receiver(vm: *Vm, this_val: Value) !*js_mod.value.JsArray {
    return getFormDataArray(this_val) orelse vm.throwJsError("TypeError", "Illegal invocation");
}

fn jsFormDataCtor(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    if (args.len == 0 or args[0] == .undefined) return make(host, &.{});
    const own: *Bridge = @ptrCast(@alignCast(host.end_ctx.?));
    const form = form: {
        const id = bridge_mod.extractNodeId(args[0]) orelse break :form null;
        const n = host.dom.get(id) orelse break :form null;
        break :form if (std.mem.eql(u8, n.tag, "form")) id else null;
    } orelse return vm.throwJsError("TypeError", "Failed to construct 'FormData': parameter 1 is not of type 'HTMLFormElement'.");
    const window = shared_mod.at(own, form);
    const submitter = try form_api.submitterOf(own, form, if (args.len > 1) args[1] else .undefined);
    const entries = form_entries.construct(window, form, submitter, "UTF-8") catch |err| return own.failDispatch(err);
    const found = entries orelse return dom_exception.throw(own, "InvalidStateError", "Failed to construct 'FormData': The form is constructing entry list.");
    defer forms_mod.freeEntries(window.allocator, found);
    return make(host, found);
}

/// A new `FormData` with these entries.
pub fn make(host: *FetchHost, entries: []const forms_mod.FormFieldEntry) !Value {
    const vm = &host.js.inner;
    const ha = vm.heap.alloc();
    const arr = try vm.heap.newArray();
    const obj = try Slot.create(vm, host.form_data_proto.?, .{ .entries = arr });
    for (entries[0..@min(entries.len, max_form_data_entries)]) |e| {
        const pair = try vm.heap.newArray();
        try pair.items.append(ha, .{ .string = try vm.toUsvString(.{ .string = try vm.heap.newString(e.name) }) });
        try pair.items.append(ha, .{ .string = try vm.toUsvString(.{ .string = try vm.heap.newString(e.value) }) });
        // There are no `File` objects yet, so script sees an empty text where no file was chosen.
        if (e.is_file) try pair.items.append(ha, .{ .bool_val = true });
        try arr.items.append(ha, .{ .array = pair });
    }
    return obj;
}

/// The entries of a `FormData`, which the caller frees.
pub fn entriesOf(allocator: std.mem.Allocator, fd_val: Value) ![]forms_mod.FormFieldEntry {
    const arr = getFormDataArray(fd_val).?;
    var entries: std.ArrayList(forms_mod.FormFieldEntry) = .empty;
    errdefer {
        for (entries.items) |*e| e.deinit(allocator);
        entries.deinit(allocator);
    }
    for (arr.items.items) |item| {
        const pair = item.array.items.items;
        const name = try allocator.dupe(u8, pair[0].string.bytes);
        errdefer allocator.free(name);
        const value = try allocator.dupe(u8, pair[1].string.bytes);
        errdefer allocator.free(value);
        try entries.append(allocator, .{ .name = name, .value = value, .is_file = pair.len > 2 });
    }
    return entries.toOwnedSlice(allocator);
}

fn jsFormDataAppend(vm_p: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const ha = vm.heap.alloc();
    const arr = try receiver(vm, this_val);
    if (args.len < 2 or arr.items.items.len >= max_form_data_entries) return .undefined;
    const ks = try vm.toUsvString(args[0]);
    const vs = try vm.toUsvString(args[1]);
    const pair = try vm.heap.newArray();
    try pair.items.append(ha, .{ .string = ks });
    try pair.items.append(ha, .{ .string = vs });
    try arr.items.append(ha, .{ .array = pair });
    return .undefined;
}

fn jsFormDataSet(vm_p: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const ha = vm.heap.alloc();
    const arr = try receiver(vm, this_val);
    if (args.len < 2) return .undefined;
    const ks = try vm.toUsvString(args[0]);
    const vs = try vm.toUsvString(args[1]);

    var replaced = false;
    var write_idx: usize = 0;
    for (arr.items.items) |item| {
        if (item == .array and item.array.items.items.len >= 2 and item.array.items.items[0] == .string and
            std.mem.eql(u8, item.array.items.items[0].string.bytes, ks.bytes))
        {
            if (!replaced) {
                item.array.items.items.len = 2;
                item.array.items.items[1] = .{ .string = vs };
                arr.items.items[write_idx] = item;
                write_idx += 1;
                replaced = true;
            }
        } else {
            arr.items.items[write_idx] = item;
            write_idx += 1;
        }
    }
    arr.items.items.len = write_idx;
    if (!replaced and arr.items.items.len < max_form_data_entries) {
        const pair = try vm.heap.newArray();
        try pair.items.append(ha, .{ .string = ks });
        try pair.items.append(ha, .{ .string = vs });
        try arr.items.append(ha, .{ .array = pair });
    }
    return .undefined;
}

fn jsFormDataGet(vm_p: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const arr = try receiver(vm, this_val);
    if (args.len == 0) return .null_val;
    const ks = try vm.toUsvString(args[0]);
    for (arr.items.items) |item| {
        if (item == .array and item.array.items.items.len >= 2 and item.array.items.items[0] == .string and
            std.mem.eql(u8, item.array.items.items[0].string.bytes, ks.bytes))
        {
            return item.array.items.items[1];
        }
    }
    return .null_val;
}

fn jsFormDataGetAll(vm_p: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const ha = vm.heap.alloc();
    const out = try vm.heap.newArray();
    const arr = try receiver(vm, this_val);
    if (args.len == 0) return .{ .array = out };
    const ks = try vm.toUsvString(args[0]);
    for (arr.items.items) |item| {
        if (item == .array and item.array.items.items.len >= 2 and item.array.items.items[0] == .string and
            std.mem.eql(u8, item.array.items.items[0].string.bytes, ks.bytes))
        {
            try out.items.append(ha, item.array.items.items[1]);
        }
    }
    return .{ .array = out };
}

fn jsFormDataHas(vm_p: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const arr = try receiver(vm, this_val);
    if (args.len == 0) return .{ .bool_val = false };
    const ks = try vm.toUsvString(args[0]);
    for (arr.items.items) |item| {
        if (item == .array and item.array.items.items.len >= 2 and item.array.items.items[0] == .string and
            std.mem.eql(u8, item.array.items.items[0].string.bytes, ks.bytes))
        {
            return .{ .bool_val = true };
        }
    }
    return .{ .bool_val = false };
}

fn jsFormDataDelete(vm_p: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const arr = try receiver(vm, this_val);
    if (args.len == 0) return .undefined;
    const ks = try vm.toUsvString(args[0]);
    var write_idx: usize = 0;
    for (arr.items.items) |item| {
        if (item == .array and item.array.items.items.len >= 2 and item.array.items.items[0] == .string and
            std.mem.eql(u8, item.array.items.items[0].string.bytes, ks.bytes))
        {
            continue;
        }
        arr.items.items[write_idx] = item;
        write_idx += 1;
    }
    arr.items.items.len = write_idx;
    return .undefined;
}

fn jsFormDataForEach(vm_p: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const arr = try receiver(vm, this_val);
    if (args.len == 0) return .undefined;
    const cb = args[0];
    if (cb != .function and cb != .native_fn) return .undefined;
    // The callback may change the form data, and then sees what it adds.
    var i: usize = 0;
    while (i < arr.items.items.len) : (i += 1) {
        const item = arr.items.items[i];
        if (item == .array and item.array.items.items.len >= 2) {
            _ = try vm.callValue(cb, this_val, &.{ item.array.items.items[1], item.array.items.items[0], this_val });
        }
    }
    return .undefined;
}

fn jsFormDataEntries(vm_p: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const ha = vm.heap.alloc();
    const out = try vm.heap.newArray();
    const arr = try receiver(vm, this_val);
    for (arr.items.items) |item| {
        if (item == .array and item.array.items.items.len >= 2) {
            const pair = try vm.heap.newArray();
            try pair.items.append(ha, item.array.items.items[0]);
            try pair.items.append(ha, item.array.items.items[1]);
            try out.items.append(ha, .{ .array = pair });
        }
    }
    return try vm.makeArrayIterator(out);
}

fn jsFormDataKeys(vm_p: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const ha = vm.heap.alloc();
    const out = try vm.heap.newArray();
    const arr = try receiver(vm, this_val);
    for (arr.items.items) |item| {
        if (item == .array and item.array.items.items.len >= 2) {
            try out.items.append(ha, item.array.items.items[0]);
        }
    }
    return try vm.makeArrayIterator(out);
}

fn jsFormDataValues(vm_p: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const ha = vm.heap.alloc();
    const out = try vm.heap.newArray();
    const arr = try receiver(vm, this_val);
    for (arr.items.items) |item| {
        if (item == .array and item.array.items.items.len >= 2) {
            try out.items.append(ha, item.array.items.items[1]);
        }
    }
    return try vm.makeArrayIterator(out);
}

pub fn serializeFormDataValueAlloc(allocator: std.mem.Allocator, fd_val: Value) !?[]u8 {
    if (getFormDataArray(fd_val) == null) return null;
    const entries = try entriesOf(allocator, fd_val);
    defer forms_mod.freeEntries(allocator, entries);
    return try forms_mod.encodeMultipartAlloc(allocator, entries);
}
