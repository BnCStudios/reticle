const std = @import("std");
const ast = @import("ast.zig");
const JsRegExp = @import("value/host_types.zig").JsRegExp;
const JsString = @import("value/string.zig").JsString;
const Module = @import("modules.zig").Module;

pub const EvalSite = ast.EvalSite;

/// Internal variables. Their names start with a character that no identifier
/// contains, so script can neither read nor replace them.
pub const args_name = "%args";
pub const this_name = "%this";
pub const new_target_name = "%new_target";

pub const OpCode = enum(u8) {
    // Stack & constants
    push_const,
    push_undef,
    push_null,
    push_true,
    push_false,
    push_this,
    get_this, // the `this` of a derived constructor, which `super()` sets
    pop,
    dup,
    swap,
    pick, // operand = slots above; pushes a copy
    tuck3, // stack: [a, b, c] -> [c, a, b, c]

    // Environments & variables
    push_env,
    pop_env,
    clone_env, // continue in a copy of the innermost environment
    declare_var, // operand = const idx (name); undefined unless already bound here
    define_fname, // the name of a function expression, seen only by itself
    define_let,
    define_const,
    define_var,
    push_params_env, // parameters in which `eval` is called get an environment of their own
    push_vars_env, // operand: names const; the variables of a body, which start as the parameters of that name
    define_eval_func, // operand = const idx (name); a function that evaluated code declares where it is called
    declare_script, // operand: the first of three names consts; what `let`, functions and `var` declare in a script
    declare_lets, // operand: names const; they cannot be used before they are defined
    get_var,
    set_var,
    set_var_strict, // does not create a global

    // Variables inside a `with` statement, or beside a call of `eval`. The operand is the const idx of the name.
    push_with_env, // stack: [object] -> []
    with_find, // stack: [] -> [the object that has the name, or undefined if it is a variable]
    with_get, // stack: [object, undefined or reference] -> [val]
    with_get_strict, // likewise, in strict code
    ref_find, // stack: [] -> [reference], what the name means now
    ref_set, // stack: [reference, val] -> [val]
    ref_set_strict, // likewise, in strict code
    with_typeof, // stack: [object or undefined] -> [string]
    with_typeof_strict, // likewise, in strict code
    with_delete, // stack: [object or undefined] -> [bool]

    // Objects & arrays
    make_array, // operand = elements to have room for
    array_push,
    array_hole, // stack: [arr] -> [arr], one missing element longer
    array_spread,
    array_slice_from,
    make_object, // operand = properties to have room for
    new_record, // operand = record const; stack: [val0..valN-1] -> [obj], with a property for each
    make_regex,
    object_set, // operand = ObjectSetFlags; stack: [obj, key, val] -> [obj]
    object_accessor, // operand = 0 getter, 1 setter; stack: [obj, key, fn] -> [obj]
    object_proto, // stack: [obj, val] -> [obj]
    object_spread,
    object_rest, // stack: [src_obj, excluded_keys_array] -> [rest_obj]
    require_object, // stack: [val] -> [val] (throws TypeError if null/undefined)
    get_prop,
    set_prop, // operand = 1 when failure throws
    delete_super, // always throws
    delete_prop, // operand = 1 when failure throws
    to_prop_key, // stack: [val] -> [string or symbol]
    ref_key, // stack: [obj, val] -> [obj, key], a key that converts to itself; throws if obj has no properties
    get_super_prop, // stack: [this, key] -> [val]
    super_base, // stack: [this, key] -> [prototype of the home object, key]
    get_super_ref, // stack: [prototype, key, this] -> [val]
    set_super_ref, // operand = 1 when failure throws; stack: [prototype, key, val, this] -> [val]

    // Functions & classes
    /// Push the argument with this index.
    get_arg,
    make_closure,
    make_class, // operand = has_super (0 or 1); stack: [super?, ctor_fn] -> [ctor_fn]
    set_method, // operand = const idx (name); stack: [ctor, fn] -> [ctor]
    set_static_method, // operand = const idx (name); stack: [ctor, fn] -> [ctor]
    set_getter, // operand = const idx (name); stack: [ctor, fn] -> [ctor]
    set_setter, // operand = const idx (name); stack: [ctor, fn] -> [ctor]
    set_static_getter, // operand = const idx (name); stack: [ctor, fn] -> [ctor]
    set_static_setter, // operand = const idx (name); stack: [ctor, fn] -> [ctor]
    set_computed_method, // stack: [ctor, key, fn] -> [ctor]
    set_computed_static_method, // stack: [ctor, key, fn] -> [ctor]
    set_computed_getter, // stack: [ctor, key, fn] -> [ctor]
    set_computed_setter, // stack: [ctor, key, fn] -> [ctor]
    set_computed_static_getter, // stack: [ctor, key, fn] -> [ctor]
    set_computed_static_setter, // stack: [ctor, key, fn] -> [ctor]
    set_home, // operand = is_static; stack: [ctor, fn] -> [ctor, fn]
    set_fields_init, // stack: [ctor, fn] -> [ctor]
    run_static_init, // stack: [ctor, fn] -> [ctor]
    make_private, // operand = const idx (name); defines a private name here
    define_field, // operand = FieldFlags; stack: [obj, key, val] -> []
    add_private, // operand = PrivateKind; stack: [obj, private name, val] -> []
    get_template, // operand = const idx; stack: [] -> [strings array]
    await_op, // stack: [val] -> [resolved_val] (suspends AsyncFrame)
    yield_op, // stack: [val] -> [sent_val] (suspends JsGenerator)
    yield_star_op, // stack: [iterable] -> [final_val] (delegates JsGenerator)
    call, // operand = arg count; stack: [callee, arg0..argN-1] -> [res]
    call_eval, // operand = EvalSite; stack: [callee, arg0..argN-1] or [callee, args_array] -> [res], with [this_val] below if `in_with`
    call_method, // operand = arg count; stack: [this_val, callee, arg0..argN-1] -> [res]
    call_new, // operand = arg count; stack: [callee, arg0..argN-1] -> [res]
    call_spread, // stack: [this_val, callee, args_array] -> [res] (operand: 0=normal, 1=new)
    super_ctor, // stack: [] -> [the class that the current one extends]
    call_super, // operand = arg count; stack: [super_ctor, arg0..argN-1] -> [res]
    call_super_spread, // stack: [super_ctor, args_array] -> [res]
    ret,
    ret_derived, // like `ret`, for a constructor whose `this` comes from `super()`

    // Operators
    add,
    sub,
    mul,
    div,
    mod,
    pow,
    neg,
    pos,
    to_numeric, // stack: [a] -> [ToNumeric(a)]
    inc,
    dec,
    bit_not,
    log_not,
    typeof_op,
    eq,
    neq,
    strict_eq,
    strict_neq,
    lt,
    lte,
    gt,
    gte,
    bit_and,
    bit_or,
    bit_xor,
    shl,
    shr,
    ushr,
    in_op,
    instanceof_op,
    to_piece, // operand = PieceKind; stack: [val] -> [primitive that `concat` takes], after what script does for it
    concat, // operand = how many, at most `max_pieces`; stack: [piece0..pieceN-1] -> [string]

    // The value of a script: that of the last statement that has one
    set_completion, // stack: [val] -> []
    clear_completion,
    get_completion, // stack: [] -> [val]

    // Control flow
    jump,
    jump_if_false,
    jump_if_true,
    jump_if_nullish,
    jump_if_not_nullish,
    jump_if_not_undef,

    // Iteration
    // An iterator takes two slots: the array and the next index, or the iterator
    // object and its `next` function. The second is undefined once it is finished.
    iter_open, // stack: [iterable] -> [iter, next]
    iter_step, // operand = slots above; stack: [iter, next, ...] -> [iter, next, ..., val or undefined]
    iter_rest, // operand = slots above; stack: [iter, next, ...] -> [iter, undefined, ..., array_of_values]
    iter_close, // stack: [iter, next] -> []
    iter_close_at, // operand = slots above; closes and marks it finished in place
    iter_abort, // stack: [iter, next, exception] -> [exception]
    iter_keys, // stack: [object] -> [array of the object and its keys, idx=1]
    keys_next, // operand = jump target on done; stack: [arr, idx] -> [arr, next idx, key]
    iter_next, // operand = jump target on done; stack: [iter, next] -> [iter, next, val]
    iter_async_init, // stack: [iterable] -> [iter, next]
    iter_async_next, // stack: [iter, next] -> [iter, undefined, next, step or its promise]
    iter_async_check, // operand = jump target on done; stack: [iter, undefined, next, step] -> [iter, next, val], or [iter, undefined] when done
    iter_async_close, // operand = slots above; stack: [iter, next, ...] -> [iter, undefined, ..., result of `return`, whether it was called]
    iter_async_closed, // stack: [awaited result of `return`] -> the same, if it is an object
    iter_first_error, // stack: [exception, exception from closing] -> [the one that counts]
    dup2, // stack: [a, b] -> [a, b, a, b]
    nip2, // stack: [a, b, c] -> [c]

    // Exceptions
    push_try, // operand = catch_ip
    push_finally, // like `push_try`, also taken when a generator is made to return
    pop_try,
    throw_op,
    delete_var, // operand: name const; pushes whether it is gone
    import_call, // operand = 1 with a phase; stack: [specifier, options] -> [promise]
    import_meta,
    get_caught, // pushes current caught exception value

    // `using`, with the resources of a block in a variable
    dispose_start, // stack: [] -> [resources]
    dispose_add, // operand = 1 for `await using`; stack: [val, resources] -> [val]
    dispose_next, // disposes until something is to be awaited; stack: [resources] -> [val, whether to await it]
    dispose_fail, // stack: [exception, resources] -> []
    dispose_end, // disposes of what is left, and throws what was thrown; stack: [resources] -> []

    // Variables in slots of the stack; `compiler/locals.zig` makes all of these
    reserve_locals, // operand = how many slots a call gets
    get_local, // operand = slot
    set_local, // operand = slot; stack: [val] -> [val]
    store_local, // operand = slot; stack: [val] -> []
    inc_local, // operand = slot; `x++` where nothing uses the result
    dec_local, // operand = slot
    init_local, // operand = slot; stack: [val] -> []; defines the variable
    uninit_locals, // operand = Slots; they cannot be used before they are defined
    const_local, // operand = slot; always throws, as the variable is a constant
    rest_args, // operand = index; pushes an array of the arguments from there on

    // Several instructions in one step of `vm/fast.zig`. `compiler/fuse.zig` puts these in the place of
    // the first of them, with its operand. The others stay behind it, for jumps and for the slow way.
    local_const, // get_local, push_const
    local_local, // get_local, get_local
    local_named, // get_local, push_const with a text, get_prop
    named, // push_const with a text, get_prop
    method_named, // dup, push_const with a text, get_prop
    // push_const with a number, and what the name says
    const_add,
    const_sub,
    const_mul,
    const_div,
    const_mod,
    const_bit_and,
    const_bit_or,
    const_bit_xor,
    const_shl,
    const_shr,
    const_ushr,
    const_lt,
    const_lte,
    const_gt,
    const_gte,
    const_strict_eq,
    const_strict_neq,

    pub inline fn first(self: OpCode) OpCode {
        return self.metadata().fallback;
    }

    pub inline fn metadata(self: OpCode) Metadata {
        return descriptions[@backingInt(self)];
    }
};

