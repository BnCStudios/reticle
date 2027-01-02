const std = @import("std");
const common = @import("common.zig");
const copy_props = @import("../vm/copy_props.zig");
const install_fn = @import("install.zig");
const url = @import("../url.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Value = value.Value;
const Vm = vm_mod.Vm;
const insert_cost = common.insert_cost;
const vmFromOpaque = common.vmFromOpaque;

pub fn install(vm: *Vm) vm_mod.Error!void {
    // URLSearchParams
    try install_fn.method(vm, vm.realm.url_search_params_proto, "get", 1, uspGet);
    try install_fn.method(vm, vm.realm.url_search_params_proto, "getAll", 1, uspGetAll);
    try install_fn.method(vm, vm.realm.url_search_params_proto, "has", 1, uspHas);
    try install_fn.method(vm, vm.realm.url_search_params_proto, "set", 2, uspSet);
    try install_fn.method(vm, vm.realm.url_search_params_proto, "append", 2, uspAppend);
    try install_fn.method(vm, vm.realm.url_search_params_proto, "delete", 1, uspDelete);
    try install_fn.method(vm, vm.realm.url_search_params_proto, "sort", 1, uspSort);
    try install_fn.method(vm, vm.realm.url_search_params_proto, "keys", 0, uspKeys);
    try install_fn.method(vm, vm.realm.url_search_params_proto, "values", 0, uspValues);
    try install_fn.method(vm, vm.realm.url_search_params_proto, "entries", 0, uspEntries);
    try install_fn.method(vm, vm.realm.url_search_params_proto, "forEach", 1, uspForEach);
    try install_fn.method(vm, vm.realm.url_search_params_proto, "toString", 0, uspToString);
    _ = try install_fn.constructor(vm, "URLSearchParams", 0, uspCtor, vm.realm.url_search_params_proto);

    // URL
    try install_fn.method(vm, vm.realm.url_proto, "toString", 0, urlToString);
    try install_fn.method(vm, vm.realm.url_proto, "toJSON", 0, urlToString);
    const ctor = try install_fn.constructor(vm, "URL", 1, urlCtor, vm.realm.url_proto);
    const statics = try install_fn.statics(vm, ctor);
    try install_fn.method(vm, statics, "parse", 1, urlParse);
    try install_fn.method(vm, statics, "canParse", 1, urlCanParse);
}

fn appendParamChecked(vm: *Vm, p: *value.JsUrlSearchParams, key: []const u8, val: []const u8) vm_mod.Error!void {
    if (p.entries.items.len >= url.MAX_PARAMS) {
        return vm.throwJsError("RangeError", "URLSearchParams parameter limit exceeded");
    }
    try vm.chargeElements(insert_cost);
    try vm.chargeScan(key.len +| val.len);
    try p.entries.append(vm.heap.alloc(), .{
        .key = try vm.heap.alloc().dupe(u8, key),
        .val = try vm.heap.alloc().dupe(u8, val),
    });
}

fn uspCtor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const p = try vm.heap.newUrlSearchParams();
    if (args.len == 0 or args[0] == .undefined) return .{ .url_search_params = p };

    switch (args[0]) {
        .url_search_params => |src| {
            for (src.entries.items) |e| {
                try appendParamChecked(vm, p, e.key, e.val);
            }
        },
        .array => |arr| {
            // Converting an entry can call script that changes the arrays.
            var i: usize = 0;
            while (arr.at(i)) |pair| : (i += 1) {
                if (pair != .array or pair.array.items.items.len != 2) {
                    return vm.throwJsError("TypeError", "URLSearchParams sequence entry must be a [key, value] pair");
                }
                const k_val, const v_val = pair.array.items.items[0..2].*;
                const k = (try vm.toUsvString(k_val)).bytes;
                const v = (try vm.toUsvString(v_val)).bytes;
                try appendParamChecked(vm, p, k, v);
            }
        },
        .object => |obj| {
            var props = try copy_props.OwnProps.init(vm, obj);
            defer props.deinit();
            // Keys that differ only in halves of pairs become the same one, whose last
            // value counts.
            var repaired: std.StringHashMapUnmanaged(usize) = .empty;
            defer repaired.deinit(vm.backing);
            while (try props.next()) |prop| {
                if (prop.sym != null) break;
                try vm.chargeScan(prop.key.len);
                const k = if (value.string.nextHalf(prop.key, 0) == null) prop.key else (try vm.wellFormed(try vm.heap.newString(prop.key))).bytes;
                const v = (try vm.toUsvString(prop.val)).bytes;
                if (std.mem.indexOf(u8, k, "\u{FFFD}") != null) {
                    if (repaired.get(k)) |i| {
                        try vm.chargeScan(v.len);
                        p.entries.items[i].val = try vm.heap.alloc().dupe(u8, v);
                        continue;
                    }
                    try appendParamChecked(vm, p, k, v);
                    const i = p.entries.items.len - 1;
                    try repaired.put(vm.backing, p.entries.items[i].key, i);
                    continue;
                }
                try appendParamChecked(vm, p, k, v);
            }
        },
        else => {
            const raw = (try vm.toUsvString(args[0])).bytes;
            try vm.chargeElements(@min(raw.len, url.MAX_QUERY_BYTES));
            const parsed = url.parseQuery(vm.backing, raw) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => return vm.throwJsError("RangeError", "Invalid or oversized URLSearchParams input"),
            };
            defer url.freeParams(vm.backing, parsed);
            for (parsed) |entry| {
                try appendParamChecked(vm, p, entry.key, entry.val);
            }
        },
    }
    return .{ .url_search_params = p };
}

