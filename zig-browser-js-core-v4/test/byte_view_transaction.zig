const std = @import("std");
const vm = @import("vm");

test "subarray aliases storage and fill respects view bounds" {
    var state: vm.State = .{};
    _ = try state.run("let b=new ArrayBuffer(8), a=new Uint8Array(b,2,4), full=new Uint8Array(b);let child=a.subarray(-3,-1);", null);
    try std.testing.expect((try state.run("child.fill(291)===child && child.byteOffset===3 && child.buffer===full.buffer && full.toHex()==='0000002323000000' && a.at(-3)===35 && a.at(-5)===undefined;", null)).boolean);
    try std.testing.expectError(error.MissingBinding, state.run("child.fill(8);missingName;", null));
    try std.testing.expect((try state.run("new DataView(b).getUint16(3)===0x2323;", null)).boolean);
}

test "fill calls value start then end, and abrupt coercion does not fill" {
    var state: vm.State = .{};
    const result = try state.run("let a=new Uint8Array([1,2,3]), order='';try{a.fill({valueOf(){order+='v';return 9}},{valueOf(){order+='s';return 0}},{valueOf(){order+='e';throw 1}})}catch(e){} order==='vse' && a.toHex()==='010203';", null);
    try std.testing.expect(result.boolean);
}
