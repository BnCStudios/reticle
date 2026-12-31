const std = @import("std");
const ast = @import("../ast.zig");
const bytecode = @import("../bytecode.zig");
const compiler = @import("../compiler.zig");
const modules = @import("modules.zig");
const names_mod = @import("names.zig");
const patterns = @import("patterns.zig");
const using = @import("using.zig");

const Compiler = compiler.Compiler;
const Error = compiler.Error;
const Names = names_mod.Names;
const OpCode = bytecode.OpCode;

pub fn defineOp(kind: ast.VarKind) OpCode {
    return switch (kind) {
        .let_kind => .define_let,
        .const_kind, .using_kind, .await_using_kind => .define_const,
        .var_kind, .param_kind => .define_var,
    };
}

pub fn compileStmts(self: *Compiler, cidx: u32, stmts: []*ast.Stmt) Error!void {
    var names: Names = .empty;
    for (stmts) |st| try self.addLexicalNames(&names, st);
    const cb = &self.chunks.items[cidx];
    // The start of a script declares everything at once.
    if (!cb.is_script or cb.depths.env > 0) {
        try self.declareLets(cidx, names);
        // Hoist function declarations first.
        for (stmts) |st| if (st.* == .func_decl) try self.compileFuncDecl(cidx, st.func_decl);
    }

    const region = try using.beginFor(self, cidx, stmts);
    for (stmts) |st| {
        if (st.* != .func_decl) try compileStmt(self, cidx, st);
    }
    if (region) |r| try using.end(self, cidx, r);
}

