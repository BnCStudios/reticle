//! `import` and `export` declarations, and `import.meta`.

const std = @import("std");
const ast = @import("../ast.zig");
const entries = @import("../modules/entries.zig");
const lexer = @import("../lexer.zig");
const parser = @import("../parser.zig");
const scopes = @import("scopes.zig");
const statements = @import("statements.zig");

const Error = parser.Error;
const Parser = parser.Parser;
const Stmt = ast.Stmt;
const default_name = entries.default_name;

/// What the declarations read so far amount to.
pub const Collector = struct {
    requests: std.ArrayListUnmanaged(entries.Request) = .empty,
    /// Requests by specifier, with the attributes that came first.
    by_specifier: std.StringHashMapUnmanaged(u32) = .empty,
    imports: std.ArrayListUnmanaged(entries.Import) = .empty,
    by_local: std.StringHashMapUnmanaged(entries.Source) = .empty,
    exports: std.ArrayListUnmanaged(entries.Export) = .empty,
    exported: std.StringHashMapUnmanaged(void) = .empty,
    stars: std.ArrayListUnmanaged(u32) = .empty,
};

pub fn parse(allocator: std.mem.Allocator, src: []const u8, limits: parser.Limits) Error!ast.Program {
    var arena = std.heap.ArenaAllocator.init(allocator);
    errdefer arena.deinit();
    const a = arena.allocator();
    var lex = try lexer.Lexer.init(a, src, limits.lexer);
    lex.is_module = true;
    var module: Collector = .{};
    var ctx: scopes.FuncCtx = .{};
    var scope: scopes.Scope = .{ .is_function = true };
    var p: Parser = .{
        .alloc = a,
        .tokens = try lex.tokenizeAll(),
        .stack_base = @frameAddress(),
        .limits = limits,
        .strict = true,
        .in_async = true,
        .ctx = &ctx,
        .scope = &scope,
        .module = &module,
    };
    var stmts: std.ArrayListUnmanaged(*Stmt) = .empty;
    while (p.peek().kind != .eof) if (try parseItem(&p, &module)) |st| try stmts.append(a, st);
    const found = try a.create(entries.Entries);
    found.* = try finish(&p, &module);
    return .{ .arena = arena, .stmts = stmts.items, .is_strict = true, .var_names = scope.vars.keys(), .source = src, .module = found };
}

fn finish(self: *Parser, module: *Collector) Error!entries.Entries {
    for (module.exports.items) |*e| {
        const local = switch (e.what) {
            .local => |name| name,
            .other => continue,
        };
        if (!self.scope.lexical.contains(local) and !self.scope.vars.contains(local)) return error.InvalidSyntax;
        // A module that exports what it imports passes the export on.
        if (module.by_local.get(local)) |from| e.what = .{ .other = from };
    }
    return .{
        .requests = module.requests.items,
        .imports = module.imports.items,
        .exports = module.exports.items,
        .stars = module.stars.items,
        .is_async = self.suspend_count > 0,
    };
}

fn parseItem(self: *Parser, module: *Collector) Error!?*Stmt {
    if (self.atWord("import") and self.peekAt(1).kind != .l_paren and self.peekAt(1).kind != .dot) {
        try parseImport(self, module);
        return null;
    }
    if (self.atWord("export")) return try parseExport(self, module);
    return try statements.parseStmt(self);
}

const Names = std.ArrayListUnmanaged(struct { name: ?[]const u8, local: []const u8 });

fn parseImport(self: *Parser, module: *Collector) Error!void {
    _ = self.advance(); // import
    var names: Names = .empty;
    if (self.peek().kind != .string) {
        const has_default = self.peek().kind != .star and self.peek().kind != .l_brace;
        if (has_default) try names.append(self.alloc, .{ .name = "default", .local = try self.expectBindingName() });
        if (!has_default or self.match(.comma)) {
            if (self.match(.star)) {
                try expectWord(self, "as");
                try names.append(self.alloc, .{ .name = null, .local = try self.expectBindingName() });
            } else try parseNamedImports(self, &names);
        }
        try expectWord(self, "from");
    }
    const request = try parseRequest(self, module);
    try self.consumeSemicolon();
    for (names.items) |n| {
        try self.declareLexical(n.local, false);
        const from: entries.Source = .{ .request = request, .name = n.name };
        try module.imports.append(self.alloc, .{ .from = from, .local = n.local });
        try module.by_local.put(self.alloc, n.local, from);
    }
}

