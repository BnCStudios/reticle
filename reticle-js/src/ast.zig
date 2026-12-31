const std = @import("std");
const entries = @import("modules/entries.zig");

pub const VarKind = enum {
    let_kind,
    const_kind,
    var_kind,
    using_kind,
    await_using_kind,
    /// A parameter of a function, or one of `catch` that is a plain name: `var` can repeat it.
    param_kind,

    /// Whether the value is disposed of at the end of the block.
    pub fn isUsing(self: VarKind) bool {
        return self == .using_kind or self == .await_using_kind;
    }
};

pub const Pattern = union(enum) {
    ident: []const u8,
    array: ArrayPattern,
    object: ObjectPattern,
};

pub const ArrayPatternElem = struct {
    pattern: ?*Pattern,
    default_val: ?*Expr = null,
    is_rest: bool = false,
};

pub const ArrayPattern = struct {
    elems: []ArrayPatternElem,
};

pub const ObjectPatternProp = struct {
    key: []const u8,
    key_expr: ?*Expr = null,
    pattern: *Pattern,
    default_val: ?*Expr = null,
    is_rest: bool = false,
};

pub const ObjectPattern = struct {
    props: []ObjectPatternProp,
};

pub const Param = struct {
    pattern: *Pattern,
    default_val: ?*Expr = null,
    is_rest: bool = false,
};

pub const VarDecl = struct {
    pattern: *Pattern,
    init: ?*Expr,
};

pub const SwitchCase = struct {
    test_expr: ?*Expr, // null for `default`
    body: []*Stmt,
};

/// A function of any form. `name` is empty when it has none of its own.
pub const Func = struct {
    name: []const u8 = "",
    params: []Param = &.{},
    body: []*Stmt = &.{},
    is_arrow: bool = false,
    is_async: bool = false,
    is_generator: bool = false,
    is_method: bool = false,
    /// A class constructor, and whether its class extends another.
    is_class: bool = false,
    is_derived: bool = false,
    is_strict: bool = false,
    /// It, or an arrow function in it, mentions `arguments` or `new.target`.
    uses_arguments: bool = false,
    uses_new_target: bool = false,
    /// It, or an arrow function in it, mentions `this` or `super`.
    uses_this: bool = false,
    /// Its parameters contain functions or `eval`, which must not see the variables of the body.
    params_have_closures: bool = false,
    params_have_eval: bool = false,
    /// It calls `eval` itself, which can declare variables in it.
    has_eval: bool = false,
    /// Names declared with `var` anywhere inside.
    var_names: []const []const u8 = &.{},
    /// Where it is in the source.
    source_start: u32 = 0,
    source_end: u32 = 0,
};

pub const PropKey = union(enum) {
    name: []const u8,
    computed: *Expr,
    private: []const u8,
};

pub const ClassElem = struct {
    kind: enum { constructor, method, getter, setter, field, static_block },
    key: PropKey = .{ .name = "" },
    is_static: bool = false,
    /// Methods, accessors and static blocks.
    func: ?*Func = null,
    /// Fields.
    init: ?*Expr = null,
};

pub const Class = struct {
    name: ?[]const u8,
    super_expr: ?*Expr,
    elems: []ClassElem,
    /// Fields and static blocks use what the class surrounds them with.
    uses_new_target: bool = false,
    source_start: u32 = 0,
    source_end: u32 = 0,
};

pub const Stmt = union(enum) {
    empty,
    expr_stmt: *Expr,
    block: []*Stmt,
    var_decl: struct {
        kind: VarKind,
        decls: []VarDecl,
    },
    if_stmt: struct {
        cond: *Expr,
        then_branch: *Stmt,
        else_branch: ?*Stmt,
    },
    while_stmt: struct {
        cond: *Expr,
        body: *Stmt,
    },
    do_while_stmt: struct {
        body: *Stmt,
        cond: *Expr,
    },
    for_stmt: struct {
        init: ?*Stmt,
        cond: ?*Expr,
        update: ?*Expr,
        body: *Stmt,
        /// Contains functions, which must see the variables of their own round.
        has_closures: bool = false,
    },
    for_of_stmt: struct {
        kind: ?VarKind,
        pattern: *Pattern,
        iter: *Expr,
        body: *Stmt,
        is_in: bool,
        is_await: bool = false,
        /// The assignment target when nothing is declared; `pattern` is unused then.
        target: ?*Expr = null,
    },
    switch_stmt: struct {
        discriminant: *Expr,
        cases: []SwitchCase,
    },
    break_stmt: ?[]const u8,
    continue_stmt: ?[]const u8,
    labeled: struct {
        label: []const u8,
        body: *Stmt,
    },
    return_stmt: ?*Expr,
    throw_stmt: *Expr,
    with_stmt: struct {
        object: *Expr,
        body: *Stmt,
    },
    try_stmt: struct {
        block: []*Stmt,
        catch_param: ?*Pattern,
        catch_block: ?[]*Stmt,
        finally_block: ?[]*Stmt,
    },
    func_decl: *Func,
    class_decl: *Class,
    /// The value of `export default`, unless that is a declaration.
    export_default: *Expr,
};

