const std = @import("std");
const vm = @import("vm");

test "Base64 complete chunks survive a caught syntax error without touching other bytes" {
    var state: vm.State = .{};
    _ = try state.run("let b=new ArrayBuffer(6), a=new Uint8Array(b,1,4),d=new DataView(b);d.setUint32(0,0x12345678);d.setUint16(4,0x9abc);", null);
    const caught = try state.run("let caught=false;try{a.setFromBase64('Zm9vZ!')}catch(e){caught=e.name==='SyntaxError'} caught && d.getUint32(0)===0x12666f6f && d.getUint16(4)===0x9abc;", null);
    try std.testing.expect(caught.boolean);
    try std.testing.expectError(error.MissingBinding, state.run("a.setFromBase64('AAAA');missingBinding;", null));
    try std.testing.expect((try state.run("d.getUint32(0)===0x12666f6f;", null)).boolean);
}

test "Base64 option getters precede data access and failed host work rolls back" {
    var state: vm.State = .{};
    _ = try state.run("let b=new ArrayBuffer(4),a=new Uint8Array(b),d=new DataView(b);d.setUint32(0,0x12345678);", null);
    const encoded = try state.run("a.toBase64({get alphabet(){d.setUint8(0,251);return 'base64url'},get omitPadding(){d.setUint8(1,255);return true}})==='-_9WeA';", null);
    try std.testing.expect(encoded.boolean);
    var refused = false;
    var committed = false;
    for (1..130) |budget| {
        const result = state.runBudget("a.setFromBase64('Zm9v Yg==');", null, budget);
        if (result) |_| {
            committed = true;
            break;
        } else |err| {
            refused = true;
            try std.testing.expectEqual(error.WorkLimit, err);
            try std.testing.expect((try state.run("d.getUint32(0)===0xfbff5678;", null)).boolean);
        }
    }
    try std.testing.expect(refused and committed);
    try std.testing.expect((try state.run("d.getUint32(0)===0x666f6f62;", null)).boolean);
}
