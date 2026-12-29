//! BigInt semantics: conversions, coercion order, built-in shape, wrapper
//! objects, size-proportional instruction cost, and a seeded differential test
//! against `std.math.big.int`.

const std = @import("std");
const js = @import("../root.zig");
const testing = std.testing;
const bigint = js.bigint;
const JsBigInt = bigint.JsBigInt;

// ---------------------------------------------------------------------------
// Script-level behavior
// ---------------------------------------------------------------------------

const Case = struct { src: []const u8, want: []const u8 };

/// Evaluate every case in a fresh engine. BigInts render with an `n` suffix and
/// a thrown error renders as its name, so each mismatch is a plain assertion.
fn expectCases(cases: []const Case) !void {
    for (cases) |case| {
        var eng = try js.Engine.init(testing.allocator, .{});
        defer eng.deinit();
        const got = if (eng.eval(case.src)) |val| blk: {
            const text = try val.formatAlloc(testing.allocator);
            defer testing.allocator.free(text);
            const suffix = if (val == .bigint) "n" else "";
            break :blk try std.fmt.allocPrint(testing.allocator, "{s}{s}", .{ text, suffix });
        } else |err| blk: {
            const name = if (err == error.JsException and eng.lastException() != null and eng.lastException().? == .err)
                eng.lastException().?.err.name
            else
                @errorName(err);
            break :blk try testing.allocator.dupe(u8, name);
        };
        defer testing.allocator.free(got);
        testing.expectEqualStrings(case.want, got) catch |err| {
            std.debug.print("case: {s}\n", .{case.src});
            return err;
        };
    }
}

test "BigInt to Number rounds once, half to even" {
    try expectCases(&.{
        .{ .src = "Number((2n**53n+1n)*2n**64n+1n) === 2**117+2**65", .want = "true" },
        .{ .src = "Number(-((2n**53n+1n)*2n**64n+1n)) === -(2**117+2**65)", .want = "true" },
        // Exactly halfway: ties go to the even mantissa.
        .{ .src = "Number((2n**53n+1n)*2n**64n) === 2**117", .want = "true" },
        .{ .src = "Number((2n**53n+3n)*2n**64n) === 2**117+2**66", .want = "true" },
        .{ .src = "Number(2n**53n+1n) === 2**53", .want = "true" },
        .{ .src = "Number(2n**64n-1n) === 2**64", .want = "true" },
        // The largest finite value and the first one that rounds to infinity.
        .{ .src = "Number(2n**1024n-2n**970n-1n) === (2-2**-52)*2**1023", .want = "true" },
        .{ .src = "Number(2n**1024n-2n**970n)", .want = "Infinity" },
        .{ .src = "Number(-(2n**1024n))", .want = "-Infinity" },
    });
}

test "BigInt.asUintN and asIntN accept widths beyond the limb budget" {
    try expectCases(&.{
        .{ .src = "BigInt.asUintN(5000,1n)", .want = "1n" },
        .{ .src = "BigInt.asUintN(2**53-1,7n)", .want = "7n" },
        .{ .src = "BigInt.asUintN(5000,2n**4095n) === 2n**4095n", .want = "true" },
        .{ .src = "BigInt.asUintN(1000000,-1n)", .want = "RangeError" },
        .{ .src = "BigInt.asUintN(4097,-1n)", .want = "RangeError" },
        .{ .src = "BigInt.asUintN(4096,-1n) + 1n", .want = "RangeError" },
        .{ .src = "BigInt.asUintN(4096,-1n) >> 4095n", .want = "1n" },
        .{ .src = "BigInt.asIntN(5000,1n)", .want = "1n" },
        .{ .src = "BigInt.asIntN(1000000,-1n)", .want = "-1n" },
        .{ .src = "BigInt.asIntN(2**53-1,-(2n**4095n)) === -(2n**4095n)", .want = "true" },
        .{ .src = "BigInt.asIntN(64,2n**63n) === -(2n**63n)", .want = "true" },
        .{ .src = "BigInt.asIntN(64,-(2n**63n)) === -(2n**63n)", .want = "true" },
        .{ .src = "BigInt.asIntN(64,-(2n**63n)-1n) === 2n**63n-1n", .want = "true" },
        .{ .src = "BigInt.asIntN(1,1n)", .want = "-1n" },
        .{ .src = "BigInt.asUintN(5000,0n)", .want = "0n" },
    });
}

test "BigInt.asUintN bits argument follows ToIndex" {
    try expectCases(&.{
        .{ .src = "BigInt.asUintN(-0.9,1n)", .want = "0n" },
        .{ .src = "BigInt.asIntN(-0.9,1n)", .want = "0n" },
        .{ .src = "BigInt.asUintN(2.9,7n)", .want = "3n" },
        .{ .src = "BigInt.asUintN({valueOf(){return 3}},255n)", .want = "7n" },
        .{ .src = "BigInt.asUintN({toString(){return '2'}},255n)", .want = "3n" },
        .{ .src = "BigInt.asUintN([4],255n)", .want = "15n" },
        .{ .src = "BigInt.asUintN(undefined,255n)", .want = "0n" },
        .{ .src = "BigInt.asUintN('foo',255n)", .want = "0n" },
        .{ .src = "BigInt.asUintN(-1,1n)", .want = "RangeError" },
        .{ .src = "BigInt.asUintN(2**53,1n)", .want = "RangeError" },
        .{ .src = "BigInt.asUintN(Infinity,1n)", .want = "RangeError" },
        .{ .src = "BigInt.asUintN(-Infinity,1n)", .want = "RangeError" },
        .{ .src = "BigInt.asUintN(1n,1n)", .want = "TypeError" },
        .{ .src = "BigInt.asUintN(Object(1n),1n)", .want = "TypeError" },
        .{ .src = "BigInt.asUintN(Symbol('1'),1n)", .want = "TypeError" },
    });
}

