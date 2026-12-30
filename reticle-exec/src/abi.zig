//! A leaf advances index by trips modulo 2^32. trips and coefficients are inputs.
//! Floating point multiply-add rounds twice. Integer arithmetic wraps at 32 bits.
pub const KernelState = extern struct {
    value: f64 = 0,
    factor: f64 = 1,
    addend: f64 = 0,
    index: u32 = 0,
    trips: u32 = 0,
    word: u32 = 0,
    multiplier: u32 = 1,
    increment: u32 = 0,
    mask: u32 = 0xffffffff,
};

pub const Op = enum {
    /// value += unsigned index, before incrementing the index.
    sum_index_f64,
    /// value *= factor.
    mul_f64,
    /// value = value * factor + addend.
    mul_add_f64,
    /// word = (word * multiplier + increment) & mask.
    masked_affine_i32,
    /// word = word * multiplier + increment.
    imul_affine_i32,

    pub fn floating(op: Op) bool {
        return switch (op) {
            .sum_index_f64, .mul_f64, .mul_add_f64 => true,
            else => false,
        };
    }
};

pub const Leaf = *const fn (*KernelState) callconv(.c) void;
pub const Target = enum { sysv, win64, aarch64 };

comptime {
    if (@sizeOf(KernelState) != 48 or @alignOf(KernelState) != 8) @compileError("the size of the kernel state is fixed");
    for (@typeInfo(KernelState).@"struct".field_names, [_]usize{ 0, 8, 16, 24, 28, 32, 36, 40, 44 }) |name, offset| {
        if (@offsetOf(KernelState, name) != offset) @compileError("kernel operand offset changed");
    }
}
