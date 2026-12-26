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
    // With the budget of the script engine itself, as some of these scripts are endless.
    var engine = try BrowserEngine.init(allocator, .{ .limits = .{ .js = .{} } });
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
    for (0..100) |_| {
        const out = (try engine.evalJs("out")).string.bytes;
        if (!std.mem.eql(u8, out, "nothing")) break;
        _ = try engine.tickTimers(16);
    }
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

test "a value is cloned before it is stored, while its transaction is inactive" {
    try expect("TransactionInactiveError TransactionInactiveError 9",
        \\const tx = db.transaction('s', 'readwrite'), s = tx.objectStore('s'); let inside;
        \\const name = nameOf(() => s.put({ get a() { inside = nameOf(() => s.put(1, 1)); tx.abort(); save(db, 9, 9); return 1; } }, 1));
        \\return inside + ' ' + name + ' ' + (await keys(db)).join();
    );
    try expect("InvalidStateError 1 2 0",
        \\const tx = db.transaction(['s', 't'], 'readwrite'), s = tx.objectStore('s'); let inside;
        \\s.put({ get a() { inside = nameOf(() => tx.commit()); s.name = 't'; s.__zbe_tx_id = 0; return 1; } }, 1); s.name = 's';
        \\const again = tx.objectStore('s'); again.put({ b: 2 }, 2);
        \\const value = (await result(again.get(1))).a; const n = await result(again.count());
        \\return [inside, value, n, await result(tx.objectStore('t').count())].join(' ');
    );
    try expect("DataCloneError DataCloneError 7 1,2 true",
        \\const s = db.transaction('s', 'readwrite').objectStore('s'), names = [{ toJSON() { return 1; } }, () => 1].map((v) => nameOf(() => s.put(v, 1)));
        \\class Point { constructor() { this.x = 7; } toJSON() { return 'own'; } }
        \\s.put(new Point(), 1); const list = [1, 2]; s.put(list, 2); list.push(3);
        \\return [...names, (await result(s.get(1))).x, await result(s.get(2)), (await result(s.get(3))) === undefined].join(' ');
    );
}

test "a failed request aborts its transaction unless script prevents it" {
    const setup = "await save(db, 1, 'a'); const tx = db.transaction('s', 'readwrite'), s = tx.objectStore('s'); s.put('b', 2); const failing = s.add('c', 1); const later = s.put('d', 3); " ++
        "tx.oncomplete = () => log.push('complete'); tx.onabort = (e) => log.push('abort ' + tx.error.message); later.onerror = () => log.push('later ' + later.error.message); later.onsuccess = () => log.push('stored'); ";
    const end = " await keys(db); log.push(await keys(db)); return log.join(', ');";
    try expect("later AbortError, abort ConstraintError, 1", setup ++ end);
    try expect("request, tx true, db, later AbortError, later on tx, abort ConstraintError, 1", setup ++
        "failing.onerror = () => log.push('request'); tx.onerror = (e) => log.push(e.target === failing ? 'tx ' + (e.currentTarget === tx) : 'later on tx'); db.onerror = (e) => { if (e.target === failing) log.push('db'); };" ++ end);
    try expect("prevented true, stored, complete, 1,2,3", setup ++ "failing.onerror = (e) => { e.preventDefault(); log.push('prevented ' + e.defaultPrevented); };" ++ end);
    try expect("stored, complete, 1,2,3", setup ++ "tx.onerror = (e) => { e.preventDefault(); };" ++ end);
    try expect("later AbortError, abort ConstraintError, 1", setup ++ "failing.onerror = (e) => { e.stopPropagation(); }; tx.onerror = (e) => { if (e.target === failing) e.preventDefault(); };" ++ end);
    try expect("later AbortError, abort AbortError, 1", setup ++ "failing.onerror = () => { throw new Error('mine'); };" ++ end);
    try expect("ConstraintError aborted 1",
        \\await save(db, 1, 'a'); const tx = db.transaction('s', 'readwrite'), over = done(tx); let name;
        \\try { await result(tx.objectStore('s').add('b', 1)); } catch (e) { name = e.message; }
        \\try { await over; } catch (e) { name += ' ' + e.message; } return name + ' ' + (await keys(db));
    );
}

