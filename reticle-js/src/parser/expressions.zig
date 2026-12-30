const std = @import("std");
const ast = @import("../ast.zig");
const lexer = @import("../lexer.zig");
const modules = @import("modules.zig");
const parser = @import("../parser.zig");
const patterns = @import("patterns.zig");

const ArrayElem = ast.ArrayElem;
const AssignOp = ast.AssignOp;
const BinaryOp = ast.BinaryOp;
const Error = parser.Error;
const Expr = ast.Expr;
const Parser = parser.Parser;

pub fn parseExpr(self: *Parser) Error!*Expr {
    const first = try self.parseAssignExpr();
    if (self.peek().kind != .comma) return first;
    var seq: std.ArrayListUnmanaged(*Expr) = .empty;
    try seq.append(self.alloc, first);
    while (self.match(.comma)) {
        try seq.append(self.alloc, try self.parseAssignExpr());
    }
    return try self.newExpr(.{ .sequence = try seq.toOwnedSlice(self.alloc) });
}

fn assignOpFromToken(kind: lexer.TokenKind) ?AssignOp {
    return switch (kind) {
        .eq => .assign,
        .plus_eq => .add_assign,
        .minus_eq => .sub_assign,
        .star_eq => .mul_assign,
        .slash_eq => .div_assign,
        .percent_eq => .mod_assign,
        .star_star_eq => .pow_assign,
        .amp_eq => .bit_and_assign,
        .pipe_eq => .bit_or_assign,
        .caret_eq => .bit_xor_assign,
        .lt_lt_eq => .shl_assign,
        .gt_gt_eq => .shr_assign,
        .gt_gt_gt_eq => .ushr_assign,
        .amp_amp_eq => .and_assign,
        .pipe_pipe_eq => .or_assign,
        .question_question_eq => .nullish_assign,
        else => null,
    };
}

pub fn parseAssignExpr(self: *Parser) Error!*Expr {
    try self.enter();
    defer self.leave();

    // Async arrow functions: `async x => ...` or `async (...) => ...`
    if (self.atWord("async") and !self.peekAt(1).had_newline_before) {
        if (self.peekAt(2).kind == .arrow and self.isBindingName(self.peekAt(1))) {
            _ = self.advance(); // async
            if (self.atWord("await")) return error.InvalidSyntax;
            return try self.parseArrow(true, try self.expectBindingName());
        }
        if (self.peekAt(1).kind == .l_paren and self.isArrowAt(self.pos + 1)) {
            _ = self.advance(); // async
            return try self.parseArrow(true, null);
        }
    }

    // Check `yield` / `yield*` expression inside generator functions.
    if (self.in_generator and self.peek().kind == .ident and std.mem.eql(u8, self.peek().lexeme, "yield")) {
        _ = self.advance(); // yield
        self.suspend_count += 1;
        if (!self.peek().had_newline_before and self.match(.star)) {
            const delegate_e = try self.parseAssignExpr();
            return try self.newExpr(.{ .yield_expr = .{ .value = delegate_e, .is_delegate = true } });
        }
        const nk = self.peek().kind;
        const no_arg = self.peek().had_newline_before or
            nk == .eof or nk == .semicolon or nk == .r_brace or nk == .r_paren or
            nk == .r_bracket or nk == .comma or nk == .colon or nk == .kw_in or nk == .kw_of or
            nk == .template_middle or nk == .template_tail;
        const val_e: ?*Expr = if (no_arg) null else try self.parseAssignExpr();
        return try self.newExpr(.{ .yield_expr = .{ .value = val_e, .is_delegate = false } });
    }

    if (self.peekAt(1).kind == .arrow and self.isBindingName(self.peek())) {
        return try self.parseArrow(false, try self.expectBindingName());
    }
    if (self.peek().kind == .l_paren and self.isArrowAt(self.pos)) return try self.parseArrow(false, null);

    const left = try parseTernary(self);
    const in_parens = self.last_paren == left;
    if (assignOpFromToken(self.peek().kind)) |aop| {
        if (aop == .assign) {
            try self.checkTarget(left);
        } else {
            if (left.* != .ident and left.* != .member) return self.refuse("Invalid left-hand side in assignment{s}", "");
            try self.checkTarget(left);
        }
        _ = self.advance();
        const right = try self.parseAssignExpr();
        return try self.newExpr(.{ .assign = .{ .op = aop, .left = left, .right = right, .in_parens = in_parens } });
    }
    return left;
}