pub const Metadata = struct {
    /// Net change on success. Null for a variable effect or no successor.
    stack_effect: ?i8,
    /// First logical instruction, also the one to execute on a guard miss.
    fallback: OpCode,
    /// Logical instructions covered on a hit, before any following branch
    /// or native call surcharge.
    cost: u8,
};

fn info(first: OpCode, effect: ?i8, cost: u8) Metadata {
    return .{ .fallback = first, .stack_effect = effect, .cost = cost };
}

// No default: a new instruction must specify its effect and fallback.
fn classify(op: OpCode) Metadata {
    return switch (op) {
        .swap, .push_env, .pop_env, .clone_env, .declare_var, .push_params_env => info(op, 0, 1),
        .push_vars_env, .declare_lets, .set_var, .set_var_strict, .with_get, .with_get_strict => info(op, 0, 1),
        .with_typeof, .with_typeof_strict, .with_delete, .array_hole, .array_slice_from, .require_object => info(op, 0, 1),
        .to_prop_key, .ref_key, .super_base, .set_home, .make_private, .await_op => info(op, 0, 1),
        .yield_op, .yield_star_op, .neg, .pos, .to_numeric, .inc => info(op, 0, 1),
        .dec, .bit_not, .log_not, .to_piece, .clear_completion, .jump => info(op, 0, 1),
        .iter_close_at, .iter_async_closed, .push_try, .push_finally, .pop_try, .set_local => info(op, 0, 1),
        .inc_local, .dec_local, .uninit_locals => info(op, 0, 1),
        .push_const, .push_undef, .push_null, .push_true, .push_false, .push_this => info(op, 1, 1),
        .get_this, .dup, .pick, .tuck3, .get_var, .with_find => info(op, 1, 1),
        .ref_find, .make_array, .make_object, .make_regex, .get_arg, .make_closure => info(op, 1, 1),
        .dispose_start, .dispose_next, .get_template, .super_ctor, .get_completion, .iter_open, .iter_step, .iter_rest => info(op, 1, 1),
        .iter_keys, .iter_async_init, .delete_var, .import_meta, .get_caught, .get_local => info(op, 1, 1),
        .rest_args => info(op, 1, 1),
        .dup2, .iter_async_next, .iter_async_close => info(op, 2, 1),
        .dispose_add, .dispose_end, .pop, .define_fname, .define_let, .define_const, .define_var, .define_eval_func => info(op, -1, 1),
        .push_with_env, .ref_set, .ref_set_strict, .array_push, .array_spread, .object_proto => info(op, -1, 1),
        .object_spread, .object_rest, .get_prop, .delete_prop, .get_super_prop, .set_method => info(op, -1, 1),
        .set_static_method, .set_getter, .set_setter, .set_static_getter, .set_static_setter, .set_fields_init => info(op, -1, 1),
        .run_static_init, .call_super_spread, .ret, .ret_derived, .add, .sub => info(op, -1, 1),
        .mul, .div, .mod, .pow, .eq, .neq => info(op, -1, 1),
        .strict_eq, .strict_neq, .lt, .lte, .gt, .gte => info(op, -1, 1),
        .bit_and, .bit_or, .bit_xor, .shl, .shr, .ushr => info(op, -1, 1),
        .in_op, .instanceof_op, .set_completion, .jump_if_false, .jump_if_true, .jump_if_nullish => info(op, -1, 1),
        .jump_if_not_nullish, .jump_if_not_undef, .iter_first_error, .throw_op, .import_call, .store_local => info(op, -1, 1),
        .init_local => info(op, -1, 1),
        .object_set, .object_accessor, .set_prop, .get_super_ref, .set_computed_method, .set_computed_static_method => info(op, -2, 1),
        .set_computed_getter, .set_computed_setter, .set_computed_static_getter, .set_computed_static_setter, .call_spread, .iter_close => info(op, -2, 1),
        .dispose_fail, .iter_abort, .nip2 => info(op, -2, 1),
        .set_super_ref, .define_field, .add_private => info(op, -3, 1),
        .declare_script, .delete_super, .make_class, .call, .call_eval, .call_method => info(op, null, 1),
        .call_new, .call_super, .typeof_op, .keys_next, .iter_next, .iter_async_check => info(op, null, 1),
        .reserve_locals, .const_local, .new_record, .concat => info(op, null, 1),
        .local_const, .local_local => info(.get_local, 2, 2),
        .local_named => info(.get_local, 1, 3),
        .method_named => info(.dup, 1, 3),
        .named => info(.push_const, 0, 2),
        .const_add,
        .const_sub,
        .const_mul,
        .const_div,
        .const_mod,
        .const_bit_and,
        .const_bit_or,
        .const_bit_xor,
        .const_shl,
        .const_shr,
        .const_ushr,
        .const_lt,
        .const_lte,
        .const_gt,
        .const_gte,
        .const_strict_eq,
        .const_strict_neq,
        => info(.push_const, 0, 2),
    };
}