fn parseNamedImports(self: *Parser, names: *Names) Error!void {
    _ = try self.expect(.l_brace);
    while (self.peek().kind != .r_brace) {
        const at = self.pos;
        const name = try parseExportName(self);
        if (self.atWord("as")) {
            _ = self.advance();
        } else {
            self.pos = at; // The name is also that of the variable.
        }
        try names.append(self.alloc, .{ .name = name, .local = try self.expectBindingName() });
        if (!self.match(.comma)) break;
    }
    _ = try self.expect(.r_brace);
}

/// Any word, or a string.
fn parseExportName(self: *Parser) Error![]const u8 {
    switch (self.peek().kind) {
        .number, .bigint => return error.InvalidSyntax,
        .string => {
            const text = try parseString(self);
            // A lone surrogate is not text.
            return if (std.unicode.utf8ValidateSlice(text)) text else error.InvalidSyntax;
        },
        else => return try self.parsePropName(),
    }
}

fn parseString(self: *Parser) Error![]const u8 {
    const tok = try self.expect(.string);
    return if (tok.legacy_octal) error.InvalidSyntax else tok.lexeme;
}

fn expectWord(self: *Parser, word: []const u8) Error!void {
    if (!self.atWord(word)) return error.InvalidSyntax;
    _ = self.advance();
}

/// The specifier and the attributes after it.
fn parseRequest(self: *Parser, module: *Collector) Error!u32 {
    var request: entries.Request = .{ .specifier = try parseString(self) };
    if (self.atWord("with")) {
        _ = self.advance();
        _ = try self.expect(.l_brace);
        var attributes: std.ArrayListUnmanaged(entries.Attribute) = .empty;
        var seen: std.StringHashMapUnmanaged(void) = .empty;
        while (self.peek().kind != .r_brace) {
            if (self.peek().kind == .number or self.peek().kind == .bigint) return error.InvalidSyntax;
            const key = try self.parsePropName();
            _ = try self.expect(.colon);
            if ((try seen.getOrPut(self.alloc, key)).found_existing) return error.InvalidSyntax;
            try attributes.append(self.alloc, .{ .key = key, .value = try parseString(self) });
            if (!self.match(.comma)) break;
        }
        _ = try self.expect(.r_brace);
        request.attributes = attributes.items;
    }
    const slot = try module.by_specifier.getOrPut(self.alloc, request.specifier);
    if (slot.found_existing) {
        if (module.requests.items[slot.value_ptr.*].eql(request)) return slot.value_ptr.*;
    } else slot.value_ptr.* = @intCast(module.requests.items.len);
    try module.requests.append(self.alloc, request);
    return @intCast(module.requests.items.len - 1);
}

fn addExport(self: *Parser, module: *Collector, e: entries.Export) Error!void {
    if ((try module.exported.getOrPut(self.alloc, e.name)).found_existing) return error.InvalidSyntax;
    try module.exports.append(self.alloc, e);
}

fn exportPattern(self: *Parser, module: *Collector, pat: *const ast.Pattern) Error!void {
    switch (pat.*) {
        .ident => |name| try addExport(self, module, .{ .name = name, .what = .{ .local = name } }),
        .array => |a| for (a.elems) |elem| if (elem.pattern) |p| try exportPattern(self, module, p),
        .object => |o| for (o.props) |prop| try exportPattern(self, module, prop.pattern),
    }
}

