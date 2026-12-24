const std = @import("std");
const lazy = @import("../builtins/lazy.zig");
const value = @import("../value.zig");

const JsSymbol = value.JsSymbol;
const Value = value.Value;

pub const Property = struct {
    key: []const u8,
    val: Value = .undefined,
    getter: ?Value = null,
    setter: ?Value = null,
    writable: bool = true,
    enumerable: bool = true,
    configurable: bool = true,
    /// What to make for `val` when it is first read.
    lazy: ?lazy.Id = null,

    pub fn isAccessor(self: Property) bool {
        return self.getter != null or self.setter != null;
    }
};

pub const SymbolProperty = struct {
    sym: *JsSymbol,
    val: Value = .undefined,
    getter: ?Value = null,
    setter: ?Value = null,
    writable: bool = true,
    enumerable: bool = true,
    configurable: bool = true,

    pub fn isAccessor(self: SymbolProperty) bool {
        return self.getter != null or self.setter != null;
    }
};

pub const PropDescriptorInput = struct {
    has_value: bool = false,
    val: Value = .undefined,
    has_writable: bool = false,
    writable: bool = false,
    has_get: bool = false,
    getter: ?Value = null,
    has_set: bool = false,
    setter: ?Value = null,
    has_enumerable: bool = false,
    enumerable: bool = false,
    has_configurable: bool = false,
    configurable: bool = false,

    pub fn hidden(val: Value) PropDescriptorInput {
        return .{ .has_value = true, .val = val, .has_writable = true, .writable = true, .has_configurable = true, .configurable = true };
    }

    pub fn constant(val: Value) PropDescriptorInput {
        return .{ .has_value = true, .val = val };
    }

    /// A property only `Object.defineProperty` can change.
    pub fn readOnly(val: Value) PropDescriptorInput {
        return .{ .has_value = true, .val = val, .has_configurable = true, .configurable = true };
    }

    pub fn isAccessor(self: PropDescriptorInput) bool {
        return self.has_get or self.has_set;
    }

    pub fn isData(self: PropDescriptorInput) bool {
        return self.has_value or self.has_writable;
    }
};

/// The result of applying `desc` to an array element, or null if that is not
/// allowed. `cur` is null for a new element.
pub fn mergeElement(cur: ?Property, key: []const u8, desc: PropDescriptorInput) ?Property {
    var p = cur orelse Property{ .key = key, .val = .undefined, .writable = false, .enumerable = false, .configurable = true };
    if (!applyDescriptorToProp(&p, desc)) return null;
    if (cur == null and !desc.has_configurable) p.configurable = false;
    return p;
}

fn sameValue(a: Value, b: Value) bool {
    if (a == .number and b == .number and a.number == 0 and b.number == 0) {
        return std.math.signbit(a.number) == std.math.signbit(b.number);
    }
    return a.sameValueZero(b);
}

fn sameValueOpt(a: ?Value, b: ?Value) bool {
    if (a == null and b == null) return true;
    if (a == null or b == null) return false;
    return a.?.sameValueZero(b.?);
}

pub fn applyDescriptorToProp(p: *Property, desc: PropDescriptorInput) bool {
    if (!p.configurable) {
        if (desc.has_configurable and desc.configurable) return false;
        if (desc.has_enumerable and desc.enumerable != p.enumerable) return false;
        if (desc.isAccessor() != p.isAccessor() and (desc.isAccessor() or desc.isData())) return false;
        if (p.isAccessor()) {
            if (desc.has_get and !sameValueOpt(desc.getter, p.getter)) return false;
            if (desc.has_set and !sameValueOpt(desc.setter, p.setter)) return false;
            return true;
        } else {
            if (!p.writable) {
                if (desc.has_writable and desc.writable) return false;
                if (desc.has_value and !sameValue(desc.val, p.val)) return false;
                return true;
            }
        }
    }
    if (desc.isAccessor() or desc.has_value) p.lazy = null;
    if (desc.isAccessor()) {
        if (!p.isAccessor()) {
            p.val = .undefined;
            p.writable = false;
        }
        if (desc.has_get) p.getter = desc.getter;
        if (desc.has_set) p.setter = desc.setter;
    } else if (desc.isData()) {
        if (p.isAccessor()) {
            p.getter = null;
            p.setter = null;
        }
        if (desc.has_value) p.val = desc.val;
        if (desc.has_writable) p.writable = desc.writable;
    }
    if (desc.has_enumerable) p.enumerable = desc.enumerable;
    if (desc.has_configurable) p.configurable = desc.configurable;
    return true;
}

pub fn applyDescriptorToSymbolProp(p: *SymbolProperty, desc: PropDescriptorInput) bool {
    if (!p.configurable) {
        if (desc.has_configurable and desc.configurable) return false;
        if (desc.has_enumerable and desc.enumerable != p.enumerable) return false;
        if (desc.isAccessor() != p.isAccessor() and (desc.isAccessor() or desc.isData())) return false;
        if (p.isAccessor()) {
            if (desc.has_get and !sameValueOpt(desc.getter, p.getter)) return false;
            if (desc.has_set and !sameValueOpt(desc.setter, p.setter)) return false;
            return true;
        } else {
            if (!p.writable) {
                if (desc.has_writable and desc.writable) return false;
                if (desc.has_value and !sameValue(desc.val, p.val)) return false;
                return true;
            }
        }
    }
    if (desc.isAccessor()) {
        if (!p.isAccessor()) {
            p.val = .undefined;
            p.writable = false;
        }
        if (desc.has_get) p.getter = desc.getter;
        if (desc.has_set) p.setter = desc.setter;
    } else if (desc.isData()) {
        if (p.isAccessor()) {
            p.getter = null;
            p.setter = null;
        }
        if (desc.has_value) p.val = desc.val;
        if (desc.has_writable) p.writable = desc.writable;
    }
    if (desc.has_enumerable) p.enumerable = desc.enumerable;
    if (desc.has_configurable) p.configurable = desc.configurable;
    return true;
}