fn parseTernary(self: *Parser) Error!*Expr {
    const cond = try parseBinary(self, 1);
    if (!self.match(.question)) return cond;
    const saved_in = self.no_in;
    self.no_in = false;
    const then_e = try self.parseAssignExpr();
    self.no_in = saved_in;
    _ = try self.expect(.colon);
    const else_e = try self.parseAssignExpr();
    return try self.newExpr(.{
        .ternary = .{ .cond = cond, .then_expr = then_e, .else_expr = else_e },
    });
}

fn binaryInfo(kind: lexer.TokenKind) ?struct { prec: u8, op: BinaryOp, right_assoc: bool } {
    return switch (kind) {
        .question_question => .{ .prec = 1, .op = .nullish, .right_assoc = false },
        .pipe_pipe => .{ .prec = 2, .op = .log_or, .right_assoc = false },
        .amp_amp => .{ .prec = 3, .op = .log_and, .right_assoc = false },
        .pipe => .{ .prec = 4, .op = .bit_or, .right_assoc = false },
        .caret => .{ .prec = 5, .op = .bit_xor, .right_assoc = false },
        .amp => .{ .prec = 6, .op = .bit_and, .right_assoc = false },
        .eq_eq => .{ .prec = 7, .op = .eq, .right_assoc = false },
        .bang_eq => .{ .prec = 7, .op = .neq, .right_assoc = false },
        .eq_eq_eq => .{ .prec = 7, .op = .strict_eq, .right_assoc = false },
        .bang_eq_eq => .{ .prec = 7, .op = .strict_neq, .right_assoc = false },
        .lt => .{ .prec = 8, .op = .lt, .right_assoc = false },
        .lt_eq => .{ .prec = 8, .op = .lte, .right_assoc = false },
        .gt => .{ .prec = 8, .op = .gt, .right_assoc = false },
        .gt_eq => .{ .prec = 8, .op = .gte, .right_assoc = false },
        .kw_in => .{ .prec = 8, .op = .in_op, .right_assoc = false },
        .kw_instanceof => .{ .prec = 8, .op = .instanceof_op, .right_assoc = false },
        .lt_lt => .{ .prec = 9, .op = .shl, .right_assoc = false },
        .gt_gt => .{ .prec = 9, .op = .shr, .right_assoc = false },
        .gt_gt_gt => .{ .prec = 9, .op = .ushr, .right_assoc = false },
        .plus => .{ .prec = 10, .op = .add, .right_assoc = false },
        .minus => .{ .prec = 10, .op = .sub, .right_assoc = false },
        .star => .{ .prec = 11, .op = .mul, .right_assoc = false },
        .slash => .{ .prec = 11, .op = .div, .right_assoc = false },
        .percent => .{ .prec = 11, .op = .mod, .right_assoc = false },
        .star_star => .{ .prec = 12, .op = .pow, .right_assoc = true },
        else => null,
    };
}

fn parseBinary(self: *Parser, min_prec: u8) Error!*Expr {
    var left = try parseUnary(self);
    while (binaryInfo(self.peek().kind)) |info| {
        if (info.prec < min_prec) break;
        if (info.op == .in_op and self.no_in) break;
        if (left.* == .private_name and (info.op != .in_op or min_prec > info.prec)) return error.InvalidSyntax;
        if (info.op == .pow and (left.* == .unary or left.* == .await_expr) and self.last_paren != left) return error.InvalidSyntax;
        if (try mixesNullish(self, info.op, left)) return error.InvalidSyntax;
        _ = self.advance();
        const next_min = if (info.right_assoc) info.prec else info.prec + 1;
        // Only exponentiation can nest to the right without increasing precedence.
        if (info.right_assoc) try self.enter();
        defer if (info.right_assoc) self.leave();
        const right = try parseBinary(self, next_min);
        if (right.* == .private_name) return error.InvalidSyntax;
        if (try mixesNullish(self, info.op, right)) return error.InvalidSyntax;
        left = try self.newExpr(.{ .binary = .{ .op = info.op, .left = left, .right = right } });
    }
    if (left.* == .private_name) return error.InvalidSyntax;
    return left;
}

/// `??` cannot be combined with `||` and `&&` without parentheses.
fn mixesNullish(self: *const Parser, op: BinaryOp, operand: *const Expr) Error!bool {
    if (operand.* != .binary or self.last_paren == operand) return false;
    const inner = operand.binary.op;
    return switch (op) {
        .nullish => inner == .log_and or inner == .log_or,
        .log_and, .log_or => inner == .nullish,
        else => false,
    };
}