test "BigInt.asUintN value argument follows ToBigInt after the bits argument" {
    try expectCases(&.{
        .{ .src = "BigInt.asUintN(2,\"1\")", .want = "1n" },
        .{ .src = "BigInt.asIntN(2,\"3\")", .want = "-1n" },
        .{ .src = "BigInt.asUintN(8,true)", .want = "1n" },
        .{ .src = "BigInt.asUintN(8,[\"300\"])", .want = "44n" },
        .{ .src = "BigInt.asUintN(8,Object(257n))", .want = "1n" },
        .{ .src = "BigInt.asUintN(8,1)", .want = "TypeError" },
        .{ .src = "BigInt.asUintN(8,null)", .want = "TypeError" },
        .{ .src = "BigInt.asUintN(8)", .want = "TypeError" },
        .{ .src = "BigInt.asUintN(8,\"x\")", .want = "SyntaxError" },
        .{ .src = "let l=''; BigInt.asUintN({valueOf(){l+='b';return 8}},{valueOf(){l+='v';return 1n}}); l", .want = "bv" },
        .{ .src = "let l=''; BigInt.asIntN({valueOf(){l+='b';return 8}},{valueOf(){l+='v';return 1n}}); l", .want = "bv" },
        // An invalid width is reported before the value is touched.
        .{ .src = "let l='none'; try { BigInt.asUintN(-1,{valueOf(){l='touched';return 1n}}) } catch (e) {} l", .want = "none" },
    });
}

test "BigInt() applies ToPrimitive exactly once with a number hint" {
    try expectCases(&.{
        .{ .src = "BigInt([])", .want = "0n" },
        .{ .src = "BigInt([12])", .want = "12n" },
        .{ .src = "BigInt([1,2])", .want = "SyntaxError" },
        .{ .src = "BigInt({})", .want = "SyntaxError" },
        .{ .src = "BigInt({valueOf(){return 7}})", .want = "7n" },
        .{ .src = "BigInt({valueOf(){return {}},toString(){return '9'}})", .want = "9n" },
        .{ .src = "BigInt({valueOf(){return {}},toString(){return {}}})", .want = "TypeError" },
        .{ .src = "BigInt({valueOf(){return 1.5}})", .want = "RangeError" },
        .{ .src = "let n=0; const o={[Symbol.toPrimitive](h){n++;return h==='number'?5n:0n}}; [BigInt(o),n].join()", .want = "5,1" },
        .{ .src = "let n=0; const o=Object.defineProperty({},Symbol.toPrimitive,{get(){n++;return ()=>'6'}}); [BigInt(o),n].join()", .want = "6,1" },
        .{ .src = "BigInt({[Symbol.toPrimitive]:null,valueOf(){return 3}})", .want = "3n" },
        .{ .src = "BigInt({[Symbol.toPrimitive]:1})", .want = "TypeError" },
        .{ .src = "BigInt({[Symbol.toPrimitive](){return {}}})", .want = "TypeError" },
        .{ .src = "BigInt({[Symbol.toPrimitive](){throw new RangeError('x')}})", .want = "RangeError" },
        .{ .src = "BigInt()", .want = "TypeError" },
        .{ .src = "BigInt(null)", .want = "TypeError" },
        .{ .src = "BigInt(Symbol())", .want = "TypeError" },
        // A self-containing array stringifies the cycle as empty.
        .{ .src = "const a=[]; a.push(a); BigInt(a)", .want = "0n" },
        .{ .src = "let a=[]; for (let i=0;i<2000;i++) a=[a]; BigInt(a)", .want = "RangeError" },
        // A plain call from inside a native constructor is not `new BigInt`.
        .{ .src = "let r; new Promise(()=>{ r=BigInt(4) }); r", .want = "4n" },
        .{ .src = "new BigInt(4)", .want = "TypeError" },
    });
}

