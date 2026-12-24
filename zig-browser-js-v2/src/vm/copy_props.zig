const objects = @import("objects.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Error = vm_mod.Error;
const Value = value.Value;
const Vm = vm_mod.Vm;

/// Walks the enumerable own properties of an object, string keys first. The keys
/// are listed once and each property is looked up when it is reached, so script
/// that runs in between may add, change or delete properties.
pub const OwnProps = struct {
    vm: *Vm,
    obj: *value.JsObject,
    keys: []const []const u8,
    syms: []const *value.JsSymbol,
    index: usize = 0,

    pub const Entry = struct {
        key: []const u8 = "",
        sym: ?*value.JsSymbol = null,
        val: Value,
        getter: ?Value,
    };

    pub fn init(vm: *Vm, obj: *value.JsObject) Error!OwnProps {
        const keys = try objects.orderedKeys(vm, obj);
        errdefer vm.backing.free(keys);
        const syms = try vm.backing.alloc(*value.JsSymbol, obj.symbol_props.items.len);
        for (obj.symbol_props.items, syms) |p, *sym| sym.* = p.sym;
        return .{ .vm = vm, .obj = obj, .keys = keys, .syms = syms };
    }

    pub fn deinit(self: *OwnProps) void {
        self.vm.backing.free(self.keys);
        self.vm.backing.free(self.syms);
    }

    pub fn next(self: *OwnProps) Error!?Entry {
        while (self.index < self.keys.len + self.syms.len) {
            const i = self.index;
            self.index += 1;
            if (i < self.keys.len) {
                const p = try self.vm.findOwnNear(self.obj, i, self.keys[i]) orelse continue;
                if (p.enumerable) return .{ .key = p.key, .val = p.val, .getter = p.getter };
            } else {
                const p = try self.vm.findOwnSymbol(self.obj, self.syms[i - self.keys.len]) orelse continue;
                if (p.enumerable) return .{ .sym = p.sym, .val = p.val, .getter = p.getter };
            }
        }
        return null;
    }

    pub fn read(self: *OwnProps, entry: Entry) Error!Value {
        const getter = entry.getter orelse return entry.val;
        return try self.vm.callValue(getter, .{ .object = self.obj }, &.{});
    }
};

/// Copy the enumerable own properties of `src` into `dst`.
pub fn copyOwnProps(self: *Vm, dst: *value.JsObject, src: *value.JsObject) Error!void {
    var props = try OwnProps.init(self, src);
    defer props.deinit();
    while (try props.next()) |p| {
        const v = try props.read(p);
        if (p.sym) |sym| {
            try self.chargeSearch(dst.symbol_props.items.len, 0);
            try dst.setSymbol(self.heap.alloc(), sym, v);
        } else {
            try self.storeProp(dst, p.key, v);
        }
    }
}

/// `copyOwnProps` for the other kinds of objects, without the keys in `excluded`.
pub fn copyOther(self: *Vm, dst: *value.JsObject, src: Value, excluded: []const Value) Error!void {
    const keys = try self.heap.newArray();
    try objects.enumerableKeys(self, src, keys);
    next_key: for (keys.items.items) |key| {
        try self.chargeValueSearch(excluded.len, key);
        for (excluded) |ex| if (ex.strictEquals(key)) continue :next_key;
        try self.defineData(.{ .object = dst }, key, try self.getProperty(src, key));
    }
    const pr = objects.props(src) orelse return;
    const symbols = try self.backing.dupe(value.SymbolProperty, pr.symbol_props.items);
    defer self.backing.free(symbols);
    next_symbol: for (symbols) |p| {
        const key = Value{ .symbol = p.sym };
        try self.chargeSearch(excluded.len, 0);
        for (excluded) |ex| if (ex.strictEquals(key)) continue :next_symbol;
        if (p.enumerable) try self.defineData(.{ .object = dst }, key, try self.getProperty(src, key));
    }
}

/// ECMA-262 `CreateDataPropertyOrThrow`.
pub fn defineData(self: *Vm, obj: Value, key: Value, val: Value) Error!void {
    var desc = value.PropDescriptorInput.hidden(val);
    desc.has_enumerable = true;
    desc.enumerable = true;
    if (!try objects.defineOwnProperty(self, obj, key, desc)) return self.throwJsError("TypeError", "Cannot define property");
}
