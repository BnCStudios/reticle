const std = @import("std");
const ast = @import("../ast.zig");
const parser = @import("../parser.zig");
const scopes = @import("scopes.zig");

const ArrayPatternElem = ast.ArrayPatternElem;
const Error = parser.Error;
const Expr = ast.Expr;
const ObjectPatternProp = ast.ObjectPatternProp;
const Parser = parser.Parser;
const Pattern = ast.Pattern;

const bad_target = "Invalid left-hand side in assignment{s}";

/// Reject assignment to something that is not a target.
pub fn checkTarget(self: *const Parser, expr: *const Expr) Error!void {
    switch (expr.*) {
        .ident => |name| if (self.strict and scopes.isRestricted(name)) return error.InvalidSyntax,
        .member => if (hasOptional(expr)) return self.refuse(bad_target, ""),
        .array_lit => |elems| {
            if (self.last_paren == expr) return error.InvalidSyntax;
            for (elems, 0..) |el, i| {
                if (el.is_spread and (i + 1 != elems.len or el.expr.* == .assign)) return error.InvalidSyntax;
                if (el.is_spread and self.rest_commas.contains(el.expr)) return error.InvalidSyntax;
                if (el.expr.* != .elision) try checkElement(self, el.expr);
            }
        },
        .object_lit => |props| {
            if (self.last_paren == expr) return error.InvalidSyntax;
            for (props, 0..) |prop, i| switch (prop) {
                .key_val => |kv| try checkElement(self, kv.val),
                .shorthand_default => |sd| if (self.strict and scopes.isRestricted(sd.name)) return error.InvalidSyntax,
                .proto, .proto_again => |val| try checkElement(self, val),
                .spread => |target| {
                    if (i + 1 != props.len or self.rest_commas.contains(target)) return error.InvalidSyntax;
                    if (target.* != .ident and target.* != .member) return error.InvalidSyntax;
                    try self.checkTarget(target);
                },
                .method => return error.InvalidSyntax,
            };
        },
        else => return self.refuse(bad_target, ""),
    }
}

fn checkElement(self: *const Parser, expr: *const Expr) Error!void {
    if (expr.* == .assign) {
        if (expr.assign.op != .assign or self.last_paren == expr) return error.InvalidSyntax;
        return; // Checked when it was parsed.
    }
    try self.checkTarget(expr);
}

pub fn hasOptional(expr: *const Expr) bool {
    var at = expr;
    while (true) switch (at.*) {
        .member => |m| if (m.optional) return true else {
            at = m.object;
        },
        .call => |c| {
            if (c.is_new) return false;
            if (c.optional) return true;
            at = c.callee;
        },
        else => return false,
    };
}

/// Whether `target`, after `...`, had a comma after it. A pattern ends there.
pub fn noteRestComma(self: *Parser, target: *const Expr) Error!void {
    if (self.peek().kind == .comma) try self.rest_commas.put(self.alloc, target, {});
}

pub fn parsePattern(self: *Parser) Error!*Pattern {
    try self.enter();
    defer self.leave();

    switch (self.peek().kind) {
        .l_bracket => {
            _ = self.advance();
            var elems: std.ArrayListUnmanaged(ArrayPatternElem) = .empty;
            while (self.peek().kind != .r_bracket and self.peek().kind != .eof) {
                if (self.match(.comma)) {
                    try elems.append(self.alloc, .{ .pattern = null });
                    continue;
                }
                const is_rest = self.match(.ellipsis);
                const pat = try self.parsePattern();
                var def: ?*Expr = null;
                if (!is_rest and self.match(.eq)) {
                    def = try self.parseAssignExpr();
                }
                try elems.append(self.alloc, .{ .pattern = pat, .default_val = def, .is_rest = is_rest });
                if (is_rest or !self.match(.comma)) break;
            }
            _ = try self.expect(.r_bracket);
            return try self.newPattern(.{ .array = .{ .elems = try elems.toOwnedSlice(self.alloc) } });
        },
        .l_brace => {
            _ = self.advance();
            var props: std.ArrayListUnmanaged(ObjectPatternProp) = .empty;
            while (self.peek().kind != .r_brace and self.peek().kind != .eof) {
                if (self.match(.ellipsis)) {
                    const rest_pat = try self.parsePattern();
                    try props.append(self.alloc, .{ .key = "", .pattern = rest_pat, .is_rest = true });
                    break;
                }
                if (self.match(.l_bracket)) {
                    const key_e = try self.parseAssignExpr();
                    _ = try self.expect(.r_bracket);
                    _ = try self.expect(.colon);
                    const pat = try self.parsePattern();
                    var def: ?*Expr = null;
                    if (self.match(.eq)) {
                        def = try self.parseAssignExpr();
                    }
                    try props.append(self.alloc, .{ .key = "", .key_expr = key_e, .pattern = pat, .default_val = def });
                    if (!self.match(.comma)) break;
                    continue;
                }
                const next = self.peekAt(1).kind;
                if (next != .colon) {
                    // Shorthand: the key is also the variable.
                    const saved = self.pos;
                    _ = try self.expectBindingName();
                    self.pos = saved;
                }
                const key_tok = try self.parsePropName();
                const pat = if (self.match(.colon))
                    try self.parsePattern()
                else
                    try self.newPattern(.{ .ident = key_tok });
                var def: ?*Expr = null;
                if (self.match(.eq)) {
                    def = try self.parseAssignExpr();
                }
                try props.append(self.alloc, .{ .key = key_tok, .pattern = pat, .default_val = def });
                if (!self.match(.comma)) break;
            }
            _ = try self.expect(.r_brace);
            return try self.newPattern(.{ .object = .{ .props = try props.toOwnedSlice(self.alloc) } });
        },
        else => return try self.newPattern(.{ .ident = try self.expectBindingName() }),
    }
}