test "requests of an upgrade are answered before it ends" {
    const open_other = "const r = indexedDB.open('u', 1); r.onsuccess = () => log.push('open'); r.onerror = () => log.push('error ' + r.error.message); let s; const wait = () => save(db, 1, 1); ";
    try expect("2, open, 1,2", open_other ++
        \\r.onupgradeneeded = () => { s = r.result.createObjectStore('s'); s.put({ get a() { return nameOf(() => s.put(1, 9)); } }, 1); s.count().onsuccess = (e) => { s.put('b', e.target.result + 1).onsuccess = (e) => log.push(e.target.result); }; };
        \\await wait(); log.push(await keys(r.result)); return log.join(', ');
    );
    try expect("later AbortError, error AbortError, 0", open_other ++
        \\r.onupgradeneeded = () => { s = r.result.createObjectStore('s'); s.add('a', 1); s.add('b', 1); const later = s.put('c', 2); later.onerror = () => log.push('later ' + later.error.message); };
        \\await wait(); log.push((await indexedDB.databases()).filter((d) => d.name === 'u').length); return log.join(', ');
    );
    try expect("open, 1,2", open_other ++
        \\r.onupgradeneeded = () => { s = r.result.createObjectStore('s'); s.add('a', 1); s.add('b', 1).onerror = (e) => e.preventDefault(); s.put('c', 2); };
        \\await wait(); log.push(await keys(r.result)); return log.join(', ');
    );
}

test "what an upgrade made does not reach the next one" {
    try expect("InvalidStateError InvalidStateError InvalidStateError InvalidStateError TransactionInactiveError TransactionInactiveError TransactionInactiveError TransactionInactiveError | kept, new | 1",
        \\let old, tried; const upgrade = (name, version, run) => { const r = indexedDB.open(name, version); r.onupgradeneeded = () => run(r.result); return result(r); };
        \\await upgrade('one', 1, (d) => { const store = d.createObjectStore('kept'); old = { d, store, index: store.createIndex('i', 'k') }; });
        \\const two = await upgrade('two', 1, (d) => {
        \\  d.createObjectStore('kept').put({ k: 1 }, 1);
        \\  tried = [() => old.d.createObjectStore('wrong'), () => old.d.deleteObjectStore('kept'), () => old.store.createIndex('wrong', 'k'), () => old.store.index('i'), () => old.store.put(2, 2), () => old.store.clear(), () => old.store.count(), () => old.index.count()].map(nameOf);
        \\  d.createObjectStore('new');
        \\});
        \\const names = ['kept', 'wrong', 'new'].filter((n) => nameOf(() => two.transaction(n)) === 'none');
        \\return [tried.join(' '), names.join(', '), await keys2(two)].join(' | ');
        \\function keys2(d) { return result(d.transaction('kept').objectStore('kept').getAllKeys()); }
    );
}

test "a closed database and one that is being upgraded start no transaction" {
    try expect("InvalidStateError InvalidStateError", "db.__zbe_idb_closed = false; db.close(); let during; const r = indexedDB.open('u', 1); r.onupgradeneeded = () => { r.result.createObjectStore('s'); during = nameOf(() => r.result.transaction('s')); }; await result(r); return nameOf(() => db.transaction('s')) + ' ' + during;");
}

test "the error of a request goes to the database that its transaction is of" {
    try expect("real", "await save(db, 1, 1); const tx = db.transaction('s', 'readwrite'); db.onerror = () => log.push('real'); tx.db = { onerror() { log.push('forged'); } }; tx.objectStore('s').add(1, 1); try { await done(tx); } catch {} return log.join();");
}

