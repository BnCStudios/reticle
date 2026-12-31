//! DisposableStack and AsyncDisposableStack: resources that are disposed of together.

const common = @import("common.zig");
const disposal = @import("../vm/disposal.zig");
const install_fn = @import("install.zig");
const instances = @import("../vm/instances.zig");
const internal = @import("../value/internal.zig");
const native_async = @import("../vm/native_async.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Error = vm_mod.Error;
const Hint = disposal.Hint;
const Method = common.Method;
const Value = value.Value;
const Vm = vm_mod.Vm;
const arg = common.arg;
const native = common.native;

const State = struct {
    capability: disposal.Capability = .{},
    is_disposed: bool = false,
};

pub const make = Class(.sync).make;
pub const makeAsync = Class(.async).make;

fn Class(comptime hint: Hint) type {
    return struct {
        const name = if (hint == .sync) "DisposableStack" else "AsyncDisposableStack";
        const proto_field: instances.Intrinsic = if (hint == .sync) .disposable_stack_proto else .async_disposable_stack_proto;
        const Slot = internal.Slot(State, name);

        fn make(vm: *Vm) Error!Value {
            const proto = try vm.heap.newObject(vm.realm.object_proto);
            @field(vm.realm, @tagName(proto_field)) = proto;
            const ctor = try install_fn.hiddenConstructor(vm, name, 0, native(construct), null, proto);
            try install_fn.method(vm, proto, "adopt", 2, native(adopt));
            try install_fn.method(vm, proto, "defer", 1, native(deferCall));
            const dispose_name, const dispose_symbol, const dispose_fn = if (hint == .sync)
                .{ "dispose", vm.sym_dispose, native(dispose) }
            else
                .{ "disposeAsync", vm.sym_async_dispose, native(disposeAsync) };
            const dispose_val: Value = .{ .native_fn = try vm.heap.newBuiltin(dispose_name, dispose_fn, null, 0) };
            try proto.defineHidden(vm.heap.alloc(), dispose_name, dispose_val);
            try install_fn.getter(vm, proto, "disposed", native(isDisposed));
            try install_fn.method(vm, proto, "move", 0, native(move));
            try install_fn.method(vm, proto, "use", 1, native(use));
            _ = try proto.defineSymbolProperty(vm.heap.alloc(), dispose_symbol, .hidden(dispose_val));
            try install_fn.toStringTag(vm, proto, name);
            return .{ .native_fn = ctor };
        }

        fn construct(vm: *Vm, _: Value, _: []const Value) Error!Value {
            const new_target = try instances.needNewTarget(vm, name);
            return try Slot.create(vm, try instances.instanceProto(vm, new_target, proto_field), .{});
        }

        fn open(vm: *Vm, this_val: Value) Error!*State {
            const state = try Slot.need(vm, this_val);
            if (state.is_disposed) return vm.throwJsError("ReferenceError", "The stack is already disposed of");
            return state;
        }

        fn use(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
            const state = try open(vm, this_val);
            try state.capability.add(vm, arg(args, 0), hint);
            return arg(args, 0);
        }

        fn adopt(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
            const state = try open(vm, this_val);
            if (!arg(args, 1).isCallable()) return vm.throwJsError("TypeError", "Callback is not a function");
            try state.capability.addCallback(vm, args[1], args[0], hint);
            return args[0];
        }

        fn deferCall(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
            const state = try open(vm, this_val);
            if (!arg(args, 0).isCallable()) return vm.throwJsError("TypeError", "Callback is not a function");
            try state.capability.addCallback(vm, args[0], null, hint);
            return .undefined;
        }

        fn move(vm: *Vm, this_val: Value, _: []const Value) Error!Value {
            const state = try open(vm, this_val);
            const proto = try @import("lazy.zig").proto(vm, proto_field);
            const moved = try Slot.create(vm, proto, .{ .capability = state.capability });
            state.* = .{ .is_disposed = true };
            return moved;
        }

        fn isDisposed(vm: *Vm, this_val: Value, _: []const Value) Error!Value {
            return .{ .bool_val = (try Slot.need(vm, this_val)).is_disposed };
        }

        fn dispose(vm: *Vm, this_val: Value, _: []const Value) Error!Value {
            const state = try Slot.need(vm, this_val);
            if (state.is_disposed) return .undefined;
            state.is_disposed = true;
            try state.capability.finish(vm);
            return .undefined;
        }

        fn disposeAsync(vm: *Vm, this_val: Value, _: []const Value) Error!Value {
            return try native_async.start(vm, Disposing{ .stack = this_val });
        }

        const Disposing = struct {
            stack: Value,

            pub fn step(self: *Disposing, vm: *Vm, input: native_async.Input) Error!native_async.Output {
                const state = try Slot.need(vm, self.stack);
                switch (input) {
                    .start => {
                        if (state.is_disposed) return .{ .returns = .undefined };
                        state.is_disposed = true;
                    },
                    .value => {},
                    .thrown => |thrown| try state.capability.fail(vm, thrown),
                }
                if (try state.capability.next(vm)) |val| return .{ .awaits = val };
                try state.capability.end(vm);
                return .{ .returns = .undefined };
            }
        };
    };
}
