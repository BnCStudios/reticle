//! Behavior of BigInt storage that is reclaimed while a script runs.
const std = @import("std");
const vm = @import("vm.zig");
const bigint = @import("bigint.zig");
const reclaim = @import("bigint_reclaim.zig");
const Policy = reclaim.Policy;
const testing = std.testing;

fn runWith(state: *vm.State, source: []const u8, policy: Policy) vm.Error!vm.Value {
    var phase: ?vm.FailurePhase = null;
    return state.runReclaiming(source, null, vm.default_steps, &phase, policy);
}

fn expectTrue(source: []const u8) !void {
    for ([_]Policy{ .always, .pressure }) |policy| {
        var state: vm.State = .{};
        errdefer std.debug.print("{t}: {s}\n", .{ policy, source });
        const result = try runWith(&state, source, policy);
        try testing.expect(result == .boolean and result.boolean);
    }
}

const churn = "let x=1n; const mask=(1n<<256n)-1n; for(let i=0;i<220;i++){ x=(x*3n+1n)&mask; } ";

test "a small live set outlives far more BigInts than storage can hold" {
    var expected: u256 = 1;
    for (0..220) |_| expected = expected *% 3 +% 1;
    var state: vm.State = .{};
    var buffer: [vm.bigint_decimal_capacity]u8 = undefined;
    var wanted: [80]u8 = undefined;
    const result = try state.run(churn ++ "x", null);
    try testing.expectEqualStrings(try std.fmt.bufPrint(&wanted, "{d}", .{expected}), try state.formatBigInt(result, &buffer));
    // Only x and mask are left, at 256 bits each.
    try testing.expectEqual(512 / @bitSizeOf(std.math.big.Limb), state.bigints.len);

    // The storage limit itself is what it was.
    try testing.expectEqual(2048, bigint.store_limbs);
    var unreclaimed: vm.State = .{};
    try testing.expectError(error.BigIntLimit, runWith(&unreclaimed, churn ++ "x", .never));
}

test "a live set larger than storage still fails and changes nothing" {
    for ([_]Policy{ .never, .always, .pressure }) |policy| {
        var state: vm.State = .{};
        _ = try state.run("var kept=[7n];", null);
        const before = try testing.allocator.dupe(u8, std.mem.asBytes(&state));
        defer testing.allocator.free(before);
        try testing.expectError(error.BigIntLimit, runWith(&state, "for(let i=0;i<40;i++){ kept.push(1n<<4095n); }", policy));
        try testing.expectEqualSlices(u8, before, std.mem.asBytes(&state));
        // Thirty of them fit, whichever policy runs.
        const fits = try runWith(&state, "for(let i=0;i<30;i++){ kept.push(1n<<4095n); } kept.length", policy);
        try testing.expectEqual(@as(f64, 31), fits.number);
    }
}

test "every failure after a reclaim restores exactly the earlier values" {
    const Failure = struct { source: []const u8, expected: vm.Error };
    const failures = [_]Failure{
        .{ .source = "throw 1", .expected = error.ScriptThrow },
        .{ .source = "1n/0n", .expected = error.BigIntRangeError },
        .{ .source = "missing", .expected = error.MissingBinding },
        .{ .source = "for(let i=0;i<40;i++){ table.push(1n<<4095n); }", .expected = error.BigIntLimit },
        .{ .source = "while(true){ x=x+1n; }", .expected = error.WorkLimit },
    };
    inline for (failures) |failure| {
        var state: vm.State = .{};
        const old = try state.run("var a=12345678901234567890n, table=[1n<<200n,-5n], box=Object(9n), map=new Map([[3n,4n]]); a", null);
        const before = try testing.allocator.dupe(u8, std.mem.asBytes(&state));
        defer testing.allocator.free(before);
        const source = "let x=1n; const mask=(1n<<256n)-1n; for(let i=0;i<130;i++){ x=(x*3n+1n)&mask; } a=x; table[0]=x+1n; table.push(x); map.set(3n,x); map.set(x,5n);" ++ churn_again ++ failure.source;
        for ([_]Policy{ .always, .pressure }) |policy| {
            try testing.expectError(failure.expected, runWith(&state, source, policy));
            try testing.expectEqualSlices(u8, before, std.mem.asBytes(&state));
        }
        var buffer: [vm.bigint_decimal_capacity]u8 = undefined;
        try testing.expectEqualStrings("12345678901234567890", try state.formatBigInt(old, &buffer));
        const intact = try state.run("a===12345678901234567890n && table.length===2 && table[0]===1n<<200n && table[1]===-5n && box==9n && map.get(3n)===4n && map.size===1", null);
        try testing.expect(intact.boolean);
    }
}
const churn_again = "for(let i=0;i<30;i++){ x=(x*5n+7n)&mask; } ";

