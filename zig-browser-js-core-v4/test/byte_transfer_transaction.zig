const std = @import("std");
const vm = @import("vm");

test "byte transfers preserve pre-copy values across overlapping subarrays and rollback" {
    var state: vm.State = .{};
    _ = try state.run("let all=new Uint8Array([1,2,3,4,5,6]);let t=all.subarray(1,5),s=all.subarray(0,4);", null);
    try std.testing.expect((try state.run("t.set(s)===undefined && all.toHex()==='010102030406';", null)).boolean);
    try std.testing.expect((try state.run("t.copyWithin(0,2)===t && t.reverse()===t && all.toHex()==='010403040306';", null)).boolean);
    try std.testing.expectError(error.MissingBinding, state.run("t.set([9,9,9,9]);missingName;", null));
    try std.testing.expect((try state.run("all.toHex()==='010403040306';", null)).boolean);
}

test "array-like byte transfer leaves a caught prefix but not uncaught host work" {
    var state: vm.State = .{};
    _ = try state.run("let a=new Uint8Array([1,2,3]);", null);
    try std.testing.expect((try state.run("let source={length:3,get 0(){return 11},get 1(){return a[0]+1},get 2(){throw 9}};try{a.set(source);}catch(e){} a.toHex()==='0b0c03';", null)).boolean);
    _ = try state.run("let old={length:2,0:44,get 1(){return 55}};", null);
    try std.testing.expectError(error.ExpiredCallable, state.run("a.set(old);", null));
    try std.testing.expect((try state.run("a.toHex()==='0b0c03';", null)).boolean);
    var refused = false;
    var committed = false;
    for (1..130) |budget| {
        if (state.runBudget("a.set([9,8,7]);", null, budget)) |_| {
            committed = true;
            break;
        } else |err| {
            try std.testing.expectEqual(error.WorkLimit, err);
            refused = true;
            try std.testing.expect((try state.run("a.toHex()==='0b0c03';", null)).boolean);
        }
    }
    try std.testing.expect(refused and committed);
    try std.testing.expect((try state.run("a.toHex()==='090807';", null)).boolean);
}