test "array elements convert to strings with ToString" {
    try expectCases(&.{
        .{ .src = "BigInt([{toString(){return '42'}}])", .want = "42n" },
        .{ .src = "BigInt([[{toString(){return 42n}}]])", .want = "42n" },
        .{ .src = "[{toString(){return 'a'}},[{toString(){return 'b'}}],null].toString()", .want = "a,b," },
        .{ .src = "[{toString(){return 'a'}},{[Symbol.toPrimitive](h){return h}}].join('-')", .want = "a-string" },
        .{ .src = "[{toString(){return {}},valueOf(){return 7}}].toString()", .want = "7" },
        .{ .src = "[Symbol()].toString()", .want = "TypeError" },
        .{ .src = "[[Symbol()]].join()", .want = "TypeError" },
        .{ .src = "[{toString(){return Symbol()}}].toString()", .want = "TypeError" },
        .{ .src = "[{toString(){return {}},valueOf(){return {}}}].toString()", .want = "TypeError" },
        .{ .src = "[{toString(){throw new RangeError('x')}}].toString()", .want = "RangeError" },
        .{ .src = "[Object.create(null)].toString()", .want = "TypeError" },
        .{ .src = "[1,'a',true,2n,Object(3n),{},new Map(),new Error('e'),/x/g,new Uint8Array(2)].toString()", .want = "1,a,true,2,3,[object Object],[object Map],Error: e,/x/g,0,0" },
        .{ .src = "[new Proxy({},{}),new Proxy([1],{})].toString()", .want = "[object Object],1" },
        // An override on a nested array wins; other own properties change nothing.
        .{ .src = "const a=[1]; a.toString=()=>'x'; [a,2].toString()", .want = "x,2" },
        .{ .src = "const a=[1]; a.join=()=>'y'; [a,2].toString()", .want = "y,2" },
        .{ .src = "const a=[1,2]; a.tag=1; [a,3].toString()", .want = "1,2,3" },
        .{ .src = "const a=[42]; a.tag=1; BigInt(a)", .want = "42n" },
        // Conversion methods run once each, in order, and may resize the array.
        .{ .src = "let l=''; const e=n=>({toString(){l+=n;return n}}); [e('a'),[e('b')],e('c')].toString()+l", .want = "a,b,cabc" },
        .{ .src = "const a=[{toString(){a.length=0;return 'x'}},1,2]; a.toString()", .want = "x,," },
        .{ .src = "const a=[{toString(){for(let i=0;i<500;i++)a.push(i);return 'x'}},1]; a.toString()", .want = "x,1" },
        // The cycle and depth guards see through user methods.
        .{ .src = "const a=[1]; a.push({toString(){return '<'+a.toString()+'>'}}); a.toString()", .want = "1,<>" },
        .{ .src = "const a=[1]; a.push(a,[a]); a.join('-')", .want = "1--" },
        .{ .src = "let a=[{toString(){return 'x'}}]; for (let i=0;i<2000;i++) a=[a]; a.toString()", .want = "RangeError" },
        // A throwing element leaves no array marked as in progress.
        .{ .src = "let bad=true; const a=[{toString(){if(bad)throw 1;return 'ok'}}]; try{a.toString()}catch(e){} bad=false; a.toString()", .want = "ok" },
    });
}

test "Array.prototype.toString rejects nullish receivers" {
    try expectCases(&.{
        .{ .src = "Array.prototype.toString.call(null)", .want = "TypeError" },
        .{ .src = "Array.prototype.toString.call(undefined)", .want = "TypeError" },
        .{ .src = "Array.prototype.toString.call(1)", .want = "[object Number]" },
        .{ .src = "Array.prototype.toString.call({join(){return 'j'}})", .want = "j" },
    });
}

test "BigInt string conversion trims every ECMA-262 whitespace code point" {
    try expectCases(&.{
        .{ .src = "BigInt(\"\\u00a01\")", .want = "1n" },
        .{ .src = "BigInt(\"\\ufeff\\u1680 2 \\u2028\\u2029\")", .want = "2n" },
        .{ .src = "BigInt(\"\\u2000\\u2001\\u2002\\u2003\\u2004\\u2005\\u2006\\u2007\\u2008\\u2009\\u200a-3\\u202f\\u205f\\u3000\")", .want = "-3n" },
        .{ .src = "BigInt(\"\\u3000\\u00a0\")", .want = "0n" },
        .{ .src = "1n == \"\\u00a01\\u00a0\"", .want = "true" },
        // Not whitespace: U+180E, U+200B, U+0085.
        .{ .src = "BigInt(\"\\u180e1\")", .want = "SyntaxError" },
        .{ .src = "BigInt(\"1\\u200b\")", .want = "SyntaxError" },
        .{ .src = "BigInt(\"\\u00851\")", .want = "SyntaxError" },
        .{ .src = "BigInt(\"1\\u00a02\")", .want = "SyntaxError" },
        // Malformed text is a syntax error however long its valid prefix is.
        .{ .src = "BigInt(\"9\".repeat(2000)+\"x\")", .want = "SyntaxError" },
        .{ .src = "BigInt(\"9\".repeat(2000))", .want = "RangeError" },
    });
}

test "BigInt built-ins have their specified shape" {
    try expectCases(&.{
        .{ .src = "BigInt.prototype[Symbol.toStringTag]", .want = "BigInt" },
        .{ .src = "const d=Object.getOwnPropertyDescriptor(BigInt.prototype,Symbol.toStringTag); [d.writable,d.enumerable,d.configurable].join()", .want = "false,false,true" },
        .{ .src = "(123n).toLocaleString()", .want = "123" },
        .{ .src = "BigInt.prototype.toLocaleString.call(1)", .want = "TypeError" },
        .{ .src = "[BigInt.length,BigInt.asIntN.length,BigInt.asUintN.length].join()", .want = "1,2,2" },
        .{ .src = "const p=BigInt.prototype; [p.toString.length,p.valueOf.length,p.toLocaleString.length].join()", .want = "0,0,0" },
        .{ .src = "const p=BigInt.prototype; [BigInt.name,BigInt.asIntN.name,BigInt.asUintN.name,p.toString.name,p.valueOf.name,p.toLocaleString.name].join()", .want = "BigInt,asIntN,asUintN,toString,valueOf,toLocaleString" },
        .{ .src = "const d=Object.getOwnPropertyDescriptor(BigInt,'length'); [d.value,d.writable,d.enumerable,d.configurable].join()", .want = "1,false,false,true" },
        .{ .src = "const d=Object.getOwnPropertyDescriptor(BigInt.asUintN,'name'); [d.value,d.writable,d.enumerable,d.configurable].join()", .want = "asUintN,false,false,true" },
        .{ .src = "const d=Object.getOwnPropertyDescriptor(BigInt,'prototype'); [d.writable,d.enumerable,d.configurable].join()", .want = "false,false,false" },
        .{ .src = "const d=Object.getOwnPropertyDescriptor(BigInt.prototype,'toString'); [d.writable,d.enumerable,d.configurable].join()", .want = "true,false,true" },
        .{ .src = "(1n).constructor === BigInt", .want = "true" },
        .{ .src = "Object.getPrototypeOf(1n) === BigInt.prototype", .want = "true" },
        .{ .src = "[Object.isFrozen(1n),Object.isSealed(1n),Object.isExtensible(1n)].join()", .want = "true,true,false" },
        .{ .src = "(255n).toString({valueOf(){return 16}})", .want = "ff" },
        .{ .src = "(255n).toString(16n)", .want = "TypeError" },
        .{ .src = "(255n).toString(null)", .want = "RangeError" },
        .{ .src = "BigInt.prototype.toJSON=function(){return this.toString()}; JSON.stringify({a:12n})", .want = "{\"a\":\"12\"}" },
    });
}