const spin = "function spin(seed){ let t=seed+(1n<<512n); for(let i=0;i<12;i++){ t=t*3n+1n; } return t; } ";

test "conversion hooks reclaim while the caller holds unrooted operands" {
    try expectTrue(spin ++
        "const want=spin(2n); " ++
        "const a={valueOf(){ return spin(2n); }}, b={toString(){ spin(3n); return '41'; }}, " ++
        "c={[Symbol.toPrimitive](hint){ spin(4n); return hint==='number' ? 6n : 5n; }}; " ++
        "const r1=(7n**90n)+a, r2=(7n**91n)*BigInt(b), r3=(7n**92n)-c, r4=[7n**93n,-c,BigInt.asIntN(300,a),7n**94n]; " ++
        "r1===7n**90n+want && r2===7n**91n*41n && r3===7n**92n-6n && r4[0]===7n**93n && r4[1]===-6n && " ++
        "r4[2]===BigInt.asIntN(300,want) && r4[3]===7n**94n");
}

test "captured cells keep their current value through reclaims" {
    try expectTrue(spin ++
        "function counter(start){ let n=start, seen=[]; return { step(){ n=n*2n+1n; seen.push(n); spin(n); return n; }, get(){ return n; }, seen:seen }; } " ++
        "const c=counter(1n<<100n), d=counter(5n); let want=1n<<100n; " ++
        "for(let i=0;i<6;i++){ c.step(); want=want*2n+1n; } d.step(); spin(1n); " ++
        "c.get()===want && d.get()===11n && c.seen[5]===want && c.seen[0]===(1n<<100n)*2n+1n");
}