test "requests without end give control back to the host" {
    for ([_][]const u8{
        // One transaction that never runs out of requests.
        "const s = db.transaction('s').objectStore('s'); const again = () => { n++; if (!stop) s.get(1).onsuccess = again; }; again();",
        // With promises between the requests.
        "const s = db.transaction('s').objectStore('s'); (async () => { while (!stop) { await result(s.get(1)); n++; } })();",
        // Two that take turns, and each time make the next one of the other.
        "const go = (a, b) => { n++; if (!stop) db.transaction(a, 'readwrite').objectStore(a).put(1, 1).onsuccess = () => go(b, a); }; go('s', 't'); go('t', 's');",
        "const a = db.transaction('s').objectStore('s'), b = db.transaction('s').objectStore('s'); for (const s of [a, b]) { const again = () => { n++; if (!stop) s.getAll().onsuccess = again; }; again(); }",
        // Every event renews the instruction budget.
        "document.addEventListener('x', () => {}); const s = db.transaction('s').objectStore('s'); const again = () => { n++; document.dispatchEvent(new Event('x')); if (!stop) s.get(1).onsuccess = again; }; again();",
    }) |chain| {
        errdefer std.debug.print("{s}\n", .{chain});
        var engine = try openPage(testing.allocator);
        defer engine.deinit();
        const script = try std.fmt.allocPrint(testing.allocator, "var n = 0, stop = false, timer = 0, database; open('d').then((db) => {{ database = db; {s} }}); setTimeout(() => {{ timer++; }}, 20);", .{chain});
        defer testing.allocator.free(script);
        _ = try engine.evalJs(script);
        const first = (try engine.evalJs("n")).number;
        try testing.expect(first > 50 and first < 600);
        // One timer is enough for all that is asked for meanwhile, next to that of the page.
        for (0..3) |_| _ = try engine.evalJs("database.transaction('s').objectStore('s').count(); 0");
        try testing.expectEqual(2, engine.state.timers.activeCount());
        _ = try engine.tickTimers(40);
        const second = (try engine.evalJs("n")).number;
        try testing.expect(second > first);
        try testing.expectEqual(1, (try engine.evalJs("timer")).number);
        _ = try engine.evalJs("stop = true; save(database, 5, 5).then(() => { out = 'saved'; });");
        _ = try engine.tickTimers(40);
        try testing.expectEqualStrings("saved", (try engine.evalJs("out")).string.bytes);
        try testing.expectEqual(0, engine.state.timers.activeCount());
        for (&engine.state.bridge.storage_host.?.open_txs) |*slot| try testing.expect(!slot.in_use);
    }
}

test "long work ends, however many turns it takes" {
    try expect("4000",
        \\const s = db.transaction('s', 'readwrite').objectStore('s'); s.put(0, 'n');
        \\return new Promise((resolve) => { let n = 0; const again = () => { if (++n === 4000) resolve(n); else s.get('n').onsuccess = again; }; again(); });
    );
    try expect("3000", "const s = db.transaction('s').objectStore('s'); let n = 0; for (; n < 3000; n++) await result(s.count()); return n;");
    try expect("2000 1999",
        \\const tx = db.transaction('s', 'readwrite'), s = tx.objectStore('s'); for (let i = 0; i < 1000; i++) s.put(i, i);
        \\s.count().onsuccess = () => { for (let i = 1000; i < 2000; i++) s.put(i, i); };
        \\await done(tx); const all = await keys(db); return all.length + ' ' + all[1999];
    );
}

