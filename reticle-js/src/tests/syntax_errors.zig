//! What a `SyntaxError` says. The texts are those of Chrome 158.

const std = @import("std");
const vm_mod = @import("../vm.zig");

const gpa = testing.allocator;
const testing = std.testing;
const Vm = vm_mod.Vm;

const cases = [_]struct { []const u8, []const u8 }{
    .{ "1 +", "Unexpected end of input" },
    .{ "function f() {", "Unexpected end of input" },
    .{ "var x = ;", "Unexpected token ';'" },
    .{ "}", "Unexpected token '}'" },
    .{ "if (1) else", "Unexpected token 'else'" },
    .{ "foo bar", "Unexpected identifier 'bar'" },
    .{ "a 1", "Unexpected number" },
    .{ "a 'b'", "Unexpected string" },
    .{ "f(1", "missing ) after argument list" },
    .{ "f(1 2)", "missing ) after argument list" },
    .{ "return 1", "Illegal return statement" },
    .{ "let a; let a", "Identifier 'a' has already been declared" },
    .{ "let b; var b", "Identifier 'b' has already been declared" },
    .{ "1 = 2", "Invalid left-hand side in assignment" },
    .{ "[] += 2", "Invalid left-hand side in assignment" },
    .{ "1++", "Invalid left-hand side expression in postfix operation" },
    .{ "--1", "Invalid left-hand side expression in prefix operation" },
    .{ "const c", "Missing initializer in const declaration" },
    .{ "var {d}", "Missing initializer in destructuring declaration" },
    .{ "try {}", "Missing catch or finally after try" },
    .{ "'open", "Invalid or unexpected token" },
    .{ "a @ b", "Invalid or unexpected token" },
};

test "a syntax error says what is wrong as in Chrome" {
    var vm = try Vm.init(gpa, .{});
    defer vm.deinit();
    var wrong: usize = 0;
    for (cases) |case| {
        try testing.expectError(error.InvalidSyntax, vm.eval(case[0]));
        try testing.expectEqual(error.JsException, vm.throwSyntaxError());
        const told = vm.thrown.?.err.message;
        if (!std.mem.eql(u8, case[1], told)) {
            wrong += 1;
            std.debug.print("{s}\n  expected {s}\n  got      {s}\n", .{ case[0], case[1], told });
        }
        vm.thrown = null;
    }
    try testing.expectEqual(0, wrong);
}

test "a long name in a syntax error is cut between characters" {
    var vm = try Vm.init(gpa, .{});
    defer vm.deinit();
    var source: [603]u8 = undefined;
    source[0..3].* = "a b".*;
    for (0..300) |i| source[3 + 2 * i ..][0..2].* = "\u{e9}".*;
    try testing.expectError(error.InvalidSyntax, vm.eval(&source));
    try testing.expectEqual(error.JsException, vm.throwSyntaxError());
    const told = vm.thrown.?.err.message;
    try testing.expect(std.unicode.utf8ValidateSlice(told));
    try testing.expect(std.mem.endsWith(u8, told, "\u{e9}'"));
    // Nothing of it is left for the next error.
    try testing.expectError(error.InvalidSyntax, vm.eval("'open"));
    try testing.expectEqualStrings("Invalid or unexpected token", vm.problem.text());
}