/// Each script is small enough to run without any reclaim and ends in a
/// string, and each keeps BigInts in a different kind of place.
const programs = [_][]const u8{
    // Bindings: block, loop, catch, closure name, defaults and patterns.
    "let a=3n**50n; { let b=a+1n; { a=b*2n; ; } a=a-b; } for(let i=0n;i<5n;i=i+1n){ a=a+i; } `${a}`",
    "function f(a=2n**70n,[b,c=a+1n]=[a*2n],{d=c*3n}={}){ ; let e=a+b+c+d; ; return e; } `${f()} ${f(1n)} ${f(1n,[2n,3n],{d:4n})}`",
    "let r=''; try { ; throw 5n**60n; } catch(e) { ; r=`${e}`; ; r=r+`${e*2n}`; } r",
    // Completion values held while later statements run.
    "function f(){ try { return 5n**61n; } finally { let q=1n; ; q=q+1n; ; } } `${f()}`",
    "let r; try { try { throw 5n**62n; } finally { let q=2n; ; q=q*q; ; } } catch(e) { ; r=e; } `${r}`",
    "function f(){ for(const v of [1n,2n,3n]){ try { ; if(v===2n) return v**80n; } finally { ; let z=v+1n; ; } } } `${f()}`",
    "let r=''; switch(3n**40n){ case 1n: r='no'; default: r='d'; ; break; case 3n**40n: ; let q=9n**30n; ; r=`${q}`; ; } r",
    // Heap: arrays, objects, accessors, boxes, collections.
    "const o={a:7n**30n,get b(){ ; return this.a+1n; },set b(v){ ; this.a=v*2n; }}; o.b=o.b; ; `${o.a} ${o.b}`",
    "const b=Object(7n**31n); ; ; const s=[b]; ; `${s[0]+1n} ${typeof s[0]}`",
    "const m=new Map([[1n,2n**90n],[2n**91n,3n]]), s=new Set([2n**92n]); ; m.set(1n,m.get(1n)+1n); ; let r=''; m.forEach((v,k)=>{ ; r=r+`${k}:${v};`; }); for(const v of s){ ; r=r+`${v}`; } r",
    // Arguments, this values and bound functions.
    "function f(){ ; let q=arguments[0]; ; q=q+arguments[1]; ; return q; } `${f(3n**70n,3n**71n)} ${f.call(null,1n,2n)} ${f.bind(null,3n**72n)(4n)}`",
    "function f(){ 'use strict'; ; const g=()=>{ ; return this*2n; }; ; return g()+this; } `${f.call(3n**73n)}`",
    "function f(){ 'use strict'; return ()=>this; } const g=f.call(3n**74n); ; ; let q=9n**20n; ; `${g()} ${q}`",
    // Native callers that hold values between callbacks.
    "const a=[5n,3n**40n,-2n,3n**39n,0n]; const m=a.map(v=>{ let t=v*v; ; return t+1n; }); const t=m.reduce((p,c)=>{ ; let s=p+c; ; return s; },0n); a.sort((p,q)=>{ ; const d=p-q; ; return d<0n?-1:d>0n?1:0; }); `${m[1]} ${t} ${a[0]} ${a[4]}`",
    "const seen=[]; const it={i:0n,[Symbol.iterator](){ return this; },next(){ ; this.i=this.i+1n; ; return {value:this.i**60n,done:this.i>3n}; },return(){ ; seen.push(4n**50n); return {}; }}; let r=''; for(const v of it){ ; r=r+`${v},`; ; if(v>2n) break; } const [p,...q]=it; ; `${r}${seen[0]}${p}${q[0]}`",
    "const r=Iterator.from([2n**80n,3n**50n,5n]).map(v=>{ ; return v*2n; }).filter(v=>{ ; return v>20n; }).toArray(); `${r[0]} ${r[1]} ${r.length}`",
    "const o={x:3n**44n}; const r=JSON.stringify({a:1,b:o},(k,v)=>{ ; const t=typeof v==='bigint' ? `${v}` : v; ; return t; }); r",
    // Conversion hooks with operands waiting in native code.
    "const h={valueOf(){ let t=2n; ; t=t**70n; ; return t; }}; `${3n**45n+h} ${[3n**46n,h*2n,3n**47n].join()} ${3n**48n>h}`",
    "class A { constructor(v){ ; this.v=v; ; } twice(){ ; return this.v*2n; } } const a=new A(3n**49n); ; `${a.twice()} ${a.v}`",
    "const add=a=>b=>{ ; return a+b; }; const f=add(3n**51n), g=add(1n); ; `${f(1n)} ${g(3n**52n)} ${f(2n)}`",
    "let n=0n, z=-0n; ; n=n+0n; function f(){ ; let q=1n; ; return 0n; } `${0n+f()} ${n===z} ${f()-z}`",
};

fn digest(policy: Policy, reclaims: *u64) !u64 {
    var hash = std.hash.Wyhash.init(0);
    for (programs, 0..) |source, index| {
        var state: vm.State = .{};
        errdefer std.debug.print("{t} program {d}: {s}\n", .{ policy, index, source });
        const result = try runWith(&state, source, policy);
        try testing.expect(result == .string);
        hash.update(result.string.slice());
        hash.update("\n");
        // A commit takes one epoch and every reclaim before it one more.
        const during = state.bigints.epoch - 2;
        if (policy == .always) try testing.expect(during != 0);
        reclaims.* += during;
    }
    return hash.final();
}

test "a reclaim at every safe point changes no result" {
    var counts: [3]u64 = @splat(0);
    const without = try digest(.never, &counts[0]);
    try testing.expectEqual(without, try digest(.always, &counts[1]));
    try testing.expectEqual(without, try digest(.pressure, &counts[2]));
    try testing.expectEqual(@as(u64, 0), counts[0]);
    try testing.expect(counts[1] > programs.len);
    try testing.expectEqual(@as(u64, 5479461220322752376), without);
}

