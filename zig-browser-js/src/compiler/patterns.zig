const ast = @import("../ast.zig");
const compiler = @import("../compiler.zig");
const names_mod = @import("names.zig");
const statements = @import("statements.zig");

const Compiler = compiler.Compiler;
const Error = compiler.Error;
const destructure_name = names_mod.destructure_name;
const rest_keys_name = names_mod.rest_keys_name;

pub fn patternName(pat: *const ast.Pattern) ?[]const u8 {
    return if (pat.* == .ident) pat.ident else null;
}

/// Replace an undefined value on top of the stack by the default, if there is one.
pub fn compileDefault(self: *Compiler, cidx: u32, default_val: ?*const ast.Expr, name: ?[]const u8) Error!void {
    const def_e = default_val orelse return;
    try self.emit(cidx, .dup, 0);
    const skip = try self.emitJump(cidx, .jump_if_not_undef);
    try self.emit(cidx, .pop, 0);
    try self.compileNamed(cidx, def_e, name);
    self.patchJump(cidx, skip);
}

/// Start using the two slots on top of the stack as an iterator. Returns the
/// jump to pass to `endIterator`.
pub fn beginIterator(self: *Compiler, cidx: u32) Error!usize {
    try self.emit(cidx, .iter_open, 0);
    self.chunks.items[cidx].depths.handlers += 1;
    return try self.emitJump(cidx, .push_finally);
}

/// Close the iterator, also when something in between threw.
pub fn endIterator(self: *Compiler, cidx: u32, handler: usize) Error!void {
    try self.emitPopTry(cidx);
    try self.emit(cidx, .iter_close, 0);
    const done = try self.emitJump(cidx, .jump);
    self.patchJump(cidx, handler);
    try self.emit(cidx, .get_caught, 0);
    try self.emit(cidx, .iter_abort, 0);
    try self.emit(cidx, .throw_op, 0);
    self.patchJump(cidx, done);
}

/// `endIterator` for an async iterator, which is waited for.
pub fn endAsyncIterator(self: *Compiler, cidx: u32, handler: usize) Error!void {
    try self.emitPopTry(cidx);
    try closeAsyncIterator(self, cidx, 0);
    try self.emit(cidx, .pop, 0);
    try self.emit(cidx, .pop, 0);
    const done = try self.emitJump(cidx, .jump);
    self.patchJump(cidx, handler);
    try self.emit(cidx, .get_caught, 0);
    const failed = try self.emitJump(cidx, .push_finally);
    try closeAsyncIterator(self, cidx, 1);
    try self.emit(cidx, .pop_try, 0);
    try self.emit(cidx, .throw_op, 0);
    self.patchJump(cidx, failed);
    try self.emit(cidx, .get_caught, 0);
    try self.emit(cidx, .iter_first_error, 0);
    try self.emit(cidx, .throw_op, 0);
    self.patchJump(cidx, done);
}

/// Close the iterator below `above` slots, which stay.
pub fn closeAsyncIterator(self: *Compiler, cidx: u32, above: u32) Error!void {
    try self.emit(cidx, .iter_async_close, above);
    const not_called = try self.emitJump(cidx, .jump_if_false);
    try self.emit(cidx, .await_op, 0);
    try self.emit(cidx, .iter_async_closed, 0);
    self.patchJump(cidx, not_called);
    try self.emit(cidx, .pop, 0);
}

/// Whether binding `pat` evaluates an expression.
pub fn hasExpression(pat: *const ast.Pattern) bool {
    switch (pat.*) {
        .ident => return false,
        .array => |a| for (a.elems) |elem| {
            if (elem.default_val != null) return true;
            if (elem.pattern) |p| if (hasExpression(p)) return true;
        },
        .object => |o| for (o.props) |prop| {
            if (prop.default_val != null or prop.key_expr != null or hasExpression(prop.pattern)) return true;
        },
    }
    return false;
}

// Inside `with`, the target of a value is found before the value is: getting
// it can change what the object has. The found object is then below the value.

/// Find the variable that a value will go to. Null if that needs no search.
fn findTarget(self: *Compiler, cidx: u32, name: ?[]const u8) Error!?u32 {
    if (name == null or !self.chunks.items[cidx].in_with) return null;
    return try self.beginStore(cidx, name.?, false);
}

/// Likewise, with the object and the key of the value on the stack.
fn findKeyedTarget(self: *Compiler, cidx: u32, name: ?[]const u8, is_computed: bool) Error!?u32 {
    if (name == null or !self.chunks.items[cidx].in_with) return null;
    if (is_computed) try self.emit(cidx, .to_prop_key, 0);
    const found = try self.beginStore(cidx, name.?, false);
    // stack: [object, key, found] -> [found, object, key]
    try self.emit(cidx, .tuck3, 0);
    try self.emit(cidx, .pop, 0);
    return found;
}