comptime {
    if (@sizeOf(Instruction) != 8) @compileError("keep instruction metadata out of the bytecode stream");
}

const descriptions = blk: {
    @setEvalBranchQuota(20000);
    const ops = std.enums.values(OpCode);
    var table: [ops.len]Metadata = undefined;
    for (ops) |op| {
        const m = classify(op);
        if (m.cost == 0 or (m.fallback == op) != (m.cost == 1) or classify(m.fallback).cost != 1)
            @compileError("invalid fallback or cost for " ++ @tagName(op));
        if (m.cost > 1) {
            const tail: []const OpCode = switch (op) {
                .local_const => &.{.push_const},
                .local_local => &.{.get_local},
                .local_named, .method_named => &.{ .push_const, .get_prop },
                .named => &.{.get_prop},
                else => &.{@field(OpCode, @tagName(op)["const_".len..])},
            };
            var effect = classify(m.fallback).stack_effect.?;
            for (tail) |part| effect += classify(part).stack_effect.?;
            if (m.stack_effect != effect or m.cost != 1 + tail.len)
                @compileError("invalid fusion for " ++ @tagName(op));
        }
        table[@backingInt(op)] = m;
    }
    break :blk table;
};

/// Operand of `uninit_locals`.
pub const Slots = packed struct(u32) { first: u16, count: u16 };

