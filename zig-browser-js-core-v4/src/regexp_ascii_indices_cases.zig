//! Scope probes for real native result shape and independent capture arrays.
const std = @import("std");
const vm = @import("vm.zig");

pub const cases = [_][]const u8{
    "let r=/(b)(c)/d;let m=r.exec('abc!');let p=m.indices;" ++
        "r.flags==='d'&&r.hasIndices&&!/(b)(c)/.hasIndices&&p.length===3&&" ++
        "Array.isArray(p)&&Array.isArray(p[0])&&p[0][0]===1&&p[0][1]===3&&p[1][0]===1&&" ++
        "p[1][1]===2&&p[2][0]===2&&p[2][1]===3;",
    "let m=/(a)|(b)/d.exec('a');let p=m.indices;" ++
        "p.length===3&&p[2]===undefined&&Object.hasOwn(p,2)&&" ++
        "m[2]===undefined&&m.groups===undefined&&p.groups===undefined&&Object.hasOwn(p,'groups');",
    "let r=/(b)/gd;let one=r.exec('ab!b');let two=r.exec('ab!b');let p=one.indices;let q=two.indices;" ++
        "r.flags==='dg'&&p!==q&&p[0]!==p[1]&&p[1]!==q[1]&&q[1][0]===3&&q[1][1]===4&&" ++
        "r.lastIndex===4&&r.exec('ab!b')===null&&r.lastIndex===0;",
    "let m=/(a)/.exec('a');let d=/^$/d.exec('');let own=Object.getOwnPropertyDescriptor(d,'indices');" ++
        "let groups=Object.getOwnPropertyDescriptor(d.indices,'groups');" ++
        "!Object.hasOwn(m,'indices')&&own.value===d.indices&&own.writable&&own.enumerable&&own.configurable&&" ++
        "groups.value===undefined&&groups.writable&&groups.enumerable&&groups.configurable&&" ++
        "d.indices[0][0]===0&&d.indices[0][1]===0;",
    "let touches=0;Object.defineProperty(Object.prototype,'indices',{set:function(){touches+=1;},configurable:true});" ++
        "let m=/a/d.exec('a');delete Object.prototype.indices;" ++
        "touches===0&&Object.hasOwn(m,'indices')&&m.indices[0][0]===0&&m.indices[0][1]===1;",
    "let m=/((a)|(b))/dy;let out=m.exec('a');let p=out.indices;" ++
        "m.sticky&&m.hasIndices&&p[0][0]===0&&p[1][0]===0&&p[2][1]===1&&p[3]===undefined&&" ++
        "Object.hasOwn(p,3)&&m.lastIndex===1;",
};

test "RegExpIndices uses actual authored output arrays and exact offsets" {
    for (cases) |source| {
        var state: vm.State = .{};
        const result = try state.run(source, null);
        try std.testing.expect(result == .boolean and result.boolean);
    }
}