fn requireUsp(vm: *Vm, this_val: Value) vm_mod.Error!*value.JsUrlSearchParams {
    if (this_val != .url_search_params) return vm.throwJsError("TypeError", "Expected URLSearchParams receiver");
    return this_val.url_search_params;
}

fn uspGet(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const p = try requireUsp(vm, this_val);
    if (args.len == 0) return .null_val;
    const key = (try vm.toUsvString(args[0])).bytes;
    try vm.chargeSearch(p.entries.items.len, key.len);
    for (p.entries.items) |e| {
        if (std.mem.eql(u8, e.key, key)) {
            return .{ .string = try vm.heap.newString(e.val) };
        }
    }
    return .null_val;
}

fn uspGetAll(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const p = try requireUsp(vm, this_val);
    const out = try vm.heap.newArray();
    if (args.len == 0) return .{ .array = out };
    const key = (try vm.toUsvString(args[0])).bytes;
    try vm.chargeSearch(p.entries.items.len, key.len);
    for (p.entries.items) |e| {
        if (std.mem.eql(u8, e.key, key)) {
            try out.items.append(vm.heap.alloc(), .{ .string = try vm.heap.newString(e.val) });
        }
    }
    return .{ .array = out };
}

fn uspHas(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const p = try requireUsp(vm, this_val);
    if (args.len == 0) return .{ .bool_val = false };
    const key = (try vm.toUsvString(args[0])).bytes;
    const has_val_filter = args.len >= 2 and args[1] != .undefined;
    const val_filter = if (has_val_filter) (try vm.toUsvString(args[1])).bytes else "";
    try vm.chargeSearch(p.entries.items.len, key.len + val_filter.len);
    for (p.entries.items) |e| {
        if (std.mem.eql(u8, e.key, key)) {
            if (!has_val_filter or std.mem.eql(u8, e.val, val_filter)) {
                return .{ .bool_val = true };
            }
        }
    }
    return .{ .bool_val = false };
}

fn uspAppend(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const p = try requireUsp(vm, this_val);
    if (args.len < 2) return vm.throwJsError("TypeError", "URLSearchParams.prototype.append requires 2 arguments");
    const k = (try vm.toUsvString(args[0])).bytes;
    const v = (try vm.toUsvString(args[1])).bytes;
    try appendParamChecked(vm, p, k, v);
    p.changed = true;
    return .undefined;
}