/// What a call has to put into an environment for its code.
pub const Needs = packed struct {
    /// The arguments as an array, and `this`, by their internal names.
    args: bool = true,
    this: bool = true,
    /// Any environment at all.
    env: bool = true,
};

/// Operand of `object_set` and `define_field`.
pub const SetFlags = packed struct(u32) {
    /// The value is an anonymous function, to be named after the key.
    names: bool = false,
    is_method: bool = false,
    _: u30 = 0,
};

/// Operand of `to_piece`: what an object is converted for.
pub const PieceKind = enum(u32) { operand_of_add, template };

/// The most that one `concat` takes.
pub const max_pieces = 16;

pub const PrivateKind = enum(u32) { field, method, getter, setter };

/// Operand of `get_prop` for the function of a call, so that an error can name it.
pub const for_call = 1;

pub const Instruction = struct {
    op: OpCode,
    /// A one-based block index on backward jumps. On lookups this is
    /// only a hint for vm/quick.zig about where to look first.
    near: u16 = 0,
    operand: u32 = 0,
};

pub const FuncProto = struct {
    name: []const u8,
    chunk_index: u32,
    /// The parameters before the first with a default value: `length`.
    param_count: u16,
    is_arrow: bool = false,
    is_async: bool = false,
    is_generator: bool = false,
    is_method: bool = false,
    is_class: bool = false,
    is_derived: bool = false,
    is_strict: bool = false,
    uses_arguments: bool = false,
    uses_new_target: bool = false,
    uses_this: bool = false,
};

