const std = @import("std");
const arrays = @import("../builtins/arrays.zig");
const classes = @import("classes.zig");
const objects = @import("objects.zig");
const typed_arrays = @import("../builtins/typed_arrays.zig");
const url = @import("../url.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Error = vm_mod.Error;
const Value = value.Value;
const Vm = vm_mod.Vm;

/// `arr[i]`, also if that is missing or an accessor.
pub fn elementAt(self: *Vm, arr: *value.JsArray, i: usize) Error!Value {
    if (arr.at(i)) |item| return item;
    if (try self.isBareHole(arr, i)) return .undefined;
    return try self.getProperty(.{ .array = arr }, .{ .number = @floatFromInt(i) });
}

/// Whether element `i` is missing and no prototype has one either.
pub fn isBareHole(self: *Vm, arr: *value.JsArray, i: usize) Error!bool {
    if (i < arr.items.items.len and !arr.isHole(i)) return false;
    const proto = objects.protoOf(self, .{ .array = arr }) orelse return true;
    const found = proto.findIndex(i);
    self.noteElements(found.searched);
    try self.chargeSearch(found.compared, 0);
    return !found.exists;
}

fn readProp(self: *Vm, prop: anytype, receiver: Value) Error!Value {
    if (prop.getter) |getter| return try self.callValue(getter, receiver, &.{});
    return prop.val;
}

pub fn getSymbolProperty(self: *Vm, obj: Value, sym: *value.JsSymbol) Error!Value {
    return try getSymbolWithReceiver(self, obj, sym, obj);
}

fn getSymbolWithReceiver(self: *Vm, obj: Value, sym: *value.JsSymbol, receiver: Value) Error!Value {
    if (obj.isNullish()) return self.throwJsError("TypeError", "Cannot read properties of null or undefined");
    if (sym.is_private) return try classes.privateGet(self, obj, sym);
    if (obj == .proxy) return try self.proxyGet(obj.proxy, .{ .symbol = sym }, receiver);
    if (objects.props(obj)) |pr| {
        if (try self.findOwnSymbol(pr, sym)) |p| return try readProp(self, p, receiver);
    }
    if (objects.protoOf(self, obj)) |proto| {
        if (try self.findSymbol(proto, sym)) |p| return try readProp(self, p, receiver);
    }
    return .undefined;
}

pub fn getProperty(self: *Vm, obj: Value, key_val: Value) Error!Value {
    return try self.getPropertyWithReceiver(obj, key_val, obj);
}

/// `getProperty` for a name that the engine knows.
pub fn getNamed(self: *Vm, obj: Value, name: []const u8) Error!Value {
    // The trap of a proxy can keep the key.
    if (obj.isNullish() or obj == .proxy) return try self.getProperty(obj, .{ .string = try self.heap.newString(name) });
    return try getText(self, obj, name, obj);
}

/// Room for the text of an index.
pub const KeyBuffer = [20]u8;

/// The text of a property key that is not a symbol. That of an index is written
/// to `buf`, as a string object for each would soon use up the heap. Converting
/// other values can run script.
pub fn keyText(self: *Vm, val: Value, buf: *KeyBuffer) Error![]const u8 {
    if (val == .number and val.number >= 0 and val.number < 9007199254740992 and @trunc(val.number) == val.number) {
        return std.fmt.bufPrint(buf, "{d}", .{@as(u64, @intFromFloat(val.number))}) catch unreachable;
    }
    return (try self.valueToString(val)).bytes;
}

/// The index that an element is read or written with, if `val` is one.
pub fn elementIndex(val: Value) ?usize {
    if (val != .number) return null;
    const n = val.number;
    return if (n >= 0 and n < std.math.maxInt(u32) and @trunc(n) == n) @intFromFloat(n) else null;
}

pub fn getPropertyWithReceiver(self: *Vm, obj: Value, key_val: Value, receiver: Value) Error!Value {
    if (obj.isNullish()) return self.throwJsError("TypeError", "Cannot read properties of null or undefined");
    if (key_val == .symbol) return try getSymbolWithReceiver(self, obj, key_val.symbol, receiver);
    if (obj == .proxy) return try self.proxyGet(obj.proxy, key_val, receiver);
    if (elementIndex(key_val)) |i| switch (obj) {
        .array => |a| if (a.at(i)) |item| return item,
        .string => |s| if (i < s.len) return try self.unitString(s, i),
        .typed_array => |ta| return try typed_arrays.get(self, ta, i),
        else => {},
    };
    var buf: KeyBuffer = undefined;
    return try getText(self, obj, try self.keyText(key_val, &buf), receiver);
}

/// The property `key` of anything but a proxy.
fn getText(self: *Vm, obj: Value, key: []const u8, receiver: Value) Error!Value {
    switch (obj) {
        .object => |o| {
            const p = try self.find(o, key) orelse return .undefined;
            return try readProp(self, p, receiver);
        },
        .array, .string, .regexp => {
            if (try objects.ownProperty(self, obj, key)) |p| return try readProp(self, p, receiver);
        },
        .typed_array => |ta| if (try objects.elementKey(self, key)) |i| return try typed_arrays.get(self, ta, i),
        .function => |f| {
            if (!f.fields_in_props and (f.props == null or try self.findOwn(f.props.?, key) == null)) {
                if (std.mem.eql(u8, key, "name")) return .{ .string = try self.heap.newString(f.name) };
                if (std.mem.eql(u8, key, "length")) return .{ .number = @floatFromInt(f.param_count) };
            }
            if (std.mem.eql(u8, key, "prototype")) {
                if (f.prototype) |proto| return proto.asValue();
            }
        },
        .native_fn => |nf| if (!nf.fields_in_props and (nf.props == null or try self.findOwn(nf.props.?, key) == null)) {
            if (std.mem.eql(u8, key, "name")) return .{ .string = try self.heap.newString(nf.name) };
            if (std.mem.eql(u8, key, "length")) return .{ .number = @floatFromInt(nf.length) };
        },
        .err => |e| if (e.props == null) {
            if (std.mem.eql(u8, key, "name") and self.isUnlistedErrorName(e.name)) return .{ .string = try self.heap.newString(e.name) };
            if (std.mem.eql(u8, key, "message")) return .{ .string = try self.heap.newString(e.message) };
            if (std.mem.eql(u8, key, "cause")) if (e.cause) |cause| return cause;
            if (std.mem.eql(u8, key, "errors")) if (e.errors) |errors| return .{ .array = errors };
        },
        else => {},
    }
    if (try objects.slotValue(self, obj, key)) |v| return v;
    if (objects.props(obj)) |pr| {
        if (try self.findOwn(pr, key)) |p| return try readProp(self, p, receiver);
    }
    if (objects.protoOf(self, obj)) |proto| {
        if (try self.find(proto, key)) |p| return try readProp(self, p, receiver);
    }
    return .undefined;
}

fn setSymbolPropertyChecked(self: *Vm, obj: Value, sym: *value.JsSymbol, val: Value, receiver: Value) Error!bool {
    if (obj.isNullish()) return self.throwJsError("TypeError", "Cannot set properties of null or undefined");
    if (obj == .proxy) return try self.proxySet(obj.proxy, .{ .symbol = sym }, val, receiver);
    const own = if (objects.props(obj)) |pr| try self.findOwnSymbol(pr, sym) else null;
    const found = own orelse if (objects.protoOf(self, obj)) |proto| try self.findSymbol(proto, sym) else null;
    if (found) |p| {
        if (p.setter) |setter| {
            _ = try self.callValue(setter, receiver, &.{val});
            return true;
        }
        if (p.getter != null or !p.writable) return false;
    }
    if (obj == .array and obj.array.frozen) return false;
    const pr = try objects.ensureProps(self, obj) orelse return false;
    try self.chargeSearch(pr.symbol_props.items.len, 0);
    return try pr.setSymbolChecked(self.heap.alloc(), sym, val);
}

fn setSymbolProperty(self: *Vm, obj: Value, sym: *value.JsSymbol, val: Value) Error!void {
    _ = try setSymbolPropertyChecked(self, obj, sym, val, obj);
}

pub fn setProperty(self: *Vm, obj: Value, key_val: Value, val: Value) Error!void {
    _ = try self.setPropertyChecked(obj, key_val, val, obj);
}

pub fn setPropertyChecked(self: *Vm, obj: Value, key_val: Value, val: Value, receiver: Value) Error!bool {
    if (key_val == .symbol and key_val.symbol.is_private) {
        if (obj.isNullish()) return self.throwJsError("TypeError", "Cannot set properties of null or undefined");
        try classes.privateSet(self, obj, key_val.symbol, val);
        return true;
    }
    if (obj == .proxy) {
        return try self.proxySet(obj.proxy, key_val, val, receiver);
    }
    if (obj.isNullish()) return self.throwJsError("TypeError", "Cannot set properties of null or undefined");
    if (key_val == .symbol) return try setSymbolPropertyChecked(self, obj, key_val.symbol, val, receiver);
    var buf: KeyBuffer = undefined;
    const key = try self.keyText(key_val, &buf);

    switch (obj) {
        .object => |o| {
            var compared: usize = 0;
            const replaced = o.replaceOwn(key, val, &compared);
            try self.chargeSearch(compared, key.len);
            if (replaced) return true;
        },
        .array => |arr| {
            if (arr.frozen) return false;
            if (std.mem.eql(u8, key, "length")) {
                if (arr.length_fixed) return false;
                const len = try arrays.toLength(self, val);
                if (arr.length_fixed or arr.frozen) return false;
                return try arrays.setLengthTo(self, arr, len);
            }
            if (objects.arrayIndex(key)) |idx| {
                if (arr.specialAt(idx)) |p| {
                    if (p.isAccessor()) {
                        const setter = p.setter orelse return false;
                        _ = try self.callValue(setter, receiver, &.{val});
                        return true;
                    }
                    if (!p.writable) return false;
                    p.val = val;
                    arr.items.items[idx] = val;
                    return true;
                }
                if (idx >= self.limits.heap.max_heap_objects) return error.HeapLimitExceeded;
                const len = arr.items.items.len;
                if (idx >= len or arr.isHole(idx)) {
                    var compared: usize = 0;
                    const inherited = if (objects.protoOf(self, obj)) |proto| proto.getIndexProp(key, &compared) else null;
                    try self.chargeSearch(compared, key.len);
                    if (inherited) |p| {
                        if (p.isAccessor()) {
                            const setter = p.setter orelse return false;
                            _ = try self.callValue(setter, receiver, &.{val});
                            return true;
                        }
                        if (!p.writable) return false;
                    }
                    if (!arr.extensible or arr.sealed or (idx >= len and arr.length_fixed)) return false;
                }
                if (idx == len) {
                    try arr.items.append(self.heap.alloc(), val);
                    return true;
                }
                if (idx > len) try arr.grow(self.heap.alloc(), idx + 1);
                arr.put(idx, val);
                return true;
            }
            if (!arr.extensible or arr.sealed) {
                if (arr.props == null or try self.findOwn(arr.props.?, key) == null) return false;
            }
        },
        .regexp => |r| {
            if (std.mem.eql(u8, key, "lastIndex")) {
                if (val == .string) try self.chargeText(val.string.bytes.len);
                const n = val.toNumber();
                if (std.math.isNan(n) or n < 0) {
                    r.last_index = 0;
                } else {
                    r.last_index = value.saturatingInt(usize, n);
                }
                return true;
            }
        },
        .url => |u| {
            const s = (try self.valueToString(val)).bytes;
            try self.chargeElements(s.len);
            if (std.mem.eql(u8, key, "pathname")) {
                const norm = url.normalizePath(self.backing, s) catch return false;
                defer self.backing.free(norm);
                u.pathname = try self.heap.alloc().dupe(u8, norm);
                return true;
            } else if (std.mem.eql(u8, key, "hash")) {
                const stripped = if (s.len > 0 and s[0] == '#') s[1..] else s;
                u.hash = try self.heap.alloc().dupe(u8, stripped);
                return true;
            } else if (std.mem.eql(u8, key, "search")) {
                const parsed = url.parseQuery(self.backing, s) catch return false;
                defer url.freeParams(self.backing, parsed);
                u.search_params.entries.items.len = 0;
                for (parsed) |p| {
                    try u.search_params.entries.append(self.heap.alloc(), .{
                        .key = try self.heap.alloc().dupe(u8, p.key),
                        .val = try self.heap.alloc().dupe(u8, p.val),
                    });
                }
                return true;
            }
        },
        .function => |f| if (std.mem.eql(u8, key, "prototype") and f.prototype != null) {
            if (f.is_class) return false;
            f.prototype = try objects.ensureProps(self, val) orelse return try objects.dropPrototype(self, f, val);
            return true;
        },
        .typed_array => |ta| if (try objects.elementKey(self, key)) |idx| {
            if (obj.strictEquals(receiver)) {
                // The conversion can run script that shortens the array.
                ta.put(idx, try typed_arrays.toBits(self, ta.kind, val));
                return true;
            }
            if (idx >= ta.len()) return true;
            if (!receiver.isObjectLike()) return false;
            var desc = value.PropDescriptorInput.hidden(val);
            desc.has_enumerable = true;
            desc.enumerable = true;
            return try objects.defineOwnProperty(self, receiver, key_val, desc);
        },
        else => {},
    }
    const own = if (obj == .function or obj == .native_fn or obj == .err)
        try objects.ownProperty(self, obj, key)
    else if (objects.props(obj)) |pr| try self.findOwn(pr, key) else null;
    const found = own orelse if (objects.protoOf(self, obj)) |proto| try self.find(proto, key) else null;
    if (found) |p| {
        if (p.setter) |setter| {
            _ = try self.callValue(setter, receiver, &.{val});
            return true;
        }
        if (p.getter != null or !p.writable) return false;
    }
    if (found == null and try objects.slotValue(self, obj, key) != null) return false;
    // Primitives have no properties to change.
    const pr = try objects.ensureProps(self, obj) orelse return false;
    try self.chargeSearch(pr.props.items.len, key.len);
    return try pr.setChecked(self.heap.alloc(), key, val);
}

pub fn hasProperty(self: *Vm, obj: Value, key_val: Value) Error!bool {
    if (key_val == .symbol and key_val.symbol.is_private) return try classes.privateHas(self, obj, key_val.symbol);
    if (obj == .proxy) return try self.proxyHas(obj.proxy, key_val);
    const proto = objects.protoOf(self, obj);
    if (key_val == .symbol) {
        if (objects.props(obj)) |pr| if (try self.findOwnSymbol(pr, key_val.symbol) != null) return true;
        return if (proto) |p| try self.findSymbol(p, key_val.symbol) != null else false;
    }
    var buf: KeyBuffer = undefined;
    const key = try self.keyText(key_val, &buf);
    if (obj == .object) return try self.find(obj.object, key) != null;
    if (obj == .typed_array) if (try objects.elementKey(self, key)) |i| return i < obj.typed_array.len();
    if (try objects.ownProperty(self, obj, key) != null) return true;
    if (try objects.slotValue(self, obj, key) != null) return true;
    return if (proto) |p| try self.find(p, key) != null else false;
}

pub fn deleteProperty(self: *Vm, obj: Value, key_val: Value) Error!bool {
    if (obj == .proxy) return try self.proxyDeleteProperty(obj.proxy, key_val);
    if (key_val == .symbol) {
        const pr = objects.props(obj) orelse return true;
        try self.chargeSearch(pr.symbol_props.items.len, 0);
        return pr.deleteSymbol(key_val.symbol);
    }
    var buf: KeyBuffer = undefined;
    return try objects.deleteOwn(self, obj, try self.keyText(key_val, &buf));
}

pub fn ownKeys(self: *Vm, obj: Value) Error!*value.JsArray {
    if (obj == .proxy) return try self.proxyOwnKeys(obj.proxy);
    const out = try self.heap.newArray();
    try objects.ownKeys(self, obj, out);
    return out;
}