fn uspSet(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const p = try requireUsp(vm, this_val);
    if (args.len < 2) return vm.throwJsError("TypeError", "URLSearchParams.prototype.set requires 2 arguments");
    const k = (try vm.toUsvString(args[0])).bytes;
    const v = (try vm.toUsvString(args[1])).bytes;
    try vm.chargeSearch(p.entries.items.len, k.len);
    try vm.chargeScan(v.len);
    const owned_v = try vm.heap.alloc().dupe(u8, v);

    var found = false;
    var i: usize = 0;
    while (i < p.entries.items.len) {
        if (std.mem.eql(u8, p.entries.items[i].key, k)) {
            if (!found) {
                p.entries.items[i].val = owned_v;
                found = true;
                i += 1;
            } else {
                _ = p.entries.orderedRemove(i);
            }
        } else {
            i += 1;
        }
    }
    if (!found) {
        try appendParamChecked(vm, p, k, v);
    }
    p.changed = true;
    return .undefined;
}

fn uspDelete(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const p = try requireUsp(vm, this_val);
    if (args.len == 0) return .undefined;
    const k = (try vm.toUsvString(args[0])).bytes;
    const has_val_filter = args.len >= 2 and args[1] != .undefined;
    const val_filter = if (has_val_filter) (try vm.toUsvString(args[1])).bytes else "";
    try vm.chargeSearch(p.entries.items.len, k.len + val_filter.len);
    var i: usize = 0;
    while (i < p.entries.items.len) {
        if (std.mem.eql(u8, p.entries.items[i].key, k) and
            (!has_val_filter or std.mem.eql(u8, p.entries.items[i].val, val_filter)))
        {
            _ = p.entries.orderedRemove(i);
        } else {
            i += 1;
        }
    }
    p.changed = true;
    return .undefined;
}

fn uspSort(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const p = try requireUsp(vm, this_val);
    const Entry = value.SearchParamEntry;
    // Sort a copy: a budget that runs out on the way leaves the entries as they were.
    const sorted = try vm.backing.dupe(Entry, p.entries.items);
    defer vm.backing.free(sorted);
    const scratch = try vm.backing.alloc(Entry, sorted.len);
    defer vm.backing.free(scratch);
    try common.mergeSort(Entry, sorted, scratch, struct {
        vm: *Vm,

        pub fn outOfOrder(self: @This(), a: Entry, b: Entry) vm_mod.Error!bool {
            try self.vm.chargeElements(4);
            return try self.vm.orderText(a.key, b.key) == .gt;
        }
    }{ .vm = vm });
    @memcpy(p.entries.items, sorted);
    p.changed = true;
    return .undefined;
}

fn uspKeys(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const p = try requireUsp(vm, this_val);
    const out = try vm.heap.newArray();
    for (p.entries.items) |e| {
        try out.items.append(vm.heap.alloc(), .{ .string = try vm.heap.newString(e.key) });
    }
    return .{ .array = out };
}

fn uspValues(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const p = try requireUsp(vm, this_val);
    const out = try vm.heap.newArray();
    for (p.entries.items) |e| {
        try out.items.append(vm.heap.alloc(), .{ .string = try vm.heap.newString(e.val) });
    }
    return .{ .array = out };
}

fn uspEntries(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const p = try requireUsp(vm, this_val);
    const out = try vm.heap.newArray();
    for (p.entries.items) |e| {
        const pair = try vm.heap.newArray();
        try pair.items.append(vm.heap.alloc(), .{ .string = try vm.heap.newString(e.key) });
        try pair.items.append(vm.heap.alloc(), .{ .string = try vm.heap.newString(e.val) });
        try out.items.append(vm.heap.alloc(), .{ .array = pair });
    }
    return .{ .array = out };
}

