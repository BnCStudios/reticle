//! Set methods that take another set.

const support = @import("support.zig");

const helpers =
    \\const a = new Set([1, 2, 3, 4]), b = new Set([5, 4, 2]);
    \\const like = (size, has, keys) => ({ size, has, keys });
    \\
;

test "results and their order" {
    try support.expectAll(&.{
        .{ helpers ++ "[...a.union(b)].join() + '|' + [...a.intersection(b)].join() + '|' + [...a.difference(b)].join() + '|' + [...a.symmetricDifference(b)].join()", "1,2,3,4,5|4,2|1,3|1,3,5" },
        .{ helpers ++ "[...b.intersection(a)].join() + '|' + [...b.difference(a)].join()", "4,2|5" },
        .{ helpers ++ "[new Set([2]).isSubsetOf(a), a.isSubsetOf(b), a.isSupersetOf(new Set([3, 1])), b.isSupersetOf(a), a.isSupersetOf(new Set([9])), a.isDisjointFrom(b), a.isDisjointFrom(new Set([7])), new Set([7]).isDisjointFrom(a)].join()", "true,false,true,false,false,false,true,true" },
        .{ helpers ++ "[...a.union(new Map([[8, 9]]))].join()", "1,2,3,4,8" },
        .{ helpers ++ "Object.is([...new Set().union(like(1, () => true, () => [-0].values()))][0], 0)", "true" },
        .{ helpers ++ "class S extends Set {} [new S([1]).union(b).constructor === Set, Set.prototype.union.length, Set.prototype.isSubsetOf.name].join()", "true,1,isSubsetOf" },
    });
}

test "what the argument must have" {
    try support.expectAll(&.{
        .{ helpers ++ "[t(() => a.union([1])), t(() => a.union(5)), t(() => a.union(like(NaN, () => 1, () => 1))), t(() => a.union(like(-1, () => 1, () => 1))), t(() => a.union(like(1, 2, () => 1))), t(() => a.union(like(1, () => 1, 2))), t(() => a.union(like(1n, () => 1, () => 1)))].join()", "TypeError,TypeError,TypeError,RangeError,TypeError,TypeError,TypeError" },
        .{ helpers ++ "t(() => Set.prototype.union.call(new Map(), a))", "TypeError" },
        // The size decides which method is called.
        .{ helpers ++ "const log = []; const l = (n) => like(n, (x) => { log.push(x); return x === 2; }, () => { log.push('keys'); return [2].values(); }); a.intersection(l(4)); a.intersection(l(3.9)); a.intersection(l(Infinity)); log.join()", "1,2,3,4,keys,1,2,3,4" },
        .{ helpers ++ "let closed = 0; const l = like(1, () => true, () => ({ next: () => ({ value: 99 }), return() { closed++; return {}; } })); [a.isSupersetOf(l), closed].join()", "false,1" },
    });
}

test "script changes the set on the way" {
    try support.expectAll(&.{
        .{ helpers ++ "const seen = []; const l = like(9, (x) => { seen.push(x); if (x === 1) { a.delete(1); a.delete(2); a.add(2); } return true; }, () => 1); a.isSubsetOf(l) + seen.join()", "true1,3,4,2" },
        .{ helpers ++ "const seen = []; const l = like(9, (x) => { seen.push(x); a.clear(); return true; }, () => 1); [...a.difference(l)].join() + '|' + seen.join()", "2,3,4|1" },
        .{ helpers ++ "const l = like(1, () => 1, function* () { a.delete(1); yield 1; a.add(6); yield 6; }); [...a.symmetricDifference(l)].join()", "1,2,3,4" },
    });
}
