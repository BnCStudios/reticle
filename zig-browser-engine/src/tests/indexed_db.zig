//! IndexedDB as scripts see it: the order of transactions and requests, and hostile arguments.

const std = @import("std");
const BrowserEngine = @import("engine").BrowserEngine;

const testing = std.testing;

/// `open(name)` gives a database with the stores `s` and `t`; `done` and `result` give promises.
const page = "<!doctype html><body><script>" ++
    \\var log = [], out;
    \\function result(request) { return new Promise((resolve, reject) => { request.onsuccess = () => resolve(request.result); request.onerror = () => reject(request.error); }); }
    \\function done(tx) { return new Promise((resolve, reject) => { tx.oncomplete = () => resolve(); tx.onabort = () => reject(new Error('aborted')); }); }
    \\function open(name) { const r = indexedDB.open(name, 1); r.onupgradeneeded = () => { r.result.createObjectStore('s'); r.result.createObjectStore('t'); }; return result(r); }
    \\function save(db, key, value) { const tx = db.transaction('s', 'readwrite'); tx.objectStore('s').put(value, key); return done(tx); }
    \\function keys(db) { return result(db.transaction('s').objectStore('s').getAllKeys()); }
    \\function nameOf(f) { try { f(); return 'none'; } catch (e) { return e.name; } }
++ "</script></body>";

fn openPage(allocator: std.mem.Allocator) !BrowserEngine {
    var engine = try BrowserEngine.init(allocator, .{});
    errdefer engine.deinit();
    try engine.navigateHtml("https://site.example/a", page);
    return engine;
}

/// Runs `script` in an async function that has the open database `db`, and compares what it
/// returns.
fn expect(expected: []const u8, comptime script: []const u8) !void {
    var engine = try openPage(testing.allocator);
    defer engine.deinit();
    try expectIn(&engine, expected, script);
}

fn expectIn(engine: *BrowserEngine, expected: []const u8, comptime script: []const u8) !void {
    errdefer std.debug.print("{s}\n", .{script});
    _ = try engine.evalJs("var out = 'nothing'; open('d').then(async (db) => { " ++ script ++ " }).then((v) => { out = String(v); }, (e) => { out = 'failed: ' + e.name + ' ' + e.message; });");
    try testing.expectEqualStrings(expected, (try engine.evalJs("out")).string.bytes);
}

test "saves at the same time are all kept" {
    try expect("1,2,3", "await Promise.all([save(db, 1, 'a'), save(db, 2, 'b'), save(db, 3, 'c')]); return keys(db);");
    try expect("200", "const all = []; for (let i = 0; i < 200; i++) all.push(save(db, i, i)); await Promise.all(all); return (await keys(db)).length;");
}

test "requests wait for their transaction, whatever order they are made in" {
    try expect("10",
        \\const add = () => { const tx = db.transaction('s', 'readwrite'), s = tx.objectStore('s'); s.get('n').onsuccess = (e) => { s.put((e.target.result || 0) + 1, 'n'); }; return done(tx); };
        \\await Promise.all(Array.from({ length: 10 }, add)); return result(db.transaction('s').objectStore('s').get('n'));
    );
    try expect("a",
        \\const first = db.transaction('s', 'readwrite'), second = db.transaction('s');
        \\const read = result(second.objectStore('s').get(1)); first.objectStore('s').put('a', 1); return read;
    );
}

test "a transaction sees what earlier ones wrote and nothing of later ones" {
    try expect("0,1,2",
        \\const before = keys(db); const first = save(db, 1, 'a'); const between = keys(db); const second = save(db, 2, 'b'); const after = keys(db);
        \\return [(await before).length, (await between).length, (await after).length].join();
    );
    try expect("s1 done1 s2 done2",
        \\for (const n of [1, 2]) { const tx = db.transaction('s', 'readwrite'); tx.objectStore('s').put(n, n).onsuccess = () => log.push('s' + n); tx.oncomplete = () => log.push('done' + n); }
        \\await keys(db); return log.join(' ');
    );
}