/// Likewise, for the rest of the object on top of the stack.
fn findRestTarget(self: *Compiler, cidx: u32, name: ?[]const u8) Error!?u32 {
    const found = try findTarget(self, cidx, name) orelse return null;
    try self.emit(cidx, .swap, 0);
    return found;
}

fn bindPattern(self: *Compiler, cidx: u32, pat: *const ast.Pattern, kind: ?ast.VarKind, found: ?u32) Error!void {
    if (found) |ni| try names_mod.storeFound(self, cidx, ni) else try self.compilePatternBind(cidx, pat, kind);
}

fn assignTarget(self: *Compiler, cidx: u32, target: *const ast.Expr, found: ?u32) Error!void {
    if (found) |ni| try names_mod.storeFound(self, cidx, ni) else try self.compileExprDestructureAssign(cidx, target);
}

/// Assign to a target that can have a default value.
fn assignElement(self: *Compiler, cidx: u32, target: *const ast.Expr, found: ?u32) Error!void {
    if (target.* != .assign) return try assignTarget(self, cidx, target, found);
    if (target.assign.op != .assign) return error.CompileError;
    try self.compileDefault(cidx, target.assign.right, targetName(target));
    try assignTarget(self, cidx, target.assign.left, found);
}

/// The variable that is assigned to, if it is one.
fn targetName(target: *const ast.Expr) ?[]const u8 {
    return switch (target.*) {
        .ident => |name| name,
        .assign => |a| if (a.left.* == .ident) a.left.ident else null,
        else => null,
    };
}

/// Consumes top-of-stack value and binds (if `kind != null`) or assigns (if `kind == null`) to `pat`.
pub fn compilePatternBind(self: *Compiler, cidx: u32, pat: *const ast.Pattern, kind: ?ast.VarKind) Error!void {
    const finds = kind == null or kind == .var_kind;
    switch (pat.*) {
        .ident => |name| {
            if (!finds) {
                try self.emit(cidx, statements.defineOp(kind.?), try self.addStringConst(cidx, name));
            } else {
                // The function declared it when it started.
                try self.storeTop(cidx, name);
            }
        },
        .array => |arr_pat| {
            const handler = try self.beginIterator(cidx);
            for (arr_pat.elems) |elem| {
                const name = if (finds and elem.pattern != null) patternName(elem.pattern.?) else null;
                const found = try findTarget(self, cidx, name);
                try self.emit(cidx, if (elem.is_rest) .iter_rest else .iter_step, @intFromBool(found != null));
                if (elem.pattern) |p| {
                    try self.compileDefault(cidx, elem.default_val, patternName(p));
                    try bindPattern(self, cidx, p, kind, found);
                } else {
                    try self.emit(cidx, .pop, 0);
                }
            }
            try self.endIterator(cidx, handler);
        },
        .object => |obj_pat| {
            try self.emit(cidx, .require_object, 0);
            var has_rest = false;
            for (obj_pat.props) |prop| {
                if (prop.is_rest) {
                    has_rest = true;
                    break;
                }
            }
            var rest_keys_sym: u32 = 0;
            if (has_rest) {
                const rk_name = try self.tempName(rest_keys_name);
                try self.emit(cidx, .make_array, 0);
                rest_keys_sym = try self.addStringConst(cidx, rk_name);
                try self.emit(cidx, .define_let, rest_keys_sym);
            }
            for (obj_pat.props) |prop| {
                try self.emit(cidx, .dup, 0);
                const name = if (finds) patternName(prop.pattern) else null;
                if (prop.is_rest) {
                    const found = try findRestTarget(self, cidx, name);
                    try self.emit(cidx, .get_var, rest_keys_sym);
                    try self.emit(cidx, .object_rest, 0);
                    try bindPattern(self, cidx, prop.pattern, kind, found);
                    break;
                }
                if (prop.key_expr) |ke| {
                    try self.compileExpr(cidx, ke);
                } else {
                    const kc = try self.addStringConst(cidx, prop.key);
                    try self.emit(cidx, .push_const, kc);
                }
                if (has_rest) {
                    try self.emit(cidx, .to_prop_key, 0);
                    // Record the excluded key without losing [obj, key].
                    try self.emit(cidx, .dup, 0);
                    try self.emit(cidx, .get_var, rest_keys_sym);
                    try self.emit(cidx, .swap, 0);
                    try self.emit(cidx, .array_push, 0);
                    try self.emit(cidx, .pop, 0);
                }
                const found = try findKeyedTarget(self, cidx, name, prop.key_expr != null and !has_rest);
                try self.emit(cidx, .get_prop, 0);
                try self.compileDefault(cidx, prop.default_val, patternName(prop.pattern));
                try bindPattern(self, cidx, prop.pattern, kind, found);
            }
            try self.emit(cidx, .pop, 0);
        },
    }
}

