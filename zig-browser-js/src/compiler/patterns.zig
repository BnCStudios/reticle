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

/// Consumes top-of-stack value and binds (if `kind != null`) or assigns (if `kind == null`) to `pat`.
pub fn compilePatternBind(self: *Compiler, cidx: u32, pat: *const ast.Pattern, kind: ?ast.VarKind) Error!void {
    switch (pat.*) {
        .ident => |name| {
            const ni = try self.addStringConst(cidx, name);
            if (kind != null and kind != .var_kind) {
                try self.emit(cidx, statements.defineOp(kind.?), ni);
            } else {
                // The function declared it when it started.
                try self.emit(cidx, self.setVarOp(cidx), ni);
                try self.emit(cidx, .pop, 0);
            }
        },
        .array => |arr_pat| {
            const handler = try self.beginIterator(cidx);
            for (arr_pat.elems) |elem| {
                try self.emit(cidx, if (elem.is_rest) .iter_rest else .iter_step, 0);
                if (elem.pattern) |p| {
                    try self.compileDefault(cidx, elem.default_val, patternName(p));
                    try self.compilePatternBind(cidx, p, kind);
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
                if (prop.is_rest) {
                    try self.emit(cidx, .get_var, rest_keys_sym);
                    try self.emit(cidx, .object_rest, 0);
                    try self.compilePatternBind(cidx, prop.pattern, kind);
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
                try self.emit(cidx, .get_prop, 0);
                try self.compileDefault(cidx, prop.default_val, patternName(prop.pattern));
                try self.compilePatternBind(cidx, prop.pattern, kind);
            }
            try self.emit(cidx, .pop, 0);
        },
    }
}

/// Consumes top-of-stack value and assigns it into a destructuring assignment target expression.
pub fn compileExprDestructureAssign(self: *Compiler, cidx: u32, target: *const ast.Expr) Error!void {
    switch (target.*) {
        .ident => |name| {
            const ni = try self.addStringConst(cidx, name);
            try self.emit(cidx, self.setVarOp(cidx), ni);
            try self.emit(cidx, .pop, 0);
        },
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
                try self.emit(cidx, if (el.is_spread) .iter_rest else .iter_step, 0);
                if (el.expr.* == .elision) {
                    try self.emit(cidx, .pop, 0);
                } else {
                    try self.compileElementAssign(cidx, el.expr);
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
                        try self.emit(cidx, .get_prop, 0);
                        try self.compileDefault(cidx, sd.default_val, sd.name);
                        try self.emit(cidx, self.setVarOp(cidx), kc);
                        try self.emit(cidx, .pop, 0);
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
                        try self.emit(cidx, .get_prop, 0);
                        try self.compileElementAssign(cidx, val);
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
                        try self.emit(cidx, .get_prop, 0);
                        try self.compileElementAssign(cidx, kv.val);
                    },
                    .spread => |se| {
                        try self.emit(cidx, .dup, 0);
                        try self.emit(cidx, .get_var, rest_keys_sym);
                        try self.emit(cidx, .object_rest, 0);
                        try self.compileExprDestructureAssign(cidx, se);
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