pub const UnaryOp = enum {
    neg,
    pos,
    log_not,
    bit_not,
    typeof_op,
    void_op,
    delete_op,
};

pub const BinaryOp = enum {
    add,
    sub,
    mul,
    div,
    mod,
    pow,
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
    log_and,
    log_or,
    nullish,
    in_op,
    instanceof_op,
};

pub const AssignOp = enum {
    assign,
    add_assign,
    sub_assign,
    mul_assign,
    div_assign,
    mod_assign,
    pow_assign,
    bit_and_assign,
    bit_or_assign,
    bit_xor_assign,
    shl_assign,
    shr_assign,
    ushr_assign,
    and_assign,
    or_assign,
    nullish_assign,
};

pub const ArrayElem = struct {
    expr: *Expr,
    is_spread: bool = false,
};

pub const ObjectProp = union(enum) {
    key_val: struct {
        key_expr: *Expr,
        val: *Expr,
    },
    method: struct {
        key_expr: *Expr,
        func: *Func,
        kind: enum { method, getter, setter },
    },
    /// `__proto__: value`
    proto: *Expr,
    /// Another one, which only a destructuring pattern can have.
    proto_again: *Expr,
    shorthand_default: struct {
        name: []const u8,
        default_val: *Expr,
    },
    spread: *Expr,
};

/// What the code around a direct `eval` lets the evaluated code use, and how it is called.
pub const EvalSite = packed struct(u32) {
    arg_count: u24 = 0,
    /// The arguments are in one array.
    has_spread: bool = false,
    is_strict: bool = false,
    new_target: bool = false,
    super_property: bool = false,
    super_call: bool = false,
    no_arguments: bool = false,
    /// `this` is not known before `super()` returns.
    is_derived: bool = false,
    /// Names can stand for properties of the object of a `with` statement.
    in_with: bool = false,
};

pub const Expr = union(enum) {
    number: f64,
    bigint: []const u8,
    string: []const u8,
    /// One or two arguments, and whether it is `import.source` or `import.defer`.
    import_call: struct { args: []ArrayElem, has_phase: bool },
    import_meta,
    regex_lit: struct {
        pattern: []const u8,
        flags: []const u8,
    },
    bool_lit: bool,
    null_lit,
    this_expr,
    super_expr,
    ident: []const u8,
    template: struct {
        quasis: [][]const u8,
        exprs: []*Expr,
    },
    array_lit: []ArrayElem,
    object_lit: []ObjectProp,
    unary: struct {
        op: UnaryOp,
        operand: *Expr,
    },
    update: struct {
        is_inc: bool,
        is_prefix: bool,
        target: *Expr,
    },
    binary: struct {
        op: BinaryOp,
        left: *Expr,
        right: *Expr,
    },
    assign: struct {
        op: AssignOp,
        left: *Expr,
        right: *Expr,
        /// The variable is in parentheses, so a function does not get its name.
        in_parens: bool = false,
    },
    ternary: struct {
        cond: *Expr,
        then_expr: *Expr,
        else_expr: *Expr,
    },
    member: struct {
        object: *Expr,
        property: *Expr,
        computed: bool,
        optional: bool,
    },
    call: struct {
        callee: *Expr,
        args: []ArrayElem,
        optional: bool,
        is_new: bool,
        /// Set for `eval(...)`.
        eval_site: ?EvalSite = null,
    },
    func_expr: *Func,
    /// `#name`, as the key of a member or on the left of `in`.
    private_name: []const u8,
    new_target,
    tagged: struct {
        tag: *Expr,
        cooked: []?[]const u8,
        raw: [][]const u8,
        exprs: []*Expr,
    },
    yield_expr: struct {
        value: ?*Expr,
        is_delegate: bool,
    },
    await_expr: *Expr,
    elision,
    class_expr: *Class,
    sequence: []*Expr,
};

pub const Program = struct {
    arena: std.heap.ArenaAllocator,
    stmts: []*Stmt,
    is_strict: bool = false,
    var_names: []const []const u8 = &.{},
    /// Private names that the code around an `eval` has to declare.
    private_uses: []const []const u8 = &.{},
    /// Belongs to the caller of `parse`.
    source: []const u8,
    /// Set for a module.
    module: ?*const entries.Entries = null,

    pub fn deinit(self: *Program) void {
        self.arena.deinit();
        self.* = undefined;
    }
};