pub fn compileStmt(self: *Compiler, cidx: u32, stmt: *const ast.Stmt) Error!void {
    try self.checkStack();
    const labels = try self.takeLabels();
    switch (stmt.*) {
        .empty => {},
        .expr_stmt => |e| {
            try self.compileExpr(cidx, e);
            try self.emit(cidx, if (self.chunks.items[cidx].keeps_value) .set_completion else .pop, 0);
        },
        .labeled => |ls| {
            for (labels) |l| if (std.mem.eql(u8, l, ls.label)) return error.CompileError;
            for (self.chunks.items[cidx].loops.items) |ctx| {
                for (ctx.labels) |l| if (std.mem.eql(u8, l, ls.label)) return error.CompileError;
            }
            try self.pending_labels.appendSlice(self.alloc, labels);
            try self.pending_labels.append(self.alloc, ls.label);
            switch (ls.body.*) {
                .labeled, .while_stmt, .do_while_stmt, .for_stmt, .for_of_stmt => try compileStmt(self, cidx, ls.body),
                else => {
                    try self.pushLoop(cidx, .block, try self.takeLabels());
                    try compileStmt(self, cidx, ls.body);
                    const end = self.currentIp(cidx);
                    self.popLoop(cidx, end, end);
                },
            }
        },
        .block => |stmts| {
            const declares = for (stmts) |st| switch (st.*) {
                .func_decl, .class_decl, .labeled => break true,
                .var_decl => |vd| if (vd.kind != .var_kind) break true,
                else => {},
            } else false;
            if (declares) try self.emitPushEnv(cidx);
            try self.compileStmts(cidx, stmts);
            if (declares) try self.emitPopEnv(cidx);
        },
        .var_decl => |vd| {
            for (vd.decls) |d| {
                if (d.init != null and vd.kind == .var_kind and d.pattern.* == .ident) {
                    const ni = try self.beginStore(cidx, d.pattern.ident, false);
                    try self.compileNamed(cidx, d.init.?, d.pattern.ident);
                    try self.endStore(cidx, ni);
                    try self.emit(cidx, .pop, 0);
                    continue;
                }
                if (d.init) |ie| {
                    try self.compileNamed(cidx, ie, patterns.patternName(d.pattern));
                } else if (vd.kind == .var_kind) {
                    continue;
                } else {
                    try self.emit(cidx, .push_undef, 0);
                }
                if (vd.kind.isUsing()) try using.add(self, cidx, vd.kind);
                try self.compilePatternBind(cidx, d.pattern, vd.kind);
            }
        },
        .if_stmt => {
            var end_jumps: std.ArrayList(usize) = .empty;
            defer end_jumps.deinit(self.alloc);
            var next = stmt;
            // Each `else if` of a chain is the only statement in the `else` before it.
            while (true) {
                const is = &next.if_stmt;
                try self.clearCompletion(cidx);
                try self.compileExpr(cidx, is.cond);
                const else_jmp = try self.emitJump(cidx, .jump_if_false);
                try compileStmt(self, cidx, is.then_branch);
                if (is.else_branch != null) try end_jumps.append(self.alloc, try self.emitJump(cidx, .jump));
                self.patchJump(cidx, else_jmp);
                next = is.else_branch orelse break;
                if (next.* == .if_stmt) continue;
                try compileStmt(self, cidx, next);
                break;
            }
            for (end_jumps.items) |jump| self.patchJump(cidx, jump);
        },
        .while_stmt => |ws| {
            try self.clearCompletion(cidx);
            try self.pushLoop(cidx, .loop, labels);
            const loop_start = self.currentIp(cidx);
            try self.compileExpr(cidx, ws.cond);
            const exit_jmp = try self.emitJump(cidx, .jump_if_false);
            try compileStmt(self, cidx, ws.body);
            try self.emit(cidx, .jump, loop_start);
            self.patchJump(cidx, exit_jmp);
            const loop_end = self.currentIp(cidx);
            self.popLoop(cidx, loop_end, loop_start);
        },
        .do_while_stmt => |dw| {
            try self.clearCompletion(cidx);
            try self.pushLoop(cidx, .loop, labels);
            const loop_start = self.currentIp(cidx);
            try compileStmt(self, cidx, dw.body);
            const cond_ip = self.currentIp(cidx);
            try self.compileExpr(cidx, dw.cond);
            try self.emit(cidx, .jump_if_true, loop_start);
            const loop_end = self.currentIp(cidx);
            self.popLoop(cidx, loop_end, cond_ip);
        },
        .for_stmt => |fs| {
            try self.emitPushEnv(cidx);
            var region: ?using.Region = null;
            if (fs.init) |init_st| {
                var names: Names = .empty;
                try self.addLexicalNames(&names, init_st);
                try self.declareLets(cidx, names);
                region = try using.beginFor(self, cidx, &.{init_st});
                try compileStmt(self, cidx, init_st);
                // Closures in it keep the variables from before the first round.
                if (fs.has_closures and names.items.len > 0) try self.emit(cidx, .clone_env, 0);
            }
            try self.clearCompletion(cidx);
            try self.pushLoop(cidx, .loop, labels);
            const cond_ip = self.currentIp(cidx);
            var exit_jmp: ?usize = null;
            if (fs.cond) |cond_e| {
                try self.compileExpr(cidx, cond_e);
                exit_jmp = try self.emitJump(cidx, .jump_if_false);
            }
            try compileStmt(self, cidx, fs.body);
            const update_ip = self.currentIp(cidx);
            if (fs.has_closures) try self.emit(cidx, .clone_env, 0);
            if (fs.update) |upd_e| {
                try self.compileExpr(cidx, upd_e);
                try self.emit(cidx, .pop, 0);
            }
            try self.emit(cidx, .jump, cond_ip);
            if (exit_jmp) |ej| self.patchJump(cidx, ej);
            const loop_end = self.currentIp(cidx);
            self.popLoop(cidx, loop_end, update_ip);
            if (region) |r| try using.end(self, cidx, r);
            try self.emitPopEnv(cidx);
        },
        .for_of_stmt => |fo| {
            try self.clearCompletion(cidx);
            if (fo.is_await) {
                try self.emitPushEnv(cidx);
                try declareLoopNames(self, cidx, fo.pattern, fo.kind);
                try self.compileExpr(cidx, fo.iter);
                const outside = self.chunks.items[cidx].depths;
                try self.emit(cidx, .iter_async_init, 0);
                self.chunks.items[cidx].depths.handlers += 1;
                const handler = try self.emitJump(cidx, .push_finally);
                {
                    const cb = &self.chunks.items[cidx];
                    cb.depths.slots += 2;
                    try cb.finally_stack.append(self.alloc, .{
                        .stmts = null,
                        .depths = .{ .env = outside.env, .handlers = outside.handlers, .slots = cb.depths.slots },
                        .loop_count = cb.loops.items.len,
                        .is_async = true,
                    });
                }
                try self.pushLoop(cidx, .loop, labels);
                const loop_start = self.currentIp(cidx);
                try self.emit(cidx, .iter_async_next, 0);
                try self.emit(cidx, .await_op, 0);
                const done_jmp = try self.emitJump(cidx, .iter_async_check);
                try compileRound(self, cidx, fo);
                try self.emit(cidx, .jump, loop_start);
                self.patchJump(cidx, done_jmp);
                const loop_end = self.currentIp(cidx);
                self.popLoop(cidx, loop_end, loop_start);
                _ = self.chunks.items[cidx].finally_stack.pop();
                try self.endAsyncIterator(cidx, handler);
                self.chunks.items[cidx].depths.slots -= 2;
                try self.emitPopEnv(cidx);
            } else {
                try self.emitPushEnv(cidx);
                try declareLoopNames(self, cidx, fo.pattern, fo.kind);
                try self.compileExpr(cidx, fo.iter);
                var handler: usize = undefined;
                if (fo.is_in) try self.emit(cidx, .iter_keys, 0);
                const outside = self.chunks.items[cidx].depths;
                if (!fo.is_in) handler = try self.beginIterator(cidx);
                {
                    const cb = &self.chunks.items[cidx];
                    cb.depths.slots += 2;
                    // A `return` or a jump further out also closes the iterator.
                    if (!fo.is_in) try cb.finally_stack.append(self.alloc, .{
                        .stmts = null,
                        .depths = .{ .env = outside.env, .handlers = outside.handlers, .slots = cb.depths.slots },
                        .loop_count = cb.loops.items.len,
                    });
                }
                try self.pushLoop(cidx, .loop, labels);
                const loop_start = self.currentIp(cidx);
                const done_jmp = try self.emitJump(cidx, if (fo.is_in) .keys_next else .iter_next);
                try compileRound(self, cidx, fo);
                try self.emit(cidx, .jump, loop_start);
                self.patchJump(cidx, done_jmp);
                const loop_end = self.currentIp(cidx);
                self.popLoop(cidx, loop_end, loop_start);
                if (fo.is_in) {
                    try self.emit(cidx, .pop, 0);
                    try self.emit(cidx, .pop, 0);
                } else {
                    _ = self.chunks.items[cidx].finally_stack.pop();
                    try self.endIterator(cidx, handler);
                }
                self.chunks.items[cidx].depths.slots -= 2;
                try self.emitPopEnv(cidx);
            }
        },
        .switch_stmt => |sw| {
            try self.clearCompletion(cidx);
            try self.compileExpr(cidx, sw.discriminant);
            self.chunks.items[cidx].depths.slots += 1;
            try self.pushLoop(cidx, .switch_stmt, labels);
            // The cases share one block.
            try self.emitPushEnv(cidx);

            var names: Names = .empty;
            for (sw.cases) |c| for (c.body) |bs| try self.addLexicalNames(&names, bs);
            try self.declareLets(cidx, names);
            for (sw.cases) |c| for (c.body) |bs| {
                if (bs.* == .func_decl) try self.compileFuncDecl(cidx, bs.func_decl);
            };
            var case_jmps = try self.alloc.alloc(usize, sw.cases.len);
            var default_idx: ?usize = null;

            for (sw.cases, 0..) |c, i| {
                if (c.test_expr) |te| {
                    try self.emit(cidx, .dup, 0);
                    try self.compileExpr(cidx, te);
                    try self.emit(cidx, .strict_eq, 0);
                    case_jmps[i] = try self.emitJump(cidx, .jump_if_true);
                } else {
                    default_idx = i;
                    case_jmps[i] = 0;
                }
            }
            const no_match_jmp = try self.emitJump(cidx, .jump);

            for (sw.cases, 0..) |c, i| {
                if (c.test_expr != null) {
                    self.patchJump(cidx, case_jmps[i]);
                } else {
                    self.patchJump(cidx, no_match_jmp);
                }
                for (c.body) |bs| {
                    if (bs.* != .func_decl) try compileStmt(self, cidx, bs);
                }
            }
            if (default_idx == null) {
                self.patchJump(cidx, no_match_jmp);
            }

            try self.emitPopEnv(cidx);
            const end_ip = self.currentIp(cidx);
            self.popLoop(cidx, end_ip, end_ip);
            try self.emit(cidx, .pop, 0); // pop discriminant
            self.chunks.items[cidx].depths.slots -= 1;
        },
        .break_stmt => |label| {
            const i = try self.findJumpTarget(cidx, label, false);
            const pos = try self.emitLoopJump(cidx, i);
            try self.chunks.items[cidx].loops.items[i].breaks.append(self.alloc, pos);
        },
        .continue_stmt => |label| {
            const i = try self.findJumpTarget(cidx, label, true);
            const pos = try self.emitLoopJump(cidx, i);
            try self.chunks.items[cidx].loops.items[i].continues.append(self.alloc, pos);
        },
        .return_stmt => |val_opt| {
            if (val_opt) |ve| {
                try self.compileExpr(cidx, ve);
                if (self.chunks.items[cidx].awaits_returned) try self.emit(cidx, .await_op, 0);
            } else {
                try self.emit(cidx, .push_undef, 0);
            }
            const saved = self.chunks.items[cidx].depths;
            self.chunks.items[cidx].depths.slots += 1;
            try self.emitFinallyBlocks(cidx, 0);
            self.chunks.items[cidx].depths = saved;
            try self.emit(cidx, if (self.chunks.items[cidx].is_derived_ctor) .ret_derived else .ret, 0);
        },
        .throw_stmt => |te| {
            try self.compileExpr(cidx, te);
            try self.emit(cidx, .throw_op, 0);
        },
        .with_stmt => |ws| {
            try self.clearCompletion(cidx);
            try self.compileExpr(cidx, ws.object);
            const was_in_with = self.chunks.items[cidx].in_with;
            self.chunks.items[cidx].in_with = true;
            self.chunks.items[cidx].depths.env += 1;
            try self.emit(cidx, .push_with_env, 0);
            try compileStmt(self, cidx, ws.body);
            try self.emitPopEnv(cidx);
            self.chunks.items[cidx].in_with = was_in_with;
        },
        .try_stmt => |ts| {
            try self.clearCompletion(cidx);
            const finally_block = ts.finally_block orelse {
                try compileTryCatch(self, cidx, ts.block, ts.catch_param, ts.catch_block.?);
                return;
            };
            // An outer handler runs the block when anything inside throws. Every
            // `return`, `break` and `continue` that leaves carries its own copy.
            const cb = &self.chunks.items[cidx];
            try cb.finally_stack.append(self.alloc, .{
                .stmts = finally_block,
                .depths = cb.depths,
                .loop_count = cb.loops.items.len,
            });
            self.chunks.items[cidx].depths.handlers += 1;
            const outer_catch = try self.emitJump(cidx, .push_finally);
            if (ts.catch_block) |catch_stmts| {
                try compileTryCatch(self, cidx, ts.block, ts.catch_param, catch_stmts);
            } else {
                try self.emitPushEnv(cidx);
                try self.compileStmts(cidx, ts.block);
                try self.emitPopEnv(cidx);
            }
            _ = self.chunks.items[cidx].finally_stack.pop();
            try self.emitPopTry(cidx);
            try self.compileFinallyBlock(cidx, finally_block);
            const done_fin = try self.emitJump(cidx, .jump);

            self.patchJump(cidx, outer_catch);
            try self.emit(cidx, .get_caught, 0);
            self.chunks.items[cidx].depths.slots += 1;
            try self.compileFinallyBlock(cidx, finally_block);
            try self.emit(cidx, .throw_op, 0);
            self.chunks.items[cidx].depths.slots -= 1;

            self.patchJump(cidx, done_fin);
        },
        // Under an `if` or behind a label, so that a condition can leave it out.
        .func_decl => |func| {
            try self.compileFuncDecl(cidx, func);
            try self.chunks.items[cidx].late_functions.append(self.alloc, self.currentIp(cidx) - 1);
        },
        .export_default => |expr| try modules.compileDefault(self, cidx, expr),
        .class_decl => |class| {
            try self.compileClassDef(cidx, class, class.name.?);
            try self.emit(cidx, .define_let, try self.addStringConst(cidx, class.name.?));
        },
    }
}

