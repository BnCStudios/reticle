//! Ordinary namespace reads must agree with bracket reads, descriptors and
//! prototype lookup. Keep admitted native functions and their order intact.
const std = @import("std");
const vm = @import("vm.zig");

pub const positive = [_][]const u8{
    "let nan=Math.NaN;let other=Math.unassignedName;let math=Math;" ++
        "nan===undefined&&other===undefined&&math['NaN']===undefined&&" ++
        "Object.getOwnPropertyDescriptor(math,'NaN')===undefined&&!Object.hasOwn(math,'unassignedName');",
    "const cold=Math.PI;const abs=Math.abs;let absent=Math.unassignedName;const math=Math;" ++
        "const names=Object.getOwnPropertyNames(math);const pi=Object.getOwnPropertyDescriptor(math,'PI');" ++
        "const builtIn=Object.getOwnPropertyDescriptor(math,'abs');" ++
        "cold===pi.value&&!pi.writable&&!pi.enumerable&&!pi.configurable&&" ++
        "abs===builtIn.value&&abs===math.abs&&builtIn.writable&&!builtIn.enumerable&&builtIn.configurable&&" ++
        "abs(-5)===5&&absent===undefined&&names.length===45&&names[16]==='f16round'&&names[44]==='SQRT2';",
    "Object.defineProperty(Object.prototype,'rootMathMember',{value:31,configurable:true});" ++
        "let seen=Math.rootMathMember;let math=Math;" ++
        "Object.defineProperty(math,'extraMathMember',{get:function(){return this===math?23:0;},configurable:true});" ++
        "let actual=Math.extraMathMember;let bracket=Math['extraMathMember'];" ++
        "delete Object.prototype.rootMathMember;" ++
        "seen===31&&actual===23&&bracket===23&&Math.rootMathMember===undefined;",
    "let threw=false;try{Math.missingMethod();}catch(e){threw=e instanceof TypeError;}" ++
        "threw&&Math.missingMethod===undefined;",
    "let math=Math;let trace='';let caught=false;function arg(){trace+='a';return 1;}" ++
        "Object.defineProperty(math,'invalidCallable',{get:function(){trace+='g';return 6;},configurable:true});" ++
        "try{math['invalidCallable'](arg());}catch(e){caught=e instanceof TypeError;}" ++
        "caught&&trace==='ga'&&math.invalidCallable===6&&trace==='gag';",
    "let math=Math;let trace='';function arg(){trace+='a';return 1;}let absent=null;" ++
        "let x=math['unknownNamespaceMethod']?.(arg());let y=absent?.uncalled(arg());" ++
        "let threw=false;try{math?.unknownNamespaceMethod(arg());}catch(e){threw=e instanceof TypeError;}" ++
        "threw&&x===undefined&&y===undefined&&trace==='a';",
    "let math=Math;let trace='';function arg(){trace+='a';return 4;}" ++
        "Object.defineProperty(math,'ownedCallable',{get:function(){trace+='g';" ++
        "return function(x){trace+='c';return this===math?x:0;};},configurable:true});" ++
        "let n=math['ownedCallable'](arg());n===4&&trace==='gac';",
};

pub const refused_entropy = "Math.random();";

test "MathNamespace ordinary dots observe real missing own and inherited properties" {
    for (positive) |source| {
        var state: vm.State = .{};
        const value = try state.run(source, null);
        try std.testing.expect(value == .boolean and value.boolean);
    }
}

test "MathNamespace ordinary fallback creates no entropy capability" {
    var state: vm.State = .{};
    try std.testing.expectError(error.UnsupportedSyntax, state.run(refused_entropy, null));
}