test "BigInt wrapper objects" {
    try expectCases(&.{
        .{ .src = "typeof Object(1n)", .want = "object" },
        .{ .src = "Object(1n) instanceof BigInt", .want = "true" },
        .{ .src = "Object.prototype.toString.call(Object(1n))", .want = "[object BigInt]" },
        .{ .src = "Object(5n).valueOf()", .want = "5n" },
        .{ .src = "Object(255n).toString(16)", .want = "ff" },
        .{ .src = "`${Object(7n)}` + String(Object(8n))", .want = "78" },
        .{ .src = "BigInt(Object(6n))", .want = "6n" },
        .{ .src = "Number(Object(6n))", .want = "6" },
        .{ .src = "const o=Object(1n); Object(o) === o", .want = "true" },
        .{ .src = "Object(0n) ? 1 : 2", .want = "1" },
        .{ .src = "Object(2n) + 1n", .want = "3n" },
        .{ .src = "7n % Object(4n)", .want = "3n" },
        .{ .src = "-Object(2n)", .want = "-2n" },
        .{ .src = "let x=Object(2n); x++; x", .want = "3n" },
        .{ .src = "Object(1n) == 1n", .want = "true" },
        .{ .src = "Object(1n) === 1n", .want = "false" },
        .{ .src = "Object(1n) == Object(1n)", .want = "false" },
        .{ .src = "Object(1n) == null", .want = "false" },
        .{ .src = "Object(1n) < 2", .want = "true" },
        .{ .src = "+Object(1n)", .want = "TypeError" },
        .{ .src = "Object(1n) + 1", .want = "TypeError" },
        .{ .src = "Object(1n) >>> 0n", .want = "TypeError" },
        .{ .src = "JSON.stringify(Object(1n))", .want = "TypeError" },
        .{ .src = "structuredClone(Object(9n)).valueOf()", .want = "9n" },
    });
}

test "postfix update yields the converted old value" {
    try expectCases(&.{
        .{ .src = "let x=Object(2n); const old=x++; old===2n && x===3n", .want = "true" },
        .{ .src = "let x=Object(2n); const old=x--; old===2n && x===1n", .want = "true" },
        .{ .src = "const o={x:Object(2n)}; const old=o.x++; old===2n && o.x===3n", .want = "true" },
        .{ .src = "let n=0; let x=Object(2n); x[Symbol.toPrimitive]=()=>{n++;return 5n}; const old=x++; [old,x,n].join()", .want = "5,6,1" },
        .{ .src = "let x=Object(2n); (++x)===3n && x===3n", .want = "true" },
        .{ .src = "let x='5'; const old=x++; old===5 && x===6", .want = "true" },
    });
}

test "structuredClone of a BigInt wrapper ignores its own properties" {
    try expectCases(&.{
        .{ .src = "const x=Object(9n); x.extra=()=>1; const y=structuredClone(x); y.valueOf()===9n && !Object.hasOwn(y,'extra')", .want = "true" },
        .{ .src = "let n=0; const x=Object(9n); Object.defineProperty(x,'g',{enumerable:true,get(){n++;return 1}}); const y=structuredClone(x); [y.valueOf(),n,Object.hasOwn(y,'g')].join()", .want = "9,0,false" },
        .{ .src = "const x=Object(9n); x.tag=1; const y=structuredClone([x,x]); y[0]===y[1] && y[0]!==x && y[0] instanceof BigInt && y[0].tag===undefined", .want = "true" },
        .{ .src = "structuredClone({a:1,b:Object(2n)}).a", .want = "1" },
    });
}

test "BigInt parsing stops at the limb limit" {
    // Room for the limb limit, far less than the 10,382 limbs the text needs.
    var scratch: [4 * bigint.default_max_limbs * @sizeOf(u64)]u8 = undefined;
    const nines: [200_000]u8 = @splat('9');
    var fba = std.heap.FixedBufferAllocator.init(&scratch);
    try testing.expectError(error.BigIntLimitExceeded, bigint.parseString(testing.allocator, fba.allocator(), &nines, bigint.default_max_limbs));
    fba.reset();
    try testing.expectError(error.BigIntLimitExceeded, bigint.parseLiteral(testing.allocator, fba.allocator(), &nines, bigint.default_max_limbs));
    try expectCases(&.{
        .{ .src = "BigInt(\"9\".repeat(200000))", .want = "RangeError" },
        .{ .src = "BigInt(\"9\".repeat(200000)+\"x\")", .want = "SyntaxError" },
        .{ .src = "1n < \"9\".repeat(200000)", .want = "true" },
    });
}