fn parseUnary(self: *Parser) Error!*Expr {
    try self.enter();
    defer self.leave();

    switch (self.peek().kind) {
        .minus => {
            _ = self.advance();
            return try self.newExpr(.{ .unary = .{ .op = .neg, .operand = try parseUnary(self) } });
        },
        .plus => {
            _ = self.advance();
            return try self.newExpr(.{ .unary = .{ .op = .pos, .operand = try parseUnary(self) } });
        },
        .bang => {
            _ = self.advance();
            return try self.newExpr(.{ .unary = .{ .op = .log_not, .operand = try parseUnary(self) } });
        },
        .tilde => {
            _ = self.advance();
            return try self.newExpr(.{ .unary = .{ .op = .bit_not, .operand = try parseUnary(self) } });
        },
        .kw_typeof => {
            _ = self.advance();
            return try self.newExpr(.{ .unary = .{ .op = .typeof_op, .operand = try parseUnary(self) } });
        },
        .kw_void => {
            _ = self.advance();
            return try self.newExpr(.{ .unary = .{ .op = .void_op, .operand = try parseUnary(self) } });
        },
        .kw_delete => {
            _ = self.advance();
            const operand = try parseUnary(self);
            if (self.strict and operand.* == .ident) return self.refuse("Delete of an unqualified identifier in strict mode.{s}", "");
            if (operand.* == .member and operand.member.property.* == .private_name) return error.InvalidSyntax;
            return try self.newExpr(.{ .unary = .{ .op = .delete_op, .operand = operand } });
        },
        .plus_plus, .minus_minus => |kind| {
            _ = self.advance();
            const target = try parseUnary(self);
            try checkUpdateTarget(self, target, "prefix");
            return try self.newExpr(.{
                .update = .{ .is_inc = kind == .plus_plus, .is_prefix = true, .target = target },
            });
        },
        .ident => {
            if (self.in_async and self.atWord("await")) {
                _ = self.advance();
                self.suspend_count += 1;
                return try self.newExpr(.{ .await_expr = try parseUnary(self) });
            }
        },
        else => {},
    }

    const expr = try self.parseLeftHandSideExpr();
    if (!self.peek().had_newline_before) {
        if (self.peek().kind == .plus_plus or self.peek().kind == .minus_minus) try checkUpdateTarget(self, expr, "postfix");
        if (self.match(.plus_plus)) {
            return try self.newExpr(.{ .update = .{ .is_inc = true, .is_prefix = false, .target = expr } });
        }
        if (self.match(.minus_minus)) {
            return try self.newExpr(.{ .update = .{ .is_inc = false, .is_prefix = false, .target = expr } });
        }
    }
    return expr;
}

fn checkUpdateTarget(self: *const Parser, target: *const Expr, place: []const u8) Error!void {
    if (target.* != .ident and target.* != .member) return self.refuse("Invalid left-hand side expression in {s} operation", place);
    try self.checkTarget(target);
}

fn parseArgs(self: *Parser) Error![]ArrayElem {
    const saved_in = self.no_in;
    self.no_in = false;
    defer self.no_in = saved_in;
    _ = try self.expect(.l_paren);
    var args: std.ArrayListUnmanaged(ArrayElem) = .empty;
    while (self.peek().kind != .r_paren and self.peek().kind != .eof) {
        const is_spread = self.match(.ellipsis);
        const arg = try self.parseAssignExpr();
        try args.append(self.alloc, .{ .expr = arg, .is_spread = is_spread });
        if (!self.match(.comma)) break;
    }
    if (!self.match(.r_paren)) return self.refuse("missing ) after argument list{s}", "");
    return try args.toOwnedSlice(self.alloc);
}

pub fn parseLeftHandSideExpr(self: *Parser) Error!*Expr {
    const base = if (self.peek().kind == .kw_new) try parseNew(self) else try self.parsePrimary();
    return try parsePostfixChain(self, base);
}

/// `[expr]` after an object.
fn parseBracketKey(self: *Parser) Error!*Expr {
    const saved_in = self.no_in;
    self.no_in = false;
    defer self.no_in = saved_in;
    const key = try self.parseExpr();
    _ = try self.expect(.r_bracket);
    return key;
}