test "a page that takes all timers or cancels them stops only itself" {
    var engine = try openPage(testing.allocator);
    defer engine.deinit();
    _ = engine.evalJs(
        "var n = 0; for (let i = 0; i < 256; i++) setTimeout(() => {}, 100000); open('d').then((db) => { const s = db.transaction('s').objectStore('s'); const again = () => { n++; s.get(1).onsuccess = again; }; again(); });",
    ) catch {};
    try testing.expect((try engine.evalJs("n")).number > 50);
    try engine.navigateHtml("https://site.example/b", page);
    _ = engine.evalJs(
        "var n = 0; for (let i = 0; i < 256; i++) setTimeout(() => {}, 100000); document.addEventListener('x', () => {}); open('d').then((db) => { const s = db.transaction('s').objectStore('s'); const again = () => { n++; document.dispatchEvent(new Event('x')); s.get(1).onsuccess = again; }; again(); });",
    ) catch {};
    try testing.expect((try engine.evalJs("n")).number > 50);
    try engine.navigateHtml("https://site.example/b", page);
    _ = try engine.evalJs("var n = 0, stop = false; open('d').then((db) => { const s = db.transaction('s').objectStore('s'); const again = () => { n++; if (!stop) s.get(1).onsuccess = again; }; again(); }); ");
    _ = try engine.evalJs("stop = true; for (let i = 0; i < 1000; i++) clearTimeout(i);");
    try expectIn(&engine, "5", "await save(db, 5, 'e'); return keys(db);");
}

test "work goes on after a failure of the engine dropped its turn" {
    const endless = "for (;;) {}";
    for ([_][]const u8{
        // In a job that ran before the turn, with others behind it.
        "Promise.resolve().then(() => { " ++ endless ++ " }); Promise.resolve().then(() => {}); db.transaction('s', 'readwrite').objectStore('s').put(1, 1);",
        "db.transaction('s', 'readwrite').objectStore('s').put(1, 1); Promise.resolve().then(() => { " ++ endless ++ " }); Promise.resolve().then(() => {});",
        // In the turn itself, with others behind it.
        "db.transaction('s', 'readwrite').objectStore('s').put(1, 1).onsuccess = () => { Promise.resolve().then(() => {}); " ++ endless ++ " };",
    }) |script| {
        errdefer std.debug.print("{s}\n", .{script});
        var engine = try openPage(testing.allocator);
        defer engine.deinit();
        _ = try engine.evalJs("var db; open('d').then((d) => { db = d; });");
        try testing.expectError(error.InstructionLimitExceeded, engine.evalJs(script));
        _ = try engine.evalJs("save(db, 2, 2).then(() => keys(db)).then((k) => { out = String(k); });");
        _ = try engine.tickTimers(16);
        _ = try engine.tickTimers(16);
        try testing.expectEqualStrings("1,2", (try engine.evalJs("String(out)")).string.bytes);
        for (&engine.state.bridge.storage_host.?.open_txs) |*slot| try testing.expect(!slot.in_use);
    }
}

test "a page that was stopped before still gets its answers" {
    var engine = try BrowserEngine.init(testing.allocator, .{ .limits = .{ .js = .{ .max_instructions = 400_000, .min_instructions = 100_000 } } });
    defer engine.deinit();
    try engine.navigateHtml("https://site.example/a", page);
    for (0..3) |_| try testing.expectError(error.InstructionLimitExceeded, engine.evalJs("for (;;);"));
    try expectIn(&engine, "5", "await save(db, 5, 'e'); return keys(db);");
}

test "arguments that are not keys are refused" {
    try expect("DataError DataError DataError DataError TypeError NotFoundError NotFoundError",
        \\const tx = db.transaction('s', 'readwrite'), s = tx.objectStore('s');
        \\return [() => s.put(1, {}), () => s.put(1), () => s.getAll({}), () => s.count(NaN), () => db.transaction('s', 'versionchange'), () => tx.objectStore('t'), () => s.index('i')].map(nameOf).join(' ');
    );
    try expect("ReadOnlyError ReadOnlyError ReadOnlyError",
        \\const s = db.transaction('s').objectStore('s'); return [() => s.put(1, 1), () => s.delete(1), () => s.clear()].map(nameOf).join(' ');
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
