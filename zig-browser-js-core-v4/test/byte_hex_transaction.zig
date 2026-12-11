const std = @import("std");
const vm = @import("vm");

test "captured syntax error commits completed hex prefix; uncaught failure rolls back alias" {
    var s: vm.State = .{};
    _ = try s.run("let b=new ArrayBuffer(4),a=new Uint8Array(b,1,2),d=new DataView(b);d.setUint16(1,0x1234);", null);
    const observed = try s.run("try{a.setFromHex('aaag');}catch(e){} d.getUint16(1)===0xaa34;", null);
    try std.testing.expect(observed.boolean);
    try std.testing.expectError(error.MissingBinding, s.run("a.setFromHex('ddee');missingBinding;", null));
    const after = try s.run("d.getUint16(1)===0xaa34;", null);
    try std.testing.expect(after.boolean);
}

test "hex budget refusal cannot publish a prefix into existing aliases" {
    var s: vm.State = .{};
    _ = try s.run("let b=new ArrayBuffer(4),a=new Uint8Array(b),d=new DataView(b);d.setUint32(0,0x12345678);", null);
    var refused = false;
    var committed = false;
    for (1..77) |budget| {
        const result = s.runBudget("a.setFromHex('abcdefff');", null, budget);
        if (result) |_| {
            committed = true;
            break;
        } else |err| {
            refused = true;
            try std.testing.expectEqual(error.WorkLimit, err);
            const bytes = try s.run("d.getUint32(0)===0x12345678;", null);
            try std.testing.expect(bytes.boolean);
        }
    }
    try std.testing.expect(refused and committed);
    const bytes = try s.run("d.getUint32(0)===0xabcdefff;", null);
    try std.testing.expect(bytes.boolean);
}