/// Leaves exactly `free` limbs by filling a committed array directly.
fn withFree(state: *vm.State, free: usize) !void {
    const owner = (try state.run("var ballast=[]; ballast", null)).object;
    const ones: [64]std.math.big.Limb = @splat(~@as(std.math.big.Limb, 0));
    var index: u32 = 0;
    while (state.bigints.len < bigint.store_limbs - free) : (index += 1) {
        const count = @min(ones.len, bigint.store_limbs - free - state.bigints.len);
        const ref = try state.bigints.put(.{ .limbs = ones[0..count], .positive = true });
        try state.objects.put(owner, .{ .index = index }, .{ .bigint = ref });
    }
}

test "running out at any allocation leaves a valid earlier state" {
    const source =
        "var kept=[3n**80n], m=new Map([[1n,2n**70n]]); function work(v){ let t=v; for(let i=0;i<4;i++){ t=t*3n+1n; ; } return t; } " ++
        "const h={valueOf(){ return work(2n); }}; let c=work(1n); const f=()=>c; kept.push(work(7n)+h); m.set(2n,f()*2n); " ++
        "try { throw c; } catch(e) { c=e+1n; } finally { work(3n); } `${kept[0]} ${kept[1]} ${m.get(1n)} ${m.get(2n)} ${f()}`";
    var reference: vm.State = .{};
    const wanted = (try runWith(&reference, source, .never)).string;
    for ([_]Policy{ .always, .pressure, .never }) |policy| {
        var refused: usize = 0;
        var fits = false;
        for (0..160) |free| {
            var state: vm.State = .{};
            try withFree(&state, free);
            const before = try testing.allocator.dupe(u8, std.mem.asBytes(&state));
            defer testing.allocator.free(before);
            if (runWith(&state, source, policy)) |result| {
                fits = true;
                try testing.expectEqualStrings(wanted.slice(), result.string.slice());
            } else |err| {
                try testing.expectEqual(error.BigIntLimit, err);
                try testing.expect(!fits); // More room never fails later.
                refused += 1;
                try testing.expectEqualSlices(u8, before, std.mem.asBytes(&state));
                const alive = try state.run("var ok=ballast.every(v=>v>0); ok", null);
                try testing.expect(alive.boolean);
            }
        }
        try testing.expect(refused > 10 and (fits or policy == .never));
    }
}

test "a handle kept past a reclaim cannot read the value that replaced it" {
    const Keeper = struct {
        old: ?vm.Value = null,
        stale: usize = 0,
        fresh: usize = 0,

        fn call(raw: *anyopaque, _: []const u8, args: []const vm.Value, view: vm.View) ?vm.Value {
            const self: *@This() = @ptrCast(@alignCast(raw));
            var buffer: [vm.bigint_decimal_capacity]u8 = undefined;
            const text = view.formatBigInt(args[0], &buffer) catch return null;
            if (text.len == 0) return null;
            self.fresh += 1;
            if (self.old) |old| {
                if (view.formatBigInt(old, &buffer)) |_| return null else |err| {
                    if (err != error.StaleBigInt) return null;
                    self.stale += 1;
                }
            }
            self.old = args[0];
            return .undefined;
        }
    };
    var keeper: Keeper = .{};
    var state: vm.State = .{};
    var phase: ?vm.FailurePhase = null;
    _ = try state.runReclaiming(
        "let v=1n; for(let i=0;i<10;i++){ v=v*2n; probe.keep(v); }",
        .{ .ctx = &keeper, .call_with_view = Keeper.call },
        vm.default_steps,
        &phase,
        .always,
    );
    try testing.expectEqual(@as(usize, 10), keeper.fresh);
    try testing.expectEqual(@as(usize, 9), keeper.stale);
}

test "native loops do not accumulate what each callback discards" {
    // Each callback is one expression that leaves over 120 dead limbs, so only
    // the reclaim on return can drop them. Storage holds at most 16 such calls.
    try expectTrue("const big=1n<<4000n, a=Array.from({length:30},(_,i)=>i); a.every(i=>((big+BigInt(i)+1n)&255n)>=0n)");
    try expectTrue("const big=1n<<4000n, a=Array.from({length:7},(_,i)=>6-i); a.sort((p,q)=>Number(big+BigInt(p-q)+1n-1n-big)); a.join()==='0,1,2,3,4,5,6'");
}