fn parseNew(self: *Parser) Error!*Expr {
    try self.enter();
    defer self.leave();
    _ = self.advance(); // new
    if (self.match(.dot)) {
        if (!self.atWord("target") or !self.thisCtx().new_target) return error.InvalidSyntax;
        _ = self.advance();
        self.noteNewTarget();
        return try self.newExpr(.new_target);
    }
    if (self.atWord("import") and !modules.atImportMeta(self)) return error.InvalidSyntax;
    var callee = if (self.peek().kind == .kw_new) try parseNew(self) else try self.parsePrimary();
    while (true) {
        if (self.match(.dot)) {
            callee = try self.newExpr(.{
                .member = .{ .object = callee, .property = try self.parseMemberKey(), .computed = false, .optional = false },
            });
        } else if (self.match(.l_bracket)) {
            callee = try self.newExpr(.{
                .member = .{ .object = callee, .property = try parseBracketKey(self), .computed = true, .optional = false },
            });
        } else if (atTemplate(self)) {
            callee = try parseTagged(self, callee);
        } else break;
    }
    if (self.peek().kind == .question_dot or callee.* == .super_expr) return error.InvalidSyntax;
    const args: []ArrayElem = if (self.peek().kind == .l_paren) try parseArgs(self) else &.{};
    return try self.newExpr(.{ .call = .{ .callee = callee, .args = args, .optional = false, .is_new = true } });
}

/// `import(specifier, options)`, also as `import.source` and `import.defer`.
pub fn parseImportCall(self: *Parser) Error!*Expr {
    _ = self.advance(); // import
    var has_phase = false;
    if (self.match(.dot)) {
        if (!self.atWord("source") and !self.atWord("defer")) return error.InvalidSyntax;
        _ = self.advance();
        has_phase = true;
    }
    const args = try parseArgs(self);
    if (args.len == 0 or args.len > 2) return error.InvalidSyntax;
    for (args) |arg| if (arg.is_spread) return error.InvalidSyntax;
    return try self.newExpr(.{ .import_call = .{ .args = args, .has_phase = has_phase } });
}

pub fn noteNewTarget(self: *Parser) void {
    var ctx = self.ctx;
    while (true) {
        ctx.uses_new_target = true;
        if (!ctx.is_arrow) return;
        ctx = ctx.parent orelse return;
    }
}

fn atTemplate(self: *const Parser) bool {
    return self.peek().kind == .template_no_sub or self.peek().kind == .template_head;
}

fn parseTagged(self: *Parser, tag: *Expr) Error!*Expr {
    if (patterns.hasOptional(tag)) return error.InvalidSyntax;
    const parts = try self.parseTemplateParts(true);
    return try self.newExpr(.{ .tagged = .{ .tag = tag, .cooked = parts.cooked, .raw = parts.raw, .exprs = parts.exprs } });
}

fn parsePostfixChain(self: *Parser, start_expr: *Expr) Error!*Expr {
    var expr = start_expr;
    while (true) {
        if (self.match(.dot)) {
            if (expr.* == .super_expr and self.peek().kind == .private_name) return error.InvalidSyntax;
            const prop = try self.parseMemberKey();
            expr = try self.newExpr(.{
                .member = .{ .object = expr, .property = prop, .computed = false, .optional = false },
            });
        } else if (self.match(.question_dot)) {
            if (self.peek().kind == .l_paren) {
                const args = try parseArgs(self);
                expr = try self.newExpr(.{
                    .call = .{ .callee = expr, .args = args, .optional = true, .is_new = false },
                });
            } else if (self.match(.l_bracket)) {
                const prop = try parseBracketKey(self);
                expr = try self.newExpr(.{
                    .member = .{ .object = expr, .property = prop, .computed = true, .optional = true },
                });
            } else {
                const prop = try self.parseMemberKey();
                expr = try self.newExpr(.{
                    .member = .{ .object = expr, .property = prop, .computed = false, .optional = true },
                });
            }
        } else if (self.match(.l_bracket)) {
            const prop = try parseBracketKey(self);
            expr = try self.newExpr(.{
                .member = .{ .object = expr, .property = prop, .computed = true, .optional = false },
            });
        } else if (self.peek().kind == .l_paren) {
            const is_eval = expr.* == .ident and std.mem.eql(u8, expr.ident, "eval");
            const eval_site = if (is_eval) self.noteDirectEval() else null;
            const args = try parseArgs(self);
            expr = try self.newExpr(.{
                .call = .{ .callee = expr, .args = args, .optional = false, .is_new = false, .eval_site = eval_site },
            });
        } else if (atTemplate(self)) {
            expr = try parseTagged(self, expr);
        } else {
            break;
        }
    }
    if (expr.* == .super_expr) return error.InvalidSyntax;
    return expr;
}