/// The iterated expression sees the variables of the loop, but cannot use them.
fn declareLoopNames(self: *Compiler, cidx: u32, pattern: *const ast.Pattern, kind: ?ast.VarKind) Error!void {
    const k = kind orelse return;
    if (k == .var_kind) return;
    var names: Names = .empty;
    try self.addPatternNames(&names, pattern);
    try self.declareLets(cidx, names);
}

/// A round of a loop, whose value is on top of the stack.
fn compileRound(self: *Compiler, cidx: u32, loop: anytype) Error!void {
    try self.emitPushEnv(cidx);
    const kind = loop.kind orelse .var_kind;
    const region = if (kind.isUsing()) try using.beginWith(self, cidx, kind) else null;
    try compileLoopTarget(self, cidx, loop.pattern, loop.kind, loop.target);
    try compileStmt(self, cidx, loop.body);
    if (region) |r| try using.end(self, cidx, r);
    try self.emitPopEnv(cidx);
}

/// Give the value on top of the stack to the variables of a `for` round.
fn compileLoopTarget(self: *Compiler, cidx: u32, pattern: *const ast.Pattern, kind: ?ast.VarKind, target: ?*const ast.Expr) Error!void {
    if (target) |expr| return try self.compileExprDestructureAssign(cidx, expr);
    try self.compilePatternBind(cidx, pattern, kind);
}

fn compileTryCatch(self: *Compiler, cidx: u32, block: []*ast.Stmt, param: ?*const ast.Pattern, catch_stmts: []*ast.Stmt) Error!void {
    const catch_jmp = try self.emitPushTry(cidx);
    try self.emitPushEnv(cidx);
    try self.compileStmts(cidx, block);
    try self.emitPopEnv(cidx);
    try self.emitPopTry(cidx);
    const skip_catch = try self.emitJump(cidx, .jump);

    self.patchJump(cidx, catch_jmp);
    try self.clearCompletion(cidx);
    try self.emitPushEnv(cidx);
    if (param) |pat| {
        try self.emit(cidx, .get_caught, 0);
        try self.compilePatternBind(cidx, pat, if (pat.* == .ident) .param_kind else .let_kind);
        try self.emitPushEnv(cidx);
    }
    try self.compileStmts(cidx, catch_stmts);
    if (param != null) try self.emitPopEnv(cidx);
    try self.emitPopEnv(cidx);
    self.patchJump(cidx, skip_catch);
}
