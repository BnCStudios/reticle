//! Marks instructions that often follow each other, so that `vm/fast.zig` does them in one step.
//! Only the first of them changes: a jump to another one finds it as it was.

const bytecode = @import("../bytecode.zig");

const ConstVal = bytecode.ConstVal;
const Instruction = bytecode.Instruction;
const OpCode = bytecode.OpCode;

/// `code` ends with an instruction that nothing follows.
pub fn mark(code: []Instruction, consts: []const ConstVal) void {
    for (code, 0..) |*inst, i| {
        const rest = code[i + 1 ..];
        inst.op = switch (inst.op) {
            .get_local => if (isName(rest, consts)) .local_named else if (rest.len > 0) switch (rest[0].op) {
                .push_const => if (consts[rest[0].operand] == .number) .local_const else .get_local,
                .get_local => .local_local,
                else => .get_local,
            } else .get_local,
            .dup => if (isName(rest, consts)) .method_named else .dup,
            .push_const => if (isName(code[i..], consts)) .named else if (rest.len > 0 and consts[inst.operand] == .number) withConst(rest[0].op) orelse .push_const else .push_const,
            else => inst.op,
        };
    }
}

/// Whether `code` starts with the constant name of a property and the reading of it.
fn isName(code: []const Instruction, consts: []const ConstVal) bool {
    return code.len > 1 and code[0].op == .push_const and code[1].op == .get_prop and consts[code[0].operand] == .string;
}

fn withConst(op: OpCode) ?OpCode {
    return switch (op) {
        inline .add, .sub, .mul, .div, .mod, .bit_and, .bit_or, .bit_xor, .shl, .shr, .ushr, .lt, .lte, .gt, .gte, .strict_eq, .strict_neq => |known| @field(OpCode, "const_" ++ @tagName(known)),
        else => null,
    };
}
