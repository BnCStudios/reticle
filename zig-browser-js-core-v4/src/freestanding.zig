const vm = @import("vm.zig");

export fn eval_number(bytes: [*]const u8, len: usize) f64 {
    var state: vm.State = .{};
    if (len > vm.max_source) return 0;
    const result = state.run(bytes[0..len], null) catch return 0;
    return if (result == .number) result.number else 0;
}