fn uspForEach(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const p = try requireUsp(vm, this_val);
    if (args.len == 0) return vm.throwJsError("TypeError", "URLSearchParams.prototype.forEach requires a callback");
    var i: usize = 0;
    while (i < p.entries.items.len) : (i += 1) {
        const e = p.entries.items[i];
        _ = try vm.callHolding(.{}, args[0], .undefined, &.{
            .{ .string = try vm.heap.newString(e.val) },
            .{ .string = try vm.heap.newString(e.key) },
            this_val,
        });
    }
    return .undefined;
}

fn uspToString(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const p = try requireUsp(vm, this_val);
    const formatted = try p.formatAlloc(vm.backing);
    defer vm.backing.free(formatted);
    return .{ .string = try vm.heap.newString(formatted) };
}

fn chargeUrl(vm: *Vm, text: []const u8) vm_mod.Error!void {
    // record.parse rejects oversized input before reading any of its bytes.
    if (text.len <= url.record.max_bytes) try vm.chargeElements(text.len);
}

fn urlCtor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    return parseArgs(vmFromOpaque(vm_ptr), args, .construct);
}

fn urlParse(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    return parseArgs(vmFromOpaque(vm_ptr), args, .parse);
}

fn urlCanParse(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    return parseArgs(vmFromOpaque(vm_ptr), args, .can_parse);
}

const Operation = enum {
    construct,
    parse,
    can_parse,

    fn invalid(self: Operation, vm: *Vm) vm_mod.Error!Value {
        return switch (self) {
            .construct => vm.throwJsError("TypeError", "Invalid URL"),
            .parse => .null_val,
            .can_parse => .{ .bool_val = false },
        };
    }
};

fn parseArgs(vm: *Vm, args: []const Value, op: Operation) vm_mod.Error!Value {
    if (args.len == 0) return vm.throwJsError("TypeError", "URL requires at least 1 argument");
    const input = (try vm.toUsvString(args[0])).bytes;

    var scratch = std.heap.ArenaAllocator.init(vm.backing);
    defer scratch.deinit();
    var base_parsed: ?url.record.Record = null;

    if (args.len >= 2 and args[1] != .undefined) {
        const base_str = (try vm.toUsvString(args[1])).bytes;
        try chargeUrl(vm, base_str);
        base_parsed = url.record.parse(scratch.allocator(), base_str, null) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return op.invalid(vm),
        };
    }

    try chargeUrl(vm, input);
    const parsed = url.record.parse(scratch.allocator(), input, if (base_parsed) |*bp| bp else null) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return op.invalid(vm),
    };

    if (op == .can_parse) {
        if (parsed.query) |query| {
            try vm.chargeElements(query.len);
            if (query.len > url.MAX_QUERY_BYTES) return op.invalid(vm);
            var pairs = std.mem.tokenizeScalar(u8, query, '&');
            var count: usize = 0;
            while (pairs.next() != null) {
                count += 1;
                if (count > url.MAX_PARAMS) return op.invalid(vm);
            }
        }
        return .{ .bool_val = true };
    }
    const params = try vm.heap.newUrlSearchParams();
    if (parsed.query) |query| {
        try vm.chargeElements(query.len);
        const qp = url.parseQueryBody(vm.backing, query) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return if (op == .parse) op.invalid(vm) else vm.throwJsError("RangeError", "URL query exceeds budget"),
        };
        defer url.freeParams(vm.backing, qp);
        for (qp) |entry| {
            try appendParamChecked(vm, params, entry.key, entry.val);
        }
    }

    const u = try vm.heap.newUrl(parsed, params);
    return .{ .url = u };
}

fn urlToString(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .url) return vm.throwJsError("TypeError", "Expected URL receiver");
    const href = try this_val.url.formatHrefAlloc(vm.backing);
    defer vm.backing.free(href);
    try vm.chargeElements(href.len);
    return .{ .string = try vm.heap.newString(href) };
}
