//! Ordinary Reflect namespace call/construct checks. No browser services.
const std = @import("std");
const vm = @import("vm.zig");

pub const cases = [_][]const u8{
    "let n=0;function a(){n+=1;return {};}let t=0;" ++
        "try{new Reflect.get(a(),'x');}catch(e){if(e instanceof TypeError)t+=1;}" ++
        "let r=Reflect;try{new r['has'](a(),'x');}catch(e){if(e instanceof TypeError)t+=1;}" ++
        "t===2&&n===2&&typeof Reflect.get==='function';",
    "let trace='';let t=0;function a(){trace+='a';return 0;}" ++
        "try{new Reflect(a());}catch(e){if(e instanceof TypeError)t+=1;}" ++
        "try{Reflect(a());}catch(e){if(e instanceof TypeError)t+=1;}" ++
        "let r=Reflect;try{r(a());}catch(e){if(e instanceof TypeError)t+=1;}" ++
        "t===3&&trace==='aaa'&&typeof r==='object';",
    "let trace='';let r=Reflect;let bad=0;" ++
        "let list={get length(){trace+='l';return 0;}};" ++
        "try{r.construct(r.has,list);}catch(e){if(e instanceof TypeError)bad+=1;}" ++
        "try{r.construct(function(){},list,r.get);}catch(e){if(e instanceof TypeError)bad+=1;}" ++
        "let b=r.get.bind(null);try{r.construct(function(){},list,b);}catch(e){if(e instanceof TypeError)bad+=1;}" ++
        "bad===3&&trace==='';",
    "let trace='';let r=Reflect;function a(){trace+='a';return 4;}" ++
        "Object.defineProperty(r,'exampleCtor',{get:function(){trace+='g';" ++
        "return function(v){trace+='c';this.v=v;};},configurable:true});" ++
        "let found=new Reflect.exampleCtor(a());found.v===4&&trace==='gac';",
    "let trace='';let r=Reflect;function a(){trace+='a';return 4;}let caught=false;" ++
        "Object.defineProperty(r,'badExampleCtor',{get:function(){trace+='g';throw 9;},configurable:true});" ++
        "try{new Reflect.badExampleCtor(a());}catch(x){caught=x===9;}" ++
        "caught&&trace==='g';",
    "let Reflect={entry:function(v){this.v=v;}};" ++
        "let found=new Reflect.entry(3);found.v===3;",
    "let q={value:5};let m=Reflect.get;let r=Reflect;" ++
        "m===r.get&&r.get(q,'value')===5&&Reflect.apply(m,undefined,[q,'value'])===5;",
};

test "ReflectConstructor ordinary methods do not acquire construction capability" {
    for (cases) |source| {
        var state: vm.State = .{};
        const result = try state.run(source, null);
        try std.testing.expect(result == .boolean and result.boolean);
    }
}