fn parseExport(self: *Parser, module: *Collector) Error!?*Stmt {
    _ = self.advance(); // export
    switch (self.peek().kind) {
        .star => {
            _ = self.advance();
            var name: ?[]const u8 = null;
            if (self.atWord("as")) {
                _ = self.advance();
                name = try parseExportName(self);
            }
            try expectWord(self, "from");
            const request = try parseRequest(self, module);
            try self.consumeSemicolon();
            if (name) |n| {
                try addExport(self, module, .{ .name = n, .what = .{ .other = .{ .request = request, .name = null } } });
            } else try module.stars.append(self.alloc, request);
            return null;
        },
        .l_brace => {
            try parseExportList(self, module);
            return null;
        },
        .kw_default => {
            _ = self.advance();
            return try parseDefault(self, module);
        },
        .kw_var, .kw_let, .kw_const, .kw_class, .kw_function => {},
        else => if (!self.atAsyncFunction()) return error.InvalidSyntax,
    }
    const stmt = try statements.parseStmt(self);
    switch (stmt.*) {
        .var_decl => |vd| for (vd.decls) |d| try exportPattern(self, module, d.pattern),
        .func_decl => |f| try addExport(self, module, .{ .name = f.name, .what = .{ .local = f.name } }),
        .class_decl => |c| try addExport(self, module, .{ .name = c.name.?, .what = .{ .local = c.name.? } }),
        else => return error.InvalidSyntax,
    }
    return stmt;
}

fn parseExportList(self: *Parser, module: *Collector) Error!void {
    _ = self.advance(); // {
    var names: std.ArrayListUnmanaged(struct { token: lexer.Token, name: []const u8, as: []const u8 }) = .empty;
    while (self.peek().kind != .r_brace) {
        const token = self.peek();
        const name = try parseExportName(self);
        var as = name;
        if (self.atWord("as")) {
            _ = self.advance();
            as = try parseExportName(self);
        }
        try names.append(self.alloc, .{ .token = token, .name = name, .as = as });
        if (!self.match(.comma)) break;
    }
    _ = try self.expect(.r_brace);
    if (self.atWord("from")) {
        _ = self.advance();
        const request = try parseRequest(self, module);
        for (names.items) |n| try addExport(self, module, .{ .name = n.as, .what = .{ .other = .{ .request = request, .name = n.name } } });
    } else for (names.items) |n| {
        // Without a module these are names of variables.
        if (!self.isBindingName(n.token)) return error.InvalidSyntax;
        try addExport(self, module, .{ .name = n.as, .what = .{ .local = n.name } });
    }
    try self.consumeSemicolon();
}

fn parseDefault(self: *Parser, module: *Collector) Error!*Stmt {
    const is_async = self.atAsyncFunction();
    if (is_async or self.peek().kind == .kw_function) {
        const start = self.startBefore(0);
        if (is_async) _ = self.advance();
        const is_generator = self.peekAt(1).kind == .star;
        if (self.peekAt(if (is_generator) 2 else 1).kind != .l_paren) {
            const stmt = try self.parseFuncDecl(is_async);
            try addExport(self, module, .{ .name = "default", .what = .{ .local = stmt.func_decl.name } });
            return stmt;
        }
        _ = self.advance(); // function
        if (is_generator) _ = self.advance();
        try self.declareLexical(default_name, false);
        try addExport(self, module, .{ .name = "default", .what = .{ .local = default_name } });
        const func = try self.parseFuncRest(.{ .name = default_name, .is_async = is_async, .is_generator = is_generator, .source_start = start }, .{});
        return try self.newStmt(.{ .func_decl = func });
    }
    if (self.peek().kind == .kw_class and self.peekAt(1).kind != .l_brace and self.peekAt(1).kind != .kw_extends) {
        const stmt = try self.parseClassDecl();
        try addExport(self, module, .{ .name = "default", .what = .{ .local = stmt.class_decl.name.? } });
        return stmt;
    }
    try self.declareLexical(default_name, false);
    try addExport(self, module, .{ .name = "default", .what = .{ .local = default_name } });
    if (self.peek().kind == .kw_class) {
        _ = self.advance();
        return try self.newStmt(.{ .export_default = try self.newExpr(.{ .class_expr = try self.parseClass(false) }) });
    }
    const expr = try self.parseAssignExpr();
    try self.consumeSemicolon();
    return try self.newStmt(.{ .export_default = expr });
}

pub fn atImportMeta(self: *const Parser) bool {
    const word = self.peekAt(2);
    return self.atWord("import") and self.peekAt(1).kind == .dot and
        word.kind == .ident and !word.escaped and std.mem.eql(u8, word.lexeme, "meta");
}

pub fn parseImportMeta(self: *Parser) Error!*ast.Expr {
    if (self.module == null) return error.InvalidSyntax;
    for (0..3) |_| _ = self.advance();
    return try self.newExpr(.import_meta);
}