test "BigInt operators coerce the other operand" {
    try expectCases(&.{
        .{ .src = "1n + {valueOf(){return 2n}}", .want = "3n" },
        .{ .src = "1n + [2]", .want = "12" },
        .{ .src = "3n * {valueOf(){return 2}}", .want = "TypeError" },
        .{ .src = "2n > {valueOf(){return 1n}}", .want = "true" },
        .{ .src = "2n == {valueOf(){return 2n}}", .want = "true" },
        .{ .src = "2n == [2]", .want = "true" },
        .{ .src = "let l=''; ({valueOf(){l+='a';return 1n}}) - Object(1n); l", .want = "a" },
        .{ .src = "1n < Symbol()", .want = "TypeError" },
        .{ .src = "1n == Symbol()", .want = "false" },
        .{ .src = "1n < undefined", .want = "false" },
        // Strings beyond the limb budget still order by magnitude and sign.
        .{ .src = "1n < \"9\".repeat(2000)", .want = "true" },
        .{ .src = "1n > \"-\"+\"9\".repeat(2000)", .want = "true" },
        .{ .src = "1n == \"9\".repeat(2000)", .want = "false" },
        .{ .src = "1n < \"9\".repeat(2000)+\"x\"", .want = "false" },
    });
}

test "BigInt division sign and floor shift" {
    try expectCases(&.{
        .{ .src = "-7n % 3n", .want = "-1n" },
        .{ .src = "7n % -3n", .want = "1n" },
        .{ .src = "-(2n**200n+7n) % 2n**100n", .want = "-7n" },
        .{ .src = "-7n / 3n", .want = "-2n" },
        .{ .src = "-5n >> 1n", .want = "-3n" },
        .{ .src = "-(2n**200n+1n) >> 200n", .want = "-2n" },
        .{ .src = "-(2n**200n) >> 200n", .want = "-1n" },
        // Zero stays zero for any shift count.
        .{ .src = "0n << 2n**64n", .want = "0n" },
        .{ .src = "0n >> -(2n**64n)", .want = "0n" },
        .{ .src = "1n << 2n**64n", .want = "RangeError" },
        .{ .src = "-1n >> 2n**64n", .want = "-1n" },
    });
}

// ---------------------------------------------------------------------------
// Instruction cost
// ---------------------------------------------------------------------------

/// Instructions charged for `expr` with `x` and `y` of `bits` and `bits / 2` bits.
fn costOf(expr: []const u8, bits: usize) !usize {
    var eng = try js.Engine.init(testing.allocator, .{});
    defer eng.deinit();
    const setup = try std.fmt.allocPrint(
        testing.allocator,
        "var x=(1n<<{d}n)-1n, y=x>>{d}n, z=x+0n, s=x.toString(), t='0x'+x.toString(16), o=[x];",
        .{ bits, bits / 2 },
    );
    defer testing.allocator.free(setup);
    _ = try eng.eval(setup);
    eng.resetInstructionCount();
    _ = try eng.eval(expr);
    return eng.inner.instruction_count;
}

test "BigInt work is charged in proportion to operand size" {
    const exprs = [_][]const u8{
        "x + y",                    "x - y",     "x * y",                 "x / y",     "x % y",
        "x ** 2n",                  "-x",        "~x",                    "x++",       "x--",
        "x & y",                    "x | y",     "x ^ y",                 "x << 1n",   "x >> 1n",
        "x == z",                   "x != z",    "x === z",               "x !== z",   "x < z",
        "x <= z",                   "x > z",     "x >= z",                "x == s",    "x < s",
        "x.toString()",             "String(x)", "'' + x",                "`${x}`",    "x.toString(2)",
        "BigInt.asUintN(5000, x)",  "Number(x)", "BigInt.asIntN(64, -x)", "BigInt(s)", "BigInt(t)",
        "x.toLocaleString()",       "String(o)", "x == 1",                "x / 3n",    "BigInt([x])",
        "1n << BigInt(s.length*3)",
    };
    for (exprs) |expr| {
        const small = try costOf(expr, 64);
        const medium = try costOf(expr, 512);
        const large = try costOf(expr, 2000);
        testing.expect(small < medium and medium < large) catch |err| {
            std.debug.print("{s}: {d} {d} {d}\n", .{ expr, small, medium, large });
            return err;
        };
    }

    // Literals are parsed on every evaluation.
    var eng = try js.Engine.init(testing.allocator, .{});
    defer eng.deinit();
    _ = try eng.eval("1n");
    const short = eng.inner.instruction_count;
    eng.resetInstructionCount();
    const digits: [512]u8 = @splat('f');
    _ = try eng.eval("0x" ++ digits ++ "n");
    try testing.expect(eng.inner.instruction_count > short);
}

test "BigInt loops exhaust the instruction budget by work done" {
    var eng = try js.Engine.init(testing.allocator, .{ .max_instructions = 50_000 });
    defer eng.deinit();
    _ = try eng.eval("var x=(1n<<4000n)-1n, y=(1n<<2000n)-1n, i=0;");
    eng.resetInstructionCount();
    try testing.expectError(error.InstructionLimitExceeded, eng.eval("for (; i < 1000; i++) x % y;"));
    eng.resetInstructionCount();
    try testing.expect((try eng.getGlobal("i")).?.number < 100);
}