test "a transaction lives while it has requests or its page waits for settled promises" {
    try expect("6",
        \\const tx = db.transaction('s', 'readwrite'), s = tx.objectStore('s'); s.put(5, 'n');
        \\s.get('n').onsuccess = (e) => { s.put(e.target.result + 1, 'n'); };
        \\await done(tx); return result(db.transaction('s').objectStore('s').get('n'));
    );
    try expect("150",
        \\const tx = db.transaction('s', 'readwrite'), s = tx.objectStore('s');
        \\for (let i = 0; i < 150; i++) { await result(s.put(i, i)); await null; }
        \\return result(s.count());
    );
    try expect("TransactionInactiveError",
        \\const tx = db.transaction('s', 'readwrite'), s = tx.objectStore('s'); await done(tx); return nameOf(() => s.put(1, 1));
    );
    try expect("TransactionInactiveError 1",
        \\const tx = db.transaction('s', 'readwrite'), s = tx.objectStore('s'); s.put(1, 1); tx.commit();
        \\const name = nameOf(() => s.put(2, 2)); await done(tx); return name + ' ' + (await keys(db)).join();
    );
}

test "transactions without requests complete in order and hold up nobody" {
    try expect("a b c",
        \\for (const n of ['a', 'b', 'c']) db.transaction('s', 'readwrite').oncomplete = () => log.push(n);
        \\await keys(db); return log.join(' ');
    );
}

test "an aborted transaction tells its requests and lets the next one run" {
    try expect("AbortError aborted 2",
        \\const tx = db.transaction('s', 'readwrite'); const waiting = db.transaction('s', 'readwrite'); save(db, 2, 'b');
        \\const request = tx.objectStore('s').put('a', 1);
        \\request.onsuccess = () => log.push('success'); request.onerror = () => log.push(request.error.message); tx.onabort = () => log.push('aborted');
        \\tx.abort(); waiting.objectStore('s').put('c', 3); waiting.abort();
        \\log.push(await keys(db)); return log.join(' ');
    );
}

test "an exception in one handler keeps no other from being called" {
    try expect("2 done 1,2",
        \\const tx = db.transaction('s', 'readwrite'), s = tx.objectStore('s');
        \\s.put(1, 1).onsuccess = () => { throw new Error('mine'); }; s.put(2, 2).onsuccess = () => log.push('2');
        \\await done(tx); log.push('done'); log.push(await keys(db)); return log.join(' ');
    );
}

test "a database is deleted when its transactions are over" {
    try expect("saved true 1 0",
        \\await open('first'); const other = await open('other');
        \\const tx = db.transaction('s', 'readwrite'); tx.objectStore('s').put(1, 1);
        \\result(indexedDB.deleteDatabase('first')); const late = save(other, 1, 1);
        \\const deleted = result(indexedDB.deleteDatabase('d')); const again = open('d');
        \\tx.oncomplete = () => log.push('saved');
        \\log.push(await deleted); await late; log.push(await keys(other)); log.push((await keys(await again)).length);
        \\return log.join(' ');
    );
}

test "a page that goes away leaves no transaction behind" {
    var engine = try openPage(testing.allocator);
    defer engine.deinit();
    try expectIn(&engine, "saved", "await save(db, 1, 'a'); return 'saved';");
    // Its handler ends the drain, so that the transactions stay open.
    try testing.expectError(error.InstructionLimitExceeded, engine.evalJs(
        "open('d').then((db) => { const s = db.transaction('s', 'readwrite').objectStore('s'); s.put('b', 2).onsuccess = () => { while (true) {} }; s.put('c', 3); save(db, 4, 'd'); })",
    ));
    try engine.navigateHtml("https://site.example/b", page);
    try expectIn(&engine, "1,5", "await save(db, 5, 'e'); return keys(db);");
}

test "transactions go on after a failure of the engine" {
    var engine = try openPage(testing.allocator);
    defer engine.deinit();
    try testing.expectError(error.InstructionLimitExceeded, engine.evalJs(
        "open('d').then((db) => { const s = db.transaction('s', 'readwrite').objectStore('s'); s.put('b', 2).onsuccess = () => { while (true) {} }; s.put('c', 3); save(db, 4, 'd').then(() => { out = 'saved'; }); })",
    ));
    // Nothing else of the page asks for IndexedDB.
    _ = try engine.tickTimers(1);
    try testing.expectEqualStrings("saved", (try engine.evalJs("out")).string.bytes);
    try expectIn(&engine, "2,3,4,5", "await save(db, 5, 'e'); return keys(db);");
}

