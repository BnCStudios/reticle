const std = @import("std");
const env_mod = @import("env.zig");
const object_mod = @import("object.zig");
const trace = @import("../heap/trace.zig");
const value = @import("../value.zig");

const Env = env_mod.Env;
const JsObject = object_mod.JsObject;
const Tracer = trace.Tracer;
const Value = value.Value;

pub const JsFunction = struct {
    name: []const u8 = "",
    chunk_index: u32,
    param_count: u16,
    is_arrow: bool = false,
    is_async: bool = false,
    is_generator: bool = false,
    is_method: bool = false,
    is_strict: bool = false,
    uses_arguments: bool = false,
    uses_new_target: bool = false,
    uses_this: bool = false,
    env: *Env,
    prototype: ?*JsObject = null,
    props: ?*JsObject = null,
    realm: u16 = 0,
    /// Of a class, and whether it extends another.
    is_class: bool = false,
    is_derived: bool = false,
    /// Set for a class that extends another or adds something to its instances.
    class: ?*ClassPart = null,
    /// The object a method belongs to, for `super`.
    home: ?*JsObject = null,
    /// The class whose constructor an arrow function is in.
    class_fn: ?*JsFunction = null,
    /// `name` and `length` have been moved into `props`.
    fields_in_props: bool = false,

    pub const ClassPart = struct {
        /// Adds the fields and private methods to an instance.
        fields_init: ?*JsFunction = null,
    };

    pub fn ensureClass(self: *JsFunction, alloc: std.mem.Allocator) !*ClassPart {
        if (self.class == null) {
            self.class = try alloc.create(ClassPart);
            self.class.?.* = .{};
        }
        return self.class.?;
    }
};

pub const NativeFnPtr = *const fn (
    vm_opaque: *anyopaque,
    ctx: ?*anyopaque,
    this_val: Value,
    args: []const Value,
) anyerror!Value;

pub const JsNativeFn = struct {
    name: []const u8,
    func: NativeFnPtr,
    /// Does what `func` does for the usual arguments, and gives up, with null, for others. It
    /// calls no script, makes nothing and changes nothing before it gives up.
    quick: ?*const fn (vm: *anyopaque, this: Value, args: []const Value) ?Value = null,
    /// Which function of the language this is, for code that does the same without calling it. It
    /// belongs to the function, whatever name or object script finds it under.
    intrinsic: Intrinsic = .none,
    ctx: ?*anyopaque = null,
    /// Set when `ctx` is an object of the heap, see `Heap.newClosure`.
    trace_ctx: ?*const fn (ctx: *anyopaque, tracer: *Tracer) void = null,
    props: ?*JsObject = null,
    realm: u16 = 0,
    /// The `length` property.
    length: u8 = 0,
    /// `name` and `length` have been moved into `props`.
    fields_in_props: bool = false,
    /// Whether `new` accepts it. Functions made by an embedder are constructors.
    is_constructor: bool = true,

    pub const Intrinsic = enum(u8) { none, math_imul };
};