pub const ConstVal = union(enum) {
    number: f64,
    bigint: []const u8,
    string: []const u8,
    /// Text that the code has used as a value, with the string of it.
    made_string: struct { text: []const u8, made: *JsString },
    regex: struct {
        pattern: []const u8,
        flags: []const u8,
        /// Made the first time the literal is reached. Script never gets this one.
        made: ?*const JsRegExp = null,
    },
    func_proto: FuncProto,
    names: []const []const u8,
    record: Record,
    template: struct { cooked: []?[]const u8, raw: [][]const u8 },
};

/// The properties that an object literal starts with. Their names are different, no longer than
/// `max_name` and no array indices.
pub const Record = struct {
    names: []const []const u8,
    /// The same as text of the heap, once `is_made`.
    keys: [][]const u8,
    is_made: bool = false,
    /// How many properties the whole literal has.
    room: u32,

    /// As many as an object has without an index.
    pub const max_len = @import("value/key_index.zig").min_length;
    /// The longest text that `Heap.newName` shares.
    pub const max_name = 64;
};

pub const Chunk = struct {
    blocks: ?[*]@import("vm/hot_blocks.zig").Block = null,
    code: []Instruction,
    consts: []ConstVal,
    /// Where the body of a function starts, after its parameters are bound.
    body_ip: usize = 0,
    /// Whether no function is made in it, which would keep the variables.
    is_leaf: bool = false,
    needs: Needs = .{},
    /// Whether the code never goes on behind its last instruction.
    is_closed: bool = false,
    /// The text of a function, for `Function.prototype.toString`.
    source: []const u8 = "",
    /// The module that the code is part of.
    module: ?*Module = null,
    /// The number of the realm it runs in.
    realm: u16 = 0,
    origin: Origin = .{},

    /// The constant in place `i`, which is text.
    pub fn textAt(self: *const Chunk, i: usize) []const u8 {
        return switch (self.consts[i]) {
            .made_string => |constant| constant.text,
            else => |constant| constant.string,
        };
    }
};

/// What the embedder said of the script or module that a piece of code is part of.
pub const Origin = struct {
    /// Its own number for it, which `import()` gives back.
    host: ?usize = null,
    /// HTML, "muted errors": the page may not learn what the script throws, as it is of another origin.
    has_muted_errors: bool = false,
};

pub const CompiledUnit = struct {
    arena: std.heap.ArenaAllocator,
    chunks: []Chunk,

    pub fn deinit(self: *CompiledUnit) void {
        self.arena.deinit();
        self.* = undefined;
    }
};