test "locals that survived a reclaim are dropped when their function returns" {
    const wide = "a=1n<<4095n,b=1n<<4095n,c=1n<<4095n,d=1n<<4095n;";
    const sources = [_][]const u8{
        // The four locals trigger a reclaim before the return statement.
        "Array.from({length:10},(_,i)=>i).every(i=>{let " ++ wide ++ "return true;})",
        // A result kept from the same frame must not hide the dead ones.
        "Array.from({length:10},(_,i)=>i).map(i=>{let " ++ wide ++ "return d+BigInt(i);}).every((v,i)=>v===(1n<<4095n)+BigInt(i))",
    };
    for (sources) |source| for ([_]Policy{ .always, .pressure }) |policy| {
        var state: vm.State = .{};
        const result = runWith(&state, source, policy) catch |err|
            return testing.expectEqual(@as(?vm.Error, null), err);
        try testing.expect(result == .boolean and result.boolean);
    };
}

test "a return reclaims only when something besides the result is left" {
    var store: bigint.Store = .{};
    const limbs: [64]std.math.big.Limb = @splat(1);
    for (0..4) |_| _ = try store.put(.{ .limbs = &limbs, .positive = true });
    const len = store.len;
    // Already swept to this length, so a statement has nothing to do.
    try testing.expect(!reclaim.due(.pressure, &store, 0, len, null));
    try testing.expect(reclaim.due(.pressure, &store, 0, len, 0));
    try testing.expect(reclaim.due(.pressure, &store, 0, len, 64));
    try testing.expect(!reclaim.due(.pressure, &store, len - 64, len, 64));
    try testing.expect(!reclaim.due(.pressure, &store, len, len, 0));
}

test "live exceptions survive reclaims through rethrow, finally and nested try" {
    // Every `spin` makes enough dead limbs to reclaim and reuse storage.
    const cases = [_][]const u8{
        "let r; try { try { throw 3n**90n; } catch(e) { spin(1n); throw e; } } catch(e) { spin(2n); r=e; } r===3n**90n",
        "let r; try { try { throw 3n**91n; } finally { spin(1n); try { throw 5n; } catch(x) { spin(x); } spin(2n); } } catch(e) { spin(3n); r=e; } r===3n**91n",
        "let r=0n; try { throw 3n**92n; } catch(e) { try { spin(1n); throw 7n**80n; } catch(e) { spin(2n); r=e; } spin(3n); r=r+e; } finally { spin(4n); } r===3n**92n+7n**80n",
        "function f(){ try { throw 3n**93n; } catch(e) { spin(1n); return e; } finally { try { throw 1n; } catch(x) { spin(x); } } } f()===3n**93n",
        "const it={[Symbol.iterator](){ return this; },next(){ return {value:1n,done:false}; },return(){ try { throw 2n; } catch(x) { spin(x); } throw 4n; }}; " ++
            "let r; try { for(const v of it){ throw 3n**94n; } } catch(e) { spin(1n); r=e; } r===3n**94n",
    };
    for (cases) |source| {
        var script: [1024]u8 = undefined;
        try expectTrue(try std.fmt.bufPrint(&script, "{s}{s}", .{ spin, source }));
    }
}

test "deep recursion keeps each caller's operands" {
    try expectTrue("function f(n){ ; return n===0n ? 1n : n*3n**20n-f(n-1n); } let e=1n; for(let n=1n;n<=15n;n=n+1n){ e=n*3n**20n-e; } f(15n)===e");
}

test "the root lists cover values that are reached only through pointers" {
    const Fake = struct { id: u8 };
    const Node = struct { value: *Fake, next: ?*@This() };
    const Frame = struct { count: u32, name: ?*const u8, held: ?*Node, plain: Fake };
    try testing.expectEqualStrings("held", comptime reclaim.unvisited(Fake, Frame, &.{"plain"}));
    try testing.expectEqualStrings("plain", comptime reclaim.unvisited(Fake, Frame, &.{"held"}));
    try testing.expectEqualStrings("name", comptime reclaim.unvisited(Fake, Frame, &.{ "name", "held", "plain" }));
    try testing.expectEqualStrings("", comptime reclaim.unvisited(Fake, Frame, &.{ "held", "plain" }));
}