fn oomWorkload(alloc: std.mem.Allocator) !void {
    var eng = try js.Engine.init(alloc, .{});
    defer eng.deinit();
    const res = try eng.eval(
        \\const o = { [Symbol.toPrimitive]() { return "0x7fffffffffffffffff"; } };
        \\const v = BigInt(o);
        \\v == "\u00a02361183241434822606847" && ~v < -1.5 && Object(v) + 1n == 2n ** 71n &&
        \\  BigInt([[v]]) === v && BigInt.asUintN("70", [v]) === 2n ** 70n - 1n;
    );
    try testing.expect(res == .bool_val and res.bool_val);
}

test "BigInt FailingAllocator OOM sweep has zero leaks" {
    try testing.checkAllAllocationFailures(testing.allocator, oomWorkload, .{});
}

// ---------------------------------------------------------------------------
// Differential test against std.math.big.int
// ---------------------------------------------------------------------------

const Managed = std.math.big.int.Managed;
const Const = std.math.big.int.Const;
const max_limbs = bigint.default_max_limbs;
const max_bits = max_limbs * 64;

const diff_ops = 120_000;
const diff_seed: u64 = 0x6b1d_2024_0b16_1234;
/// SHA-256 over every operation, operand, and result. It must not depend on the
/// optimization mode, CPU, or operating system.
const diff_transcript = "00d9effe0fb9fcd289b375aa018b7e7315ec496bfe1195a1a2631c3cb05b466b";

const Op = enum {
    add,
    sub,
    mul,
    div_rem,
    pow,
    bit_and,
    bit_or,
    bit_xor,
    bit_not,
    neg,
    shl,
    shr,
    compare,
    as_uint_n,
    as_int_n,
    to_string,
    parse,
    to_f64,
    from_f64,
    compare_f64,
};