/// Consumes top-of-stack value and assigns it into a destructuring assignment target expression.
pub fn compileExprDestructureAssign(self: *Compiler, cidx: u32, target: *const ast.Expr) Error!void {
    switch (target.*) {
        .ident => |name| try self.storeTop(cidx, name),
        .member => |m| {
            try self.emitPushEnv(cidx);
            const tmp_sym = try self.addStringConst(cidx, destructure_name);
            try self.emit(cidx, .define_let, tmp_sym);
            try self.compileExpr(cidx, m.object);
            try self.compileExpr(cidx, m.property);
            try self.emit(cidx, .get_var, tmp_sym);
            try self.emit(cidx, .set_prop, self.strictFlag(cidx));
            try self.emit(cidx, .pop, 0);
            try self.emitPopEnv(cidx);
        },
        .array_lit => |elems| {
            const handler = try self.beginIterator(cidx);
            for (elems) |el| {
                const found = try findTarget(self, cidx, targetName(el.expr));
                try self.emit(cidx, if (el.is_spread) .iter_rest else .iter_step, @intFromBool(found != null));
                if (el.expr.* == .elision) {
                    try self.emit(cidx, .pop, 0);
                } else {
                    try assignElement(self, cidx, el.expr, found);
                }
            }
            try self.endIterator(cidx, handler);
        },
        .object_lit => |props| {
            try self.emit(cidx, .require_object, 0);
            var has_rest = false;
            for (props) |p| {
                if (p == .spread) {
                    has_rest = true;
                    break;
                }
            }
            var rest_keys_sym: u32 = 0;
            if (has_rest) {
                try self.emitPushEnv(cidx);
                try self.emit(cidx, .make_array, 0);
                rest_keys_sym = try self.addStringConst(cidx, rest_keys_name);
                try self.emit(cidx, .define_let, rest_keys_sym);
            }
            for (props) |p| {
                switch (p) {
                    .shorthand_default => |sd| {
                        try self.emit(cidx, .dup, 0);
                        const kc = try self.addStringConst(cidx, sd.name);
                        try self.emit(cidx, .push_const, kc);
                        if (has_rest) {
                            try self.emit(cidx, .dup, 0);
                            try self.emit(cidx, .get_var, rest_keys_sym);
                            try self.emit(cidx, .swap, 0);
                            try self.emit(cidx, .array_push, 0);
                            try self.emit(cidx, .pop, 0);
                        }
                        const found = try findKeyedTarget(self, cidx, sd.name, false);
                        try self.emit(cidx, .get_prop, 0);
                        try self.compileDefault(cidx, sd.default_val, sd.name);
                        if (found) |ni| try names_mod.storeFound(self, cidx, ni) else try self.storeTop(cidx, sd.name);
                    },
                    .method => return error.CompileError,
                    .proto, .proto_again => |val| {
                        try self.emit(cidx, .dup, 0);
                        try self.emit(cidx, .push_const, try self.addStringConst(cidx, "__proto__"));
                        if (has_rest) {
                            try self.emit(cidx, .dup, 0);
                            try self.emit(cidx, .get_var, rest_keys_sym);
                            try self.emit(cidx, .swap, 0);
                            try self.emit(cidx, .array_push, 0);
                            try self.emit(cidx, .pop, 0);
                        }
                        const found = try findKeyedTarget(self, cidx, targetName(val), false);
                        try self.emit(cidx, .get_prop, 0);
                        try assignElement(self, cidx, val, found);
                    },
                    .key_val => |kv| {
                        try self.emit(cidx, .dup, 0);
                        try self.compileExpr(cidx, kv.key_expr);
                        if (has_rest) {
                            try self.emit(cidx, .to_prop_key, 0);
                            try self.emit(cidx, .dup, 0);
                            try self.emit(cidx, .get_var, rest_keys_sym);
                            try self.emit(cidx, .swap, 0);
                            try self.emit(cidx, .array_push, 0);
                            try self.emit(cidx, .pop, 0);
                        }
                        const found = try findKeyedTarget(self, cidx, targetName(kv.val), kv.key_expr.* != .string and !has_rest);
                        try self.emit(cidx, .get_prop, 0);
                        try assignElement(self, cidx, kv.val, found);
                    },
                    .spread => |se| {
                        try self.emit(cidx, .dup, 0);
                        const found = try findRestTarget(self, cidx, targetName(se));
                        try self.emit(cidx, .get_var, rest_keys_sym);
                        try self.emit(cidx, .object_rest, 0);
                        try assignTarget(self, cidx, se, found);
                        break;
                    },
                }
            }
            try self.emit(cidx, .pop, 0);
            if (has_rest) {
                try self.emitPopEnv(cidx);
            }
        },
        else => return error.CompileError,
    }
}
