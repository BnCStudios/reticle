const std = @import("std");
const vm = @import("vm");

test "mapped arguments snapshot a live BigInt through the transaction seam" {
    var s: vm.State = .{};
    _ = try s.run("function f(a){const v=arguments;a=30000000000000000000n;return v;} let saved=f(2n);", null);
    const result = try s.run("saved[0]+1n;", null);
    var out: [100]u8 = undefined;
    try std.testing.expectEqualStrings("30000000000000000001", try s.formatBigInt(result, &out));
    const next = try s.run("saved[0]=8; saved[0];", null);
    try std.testing.expectEqual(@as(f64, 8), next.number);
}

test "aborted transaction never publishes argument references or parameter snapshots" {
    var s: vm.State = .{};
    _ = try s.run("let prior={k:1};", null);
    _ = s.run("function f(a){const v=arguments;a=5;return v;} prior.k=2; let unpublished=f(3); nonExistent;", null) catch |err| {
        try std.testing.expectEqual(error.MissingBinding, err);
        const check = try s.run("prior.k;", null);
        try std.testing.expectEqual(@as(f64, 1), check.number);
        try std.testing.expect(s.get("unpublished") == null);
        return;
    };
    return error.TestUnexpectedResult;
}