const Differ = struct {
    arena: std.mem.Allocator,
    state: u64,
    hash: std.crypto.hash.sha2.Sha256 = .init(.{}),

    fn next(self: *Differ) u64 {
        self.state +%= 0x9e3779b97f4a7c15;
        var z = self.state;
        z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
        z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
        return z ^ (z >> 31);
    }

    fn below(self: *Differ, n: u64) u64 {
        return self.next() % n;
    }

    /// Limb counts skew small but reach the limit; bit patterns favor carry,
    /// borrow, and power-of-two boundaries.
    fn operand(self: *Differ, limb_cap: usize) !*JsBigInt {
        const cap: u64 = switch (self.below(16)) {
            0 => 0,
            1...9 => 3,
            10...13 => 9,
            14 => 33,
            else => max_limbs,
        };
        const n: usize = @intCast(@min(self.below(cap + 1), limb_cap));
        const limbs = try self.arena.alloc(u64, n);
        const pattern = self.below(6);
        for (limbs) |*l| l.* = switch (pattern) {
            0, 1 => self.next(),
            2 => std.math.maxInt(u64),
            3 => 0,
            4 => if (self.below(3) == 0) self.next() else 0,
            else => if (self.below(2) == 0) std.math.maxInt(u64) else 0,
        };
        if (n > 0) {
            if (pattern == 3) limbs[n - 1] = @as(u64, 1) << @intCast(self.below(64));
            if (pattern == 0) limbs[n - 1] >>= @intCast(self.below(64));
            if (self.below(4) == 0) limbs[0] ^= 1;
        }
        return bigint.makeFromSlice(self.arena, self.below(2) == 0, limbs, max_limbs);
    }

    fn put(self: *Differ, v: u64) void {
        var buf: [8]u8 = undefined;
        std.mem.writeInt(u64, &buf, v, .little);
        self.hash.update(&buf);
    }

    fn putInt(self: *Differ, bi: *const JsBigInt) void {
        self.put(@intFromBool(bi.negative));
        self.put(bi.limbs.len);
        for (bi.limbs) |l| self.put(l);
    }

    fn ref(self: *Differ, bi: *const JsBigInt) !Managed {
        return toConst(bi).toManaged(self.arena);
    }

    fn fresh(self: *Differ) !Managed {
        return Managed.init(self.arena);
    }

    fn pow2(self: *Differ, bits: usize) !Managed {
        const base = try Managed.initSet(self.arena, 1);
        var r = try self.fresh();
        try r.shiftLeft(&base, bits);
        return r;
    }

    /// `want` is exact; results beyond the limb limit must be rejected.
    fn check(self: *Differ, got: bigint.BigIntError!*JsBigInt, want: Managed) !void {
        if (want.toConst().bitCountAbs() > max_bits) {
            try testing.expectError(error.BigIntLimitExceeded, got);
            self.put(std.math.maxInt(u64));
            return;
        }
        const res = try got;
        const limbs = want.limbs[0..want.len()];
        const want_limbs = if (want.eqlZero()) limbs[0..0] else limbs;
        try testing.expectEqualSlices(u64, want_limbs, res.limbs);
        try testing.expectEqual(!want.isPositive() and !want.eqlZero(), res.negative);
        self.putInt(res);
    }

    fn checkOrder(self: *Differ, want: std.math.Order, got: ?std.math.Order) !void {
        try testing.expectEqual(@as(?std.math.Order, want), got);
        self.put(@backingInt(want) +% 1);
    }

    /// `Managed.toString` misplaces digits of multi-limb values when a digit does
    /// not evenly divide a limb (radix 8 and 32), so those split off one digit per
    /// division instead.
    fn refString(self: *Differ, a: *const Managed, radix: u8) ![]u8 {
        if (radix != 8 and radix != 32) return a.toString(self.arena, radix, .lower);
        if (a.eqlZero()) return self.arena.dupe(u8, "0");
        var digits: std.ArrayListUnmanaged(u8) = .empty;
        var rest = try a.clone();
        rest.abs();
        const divisor = try Managed.initSet(self.arena, radix);
        while (!rest.eqlZero()) {
            var q = try self.fresh();
            var r = try self.fresh();
            try q.divTrunc(&r, &rest, &divisor);
            try digits.append(self.arena, std.fmt.digitToChar(try r.toInt(u8), .lower));
            rest = q;
        }
        if (!a.isPositive()) try digits.append(self.arena, '-');
        std.mem.reverse(u8, digits.items);
        return digits.items;
    }

    fn floorMod(self: *Differ, a: *const Managed, m: *const Managed) !Managed {
        var q = try self.fresh();
        var r = try self.fresh();
        try q.divFloor(&r, a, m);
        return r;
    }

    fn step(self: *Differ, op: Op) !void {
        const al = self.arena;
        const a = try self.operand(max_limbs);
        const ra = try self.ref(a);
        self.put(@backingInt(op));
        self.putInt(a);
        var want = try self.fresh();
        switch (op) {
            .add, .sub, .mul, .bit_and, .bit_or, .bit_xor => {
                // Sometimes reuse `a` to reach the cancellation paths.
                const b = if (self.below(12) == 0) try bigint.makeFromSlice(al, self.below(2) == 0, a.limbs, max_limbs) else try self.operand(max_limbs);
                const rb = try self.ref(b);
                self.putInt(b);
                switch (op) {
                    .add => {
                        try want.add(&ra, &rb);
                        try self.check(bigint.add(al, al, a, b, max_limbs), want);
                    },
                    .sub => {
                        try want.sub(&ra, &rb);
                        try self.check(bigint.sub(al, al, a, b, max_limbs), want);
                    },
                    .mul => {
                        try want.mul(&ra, &rb);
                        try self.check(bigint.mul(al, al, a, b, max_limbs), want);
                    },
                    .bit_and => {
                        try want.bitAnd(&ra, &rb);
                        try self.check(bigint.bitBinary(al, al, a, b, .bit_and, max_limbs), want);
                    },
                    .bit_or => {
                        try want.bitOr(&ra, &rb);
                        try self.check(bigint.bitBinary(al, al, a, b, .bit_or, max_limbs), want);
                    },
                    .bit_xor => {
                        try want.bitXor(&ra, &rb);
                        try self.check(bigint.bitBinary(al, al, a, b, .bit_xor, max_limbs), want);
                    },
                    else => unreachable,
                }
            },
            .div_rem => {
                const b = try self.operand(@max(1, a.limbs.len));
                self.putInt(b);
                if (b.isZero()) {
                    try testing.expectError(error.DivisionByZero, bigint.divRem(al, al, a, b, max_limbs));
                    return;
                }
                const rb = try self.ref(b);
                var rem = try self.fresh();
                try want.divTrunc(&rem, &ra, &rb);
                const got = try bigint.divRem(al, al, a, b, max_limbs);
                try self.check(got.quot, want);
                try self.check(got.rem, rem);
            },
            .pow => {
                const base = try self.operand(4);
                const e = self.below(70);
                self.putInt(base);
                self.put(e);
                const exp = try bigint.fromU64(al, e);
                const rbase = try self.ref(base);
                try want.pow(&rbase, @intCast(e));
                try self.check(bigint.pow(al, al, base, exp, max_limbs), want);
            },
            .bit_not => {
                try want.addScalar(&ra, 1);
                want.negate();
                try self.check(bigint.bitNot(al, al, a, max_limbs), want);
            },
            .neg => {
                try want.copy(ra.toConst());
                want.negate();
                try self.check(bigint.neg(al, a, max_limbs), want);
            },
            .shl, .shr => {
                const count = self.below(if (self.below(4) == 0) max_bits + 100 else 200);
                const reversed = self.below(3) == 0;
                self.put(count);
                self.put(@intFromBool(reversed));
                const mag = try bigint.fromU64(al, count);
                const shift = if (reversed) try bigint.neg(al, mag, max_limbs) else mag;
                // Both directions are defined as multiplication or floor division by 2^count.
                const scale = try self.pow2(@intCast(count));
                if ((op == .shl) != (reversed and count != 0)) {
                    try want.mul(&ra, &scale);
                } else {
                    var rem = try self.fresh();
                    try want.divFloor(&rem, &ra, &scale);
                }
                const f = if (op == .shl) &bigint.shl else &bigint.shr;
                try self.check(f(al, al, a, shift, max_limbs), want);
            },
            .compare => {
                const b = if (self.below(3) == 0) try bigint.makeFromSlice(al, self.below(2) == 0, a.limbs, max_limbs) else try self.operand(max_limbs);
                self.putInt(b);
                const order = toConst(a).order(toConst(b));
                try self.checkOrder(order, bigint.cmp(a, b));
                try testing.expectEqual(order == .eq, bigint.eql(a, b));
            },
            .as_uint_n, .as_int_n => {
                const bits = self.below(if (self.below(4) == 0) max_bits + 100 else 200);
                self.put(bits);
                const modulus = try self.pow2(@intCast(bits));
                want = try self.floorMod(&ra, &modulus);
                if (op == .as_int_n and bits > 0) {
                    const half = try self.pow2(@intCast(bits - 1));
                    if (want.order(half) != .lt) try want.sub(&want, &modulus);
                }
                const f = if (op == .as_uint_n) &bigint.asUintN else &bigint.asIntN;
                try self.check(f(al, al, bits, a, max_limbs), want);
            },
            .to_string => {
                const radix: u8 = @intCast(2 + self.below(35));
                self.put(radix);
                const text = try bigint.toString(al, al, a, radix);
                try testing.expectEqualStrings(try self.refString(&ra, radix), text);
                self.hash.update(text);
            },
            .parse => {
                const Form = struct { radix: u8, prefix: []const u8 };
                const forms = [_]Form{
                    .{ .radix = 10, .prefix = "" },
                    .{ .radix = 16, .prefix = "0x" },
                    .{ .radix = 8, .prefix = "0O" },
                    .{ .radix = 2, .prefix = "0b" },
                };
                const form = forms[@intCast(self.below(forms.len))];
                try want.copy(ra.toConst());
                // Prefixed forms have no sign in the string grammar.
                if (form.radix != 10) want.abs();
                const digits = try self.refString(&want, form.radix);
                if (self.below(2) == 0) {
                    for (digits) |*c| c.* = std.ascii.toUpper(c.*);
                }
                const text = try std.fmt.allocPrint(al, "\u{a0}\t{s}{s}\u{2028}", .{ form.prefix, digits });
                self.hash.update(text);
                try self.check(bigint.parseString(al, al, text, max_limbs), want);
            },
            .to_f64 => {
                const wide = try self.floatOperand();
                self.putInt(wide);
                const got = wide.toF64();
                const expected: f64 = (try self.ref(wide)).toFloat(f64, .nearest_even)[0];
                try testing.expectEqual(@as(u64, @bitCast(expected)), @as(u64, @bitCast(got)));
                self.put(@bitCast(got));
            },
            .from_f64 => {
                const num = self.integralFloat();
                self.put(@bitCast(num));
                try setFloat(&want, num);
                try self.check(bigint.fromF64(al, num, max_limbs), want);
            },
            .compare_f64 => {
                const wide = try self.floatOperand();
                self.putInt(wide);
                // Probe the nearest double, its neighbors, and halves around it.
                const near = wide.toF64();
                const num = switch (self.below(5)) {
                    0 => near,
                    1 => std.math.nextAfter(f64, near, std.math.inf(f64)),
                    2 => std.math.nextAfter(f64, near, -std.math.inf(f64)),
                    3 => near + 0.5,
                    else => near - 0.5,
                };
                self.put(@bitCast(num));
                const order: std.math.Order = if (std.math.isInf(num))
                    (if (num > 0) .lt else .gt)
                else blk: {
                    const floor = @floor(num);
                    try setFloat(&want, floor);
                    const o = toConst(wide).order(want.toConst());
                    break :blk if (o == .eq and floor != num) .lt else o;
                };
                try self.checkOrder(order, try bigint.cmpWithF64(al, wide, num));
            },
        }
    }

    /// Up to 1088 bits, frequently one bit away from a rounding tie.
    fn floatOperand(self: *Differ) !*JsBigInt {
        if (self.below(2) == 0) return self.operand(17);
        const mantissa = (self.next() >> 11) | (@as(u64, 1) << 52);
        const shift = self.below(980);
        var r = try Managed.initSet(self.arena, mantissa);
        try r.shiftLeft(&r, 1);
        try r.addScalar(&r, self.below(2));
        try r.shiftLeft(&r, @intCast(shift));
        switch (self.below(3)) {
            0 => {},
            1 => try r.addScalar(&r, 1),
            else => try r.addScalar(&r, -1),
        }
        return bigint.makeFromSlice(self.arena, self.below(2) == 0, r.limbs[0..r.len()], max_limbs);
    }

    fn integralFloat(self: *Differ) f64 {
        const exp = 1023 + self.below(1024);
        const frac = self.next() & ((@as(u64, 1) << 52) - 1);
        const sign = self.below(2) << 63;
        return @trunc(@as(f64, @bitCast(sign | (exp << 52) | frac)));
    }
};