test "numbers that do not fit are a TypeError" {
    try expect("TypeError TypeError TypeError TypeError TypeError TypeError none none",
        \\return [1e30, 0, -1, NaN, Infinity, null, undefined, '7'].map((v) => nameOf(() => indexedDB.open('v' + v, v))).join(' ');
    );
    try expect("TypeError TypeError TypeError TypeError",
        \\const s = db.transaction('s').objectStore('s');
        \\return [() => s.getAll(null, 1e300), () => s.getAllKeys(null, -1), () => s.getAll(null, 4294967296), () => s.getAll(null, NaN)].map(nameOf).join(' ');
    );
    try expect("1 2 2", "await save(db, 1, 'a'); await save(db, 2, 'b'); const s = db.transaction('s').objectStore('s'); " ++
        "return [(await result(s.getAll(null, 1.9))).length, (await result(s.getAll(null, 0))).length, (await result(s.getAll())).length].join(' ');");
}

test "numbers that script puts in place of ids do no harm" {
    for ([_][]const u8{ "1e300", "-1", "NaN", "-Infinity", "0", "4294967296" }) |id| {
        var engine = try openPage(testing.allocator);
        defer engine.deinit();
        const script = try std.fmt.allocPrint(testing.allocator,
            \\open('d').then((db) => {{
            \\  const tx = db.transaction('s', 'readwrite'), s = tx.objectStore('s');
            \\  s.__zbe_tx_id = {s}; tx.__zbe_tx_id = {s};
            \\  nameOf(() => s.put(1, 1)); nameOf(() => s.getAll()); nameOf(() => s.createIndex('i', 'k')); nameOf(() => s.index('i').get(1)); nameOf(() => tx.commit()); nameOf(() => tx.abort());
            \\}})
        , .{ id, id });
        defer testing.allocator.free(script);
        _ = try engine.evalJs(script);
        try expectIn(&engine, "5", "await save(db, 5, 'e'); return (await keys(db)).filter((k) => k !== 1).join();");
    }
}

test "script that runs while a value is stored cannot change where it goes" {
    try expect("TransactionInactiveError 9",
        \\const tx = db.transaction('s', 'readwrite'), s = tx.objectStore('s');
        \\const name = nameOf(() => s.put({ toJSON() { tx.abort(); db.transaction('t', 'readwrite').objectStore('s'); save(db, 9, 9); return 1; } }, 1));
        \\return name + ' ' + (await keys(db)).join();
    );
}

test "arguments that are not keys are refused" {
    try expect("DataError DataError DataError TypeError",
        \\const s = db.transaction('s', 'readwrite').objectStore('s');
        \\return [() => s.put(1, {}), () => s.getAll({}), () => s.count(NaN), () => db.transaction('s', 'versionchange')].map(nameOf).join(' ');
    );
}

test "a store leads to its transaction" {
    try expect("true v,w",
        \\const promisify = (r) => new Promise((resolve, reject) => { r.oncomplete = r.onsuccess = () => resolve(r.result); r.onabort = r.onerror = () => reject(r.error); });
        \\const store = (mode) => db.transaction('s', mode).objectStore('s');
        \\const set = (k, v) => { const s = store('readwrite'); s.put(v, k); return promisify(s.transaction); };
        \\const tx = db.transaction('s'); const same = tx.objectStore('s').transaction === tx;
        \\await set('k', 'v'); await Promise.all([set('l', 'w')]);
        \\return same + ' ' + [await promisify(store('readonly').get('k')), await promisify(store('readonly').get('l'))];
    );
}

test "running out of memory leaves IndexedDB usable" {
    var fail_at: usize = 0;
    while (true) : (fail_at += 1) {
        errdefer std.debug.print("allocation {d}\n", .{fail_at});
        var failing = testing.FailingAllocator.init(testing.allocator, .{});
        var engine = try openPage(failing.allocator());
        defer engine.deinit();
        _ = try engine.evalJs("var db; open('d').then((v) => { db = v; });");
        failing.fail_index = failing.alloc_index + fail_at;
        const result = engine.evalJs("save(db, 1, 'a'); save(db, 2, 'b'); indexedDB.deleteDatabase('x');");
        failing.fail_index = std.math.maxInt(usize);
        if (result) |_| {} else |err| try testing.expectEqual(error.OutOfMemory, err);
        try expectIn(&engine, "5", "await save(db, 5, 'e'); return (await keys(db)).filter((k) => k > 2).join();");
        if (!failing.has_induced_failure) break;
    }
    try testing.expect(fail_at > 10);
}