fn toConst(bi: *const JsBigInt) Const {
    if (bi.isZero()) return .{ .limbs = &.{0}, .positive = true };
    return .{ .limbs = bi.limbs, .positive = !bi.negative };
}

/// Exact for the integral values used here, built without `std`'s float path so
/// that `fromF64` is checked against plain shifting.
fn setFloat(out: *Managed, num: f64) !void {
    const bits: u64 = @bitCast(@abs(num));
    if (bits == 0) return out.set(0);
    const exp: i32 = @as(i32, @intCast(bits >> 52)) - 1075;
    const mantissa = (bits & ((@as(u64, 1) << 52) - 1)) | (@as(u64, 1) << 52);
    if (exp < 0) {
        try out.set(mantissa >> @intCast(-exp));
    } else {
        try out.set(mantissa);
        try out.shiftLeft(out, @intCast(exp));
    }
    if (num < 0) out.negate();
}

test "BigInt arithmetic matches std.math.big.int" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    var d = Differ{ .arena = arena.allocator(), .state = diff_seed };
    const op_count = std.enums.values(Op).len;
    for (0..diff_ops) |i| {
        _ = arena.reset(.retain_capacity);
        const op: Op = @fromBackingInt(@intCast(i % op_count));
        const before = d.state;
        d.step(op) catch |err| {
            std.debug.print("operation {d} ({s}), generator state 0x{x}\n", .{ i, @tagName(op), before });
            return err;
        };
    }
    const digest = d.hash.finalResult();
    try testing.expectEqualStrings(diff_transcript, &std.fmt.bytesToHex(digest, .lower));
}
