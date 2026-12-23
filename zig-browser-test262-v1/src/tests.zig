//! Tests of the pure parts, on small authored fixtures.

const std = @import("std");
const test262 = @import("test262");

const meta = test262.meta;
const plan = test262.plan;
const wire = test262.wire;
const judge = test262.judge;
const report = test262.report;
const cdp = test262.cdp;

const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const expectEqualStrings = std.testing.expectEqualStrings;
const expectError = std.testing.expectError;

const Arena = struct {
    state: std.heap.ArenaAllocator = .init(std.testing.allocator),

    fn alloc(self: *Arena) std.mem.Allocator {
        return self.state.allocator();
    }
};

fn expectList(expected: []const []const u8, actual: []const []const u8) !void {
    try expectEqual(expected.len, actual.len);
    for (expected, actual) |e, a| try expectEqualStrings(e, a);
}

test "frontmatter: inline lists, negative block and ignored prose" {
    var arena: Arena = .{};
    defer arena.state.deinit();
    const m = try meta.parse(arena.alloc(),
        \\// Copyright
        \\/*---
        \\esid: sec-x
        \\description: >
        \\  flags: [module] is only prose here
        \\info: |
        \\  negative:
        \\    phase: runtime
        \\flags: [generated, onlyStrict, async]
        \\includes: [propertyHelper.js, compareArray.js]
        \\features: [BigInt, Symbol.toPrimitive]
        \\negative:
        \\  phase: parse
        \\  type: SyntaxError
        \\---*/
        \\$DONOTEVALUATE();
    );
    try expect(m.has(.onlyStrict) and m.has(.generated) and m.has(.async));
    try expect(!m.has(.module));
    try expectList(&.{ "propertyHelper.js", "compareArray.js" }, m.includes);
    try expect(m.hasFeature("BigInt") and !m.hasFeature("Symbol"));
    try expectEqual(meta.Phase.parse, m.negative.?.phase);
    try expectEqualStrings("SyntaxError", m.negative.?.type);
}

test "frontmatter: block lists, split flow lists, comments and quotes" {
    var arena: Arena = .{};
    defer arena.state.deinit();
    const m = try meta.parse(arena.alloc(),
        \\/*---
        \\flags:
        \\  - noStrict # why
        \\includes:
        \\- a.js
        \\- "b.js"
        \\features: [One,
        \\  Two,
        \\]
        \\---*/
    );
    try expect(m.has(.noStrict));
    try expectList(&.{ "a.js", "b.js" }, m.includes);
    try expectList(&.{ "One", "Two" }, m.features);
}

test "frontmatter: CR and CRLF line endings" {
    var arena: Arena = .{};
    defer arena.state.deinit();
    for ([_][]const u8{ "/*---\rflags: [raw]\rfeatures: [A]\r---*/\r", "/*---\r\nflags: [raw]\r\nfeatures: [A]\r\n---*/\r\n" }) |text| {
        const m = try meta.parse(arena.alloc(), text);
        try expect(m.has(.raw) and m.hasFeature("A"));
    }
}

test "frontmatter: anything not understood is an error" {
    var arena: Arena = .{};
    defer arena.state.deinit();
    const a = arena.alloc();
    try expectError(error.MissingFrontmatter, meta.parse(a, "1;"));
    try expectError(error.UnterminatedFrontmatter, meta.parse(a, "/*---\nflags: [raw]\n"));
    try expectError(error.UnknownFlag, meta.parse(a, "/*---\nflags: [onlyStrcit]\n---*/"));
    try expectError(error.UnknownPhase, meta.parse(a, "/*---\nnegative:\n  phase: early\n  type: SyntaxError\n---*/"));
    try expectError(error.IncompleteNegative, meta.parse(a, "/*---\nnegative:\n  phase: parse\n---*/"));
    try expectError(error.MalformedList, meta.parse(a, "/*---\nincludes: [a.js\n---*/"));
}

fn withFlags(flags: []const meta.Flag) meta.Meta {
    return .{ .flags = .initMany(flags), .start = 0, .end = 0 };
}

test "variants follow the strictness flags" {
    const cases = [_]struct { []const meta.Flag, []const plan.Variant }{
        .{ &.{}, &.{ .default, .strict } },
        .{ &.{ .async, .generated }, &.{ .default, .strict } },
        .{ &.{.onlyStrict}, &.{.strict} },
        .{ &.{.noStrict}, &.{.default} },
        .{ &.{.raw}, &.{.raw} },
        .{ &.{.module}, &.{.module} },
    };
    for (cases) |case| {
        const m = withFlags(case[0]);
        const v = plan.variants(&m);
        try std.testing.expectEqualSlices(plan.Variant, case[1], v.slice());
    }
}

test "harness files come in the specified order and never for raw files" {
    var arena: Arena = .{};
    defer arena.state.deinit();
    var m = withFlags(&.{.async});
    m.includes = &.{ "z.js", "a.js" };
    try expectList(&.{ "assert.js", "sta.js", "doneprintHandle.js", "z.js", "a.js" }, try plan.harnessFiles(arena.alloc(), &m));
    m = withFlags(&.{.raw});
    try expectList(&.{}, try plan.harnessFiles(arena.alloc(), &m));
}

test "the BigInt slice is chosen by path or by feature" {
    var m = withFlags(&.{});
    try expect(plan.selected(.bigint, "test/built-ins/BigInt/asIntN/a.js", &m));
    try expect(plan.selected(.bigint, "test/language/literals/bigint/a.js", &m));
    try expect(plan.selected(.bigint, "test/language/expressions/addition/bigint-x.js", &m));
    try expect(!plan.selected(.bigint, "test/language/statements/if/bigint-x.js", &m));
    try expect(!plan.selected(.bigint, "test/built-ins/Number/a.js", &m));
    m.features = &.{"BigInt"};
    try expect(plan.selected(.bigint, "test/built-ins/Number/a.js", &m));
    try expect(!plan.selected(.all, "test/intl402/a.js", &m));
    try expect(!plan.isTestFile("a/b_FIXTURE.js") and plan.isTestFile("a/b.js") and !plan.isTestFile("a/b.json"));
}

test "only missing host facilities make a file unsupported" {
    var arena: Arena = .{};
    defer arena.state.deinit();
    const a = arena.alloc();
    const path = "test/language/x.js";
    const plain = withFlags(&.{});
    const eval_source = "/*---\ninfo: $262.agent\n---*/\n// $262.agent\n$262.evalScript('1');";
    try expectEqual(null, try plan.unsupported(a, .v2, path, &plain, &.{eval_source}));
    try expectEqualStrings("the host cannot provide $262.evalScript", (try plan.unsupported(a, .v4, path, &plain, &.{eval_source})).?);
    try expectEqual(null, try plan.unsupported(a, .chrome, path, &plain, &.{ "x", "f($262.createRealm())" }));
    try expectEqualStrings("the host cannot provide $262.agent", (try plan.unsupported(a, .chrome, path, &plain, &.{ "x", "$262.agent.start('')" })).?);
    const module = withFlags(&.{.module});
    try expect(try plan.unsupported(a, .v2, path, &module, &.{}) != null);
    try expect(try plan.unsupported(a, .chrome, path, &module, &.{}) == null);
    const blocks = withFlags(&.{.CanBlockIsTrue});
    try expect(try plan.unsupported(a, .chrome, path, &blocks, &.{}) != null);
}

test "a file's own directive prologue is recognized" {
    const cases = [_]struct { []const u8, bool }{
        // The statement ends: semicolon, end of file, `}` or a line break.
        .{ "'use strict';", true },
        .{ "\"use strict\"", true },
        .{ "/* a */ // b\n'use strict';", true },
        .{ "#!shebang\n'use strict';", true },
        .{ "\u{feff}'use strict'\u{a0};", true },
        .{ "'use strict' /* c */ ; x", true },
        .{ "'use strict' }", true },
        .{ "'use strict'\nvar x;", true },
        .{ "'use strict'\r\nvar x;", true },
        .{ "'use strict'\u{2028}var x;", true },
        .{ "'use strict' // c\nvar x;", true },
        .{ "'use strict' /* \n */ var x;", true },
        .{ "'use strict'\n++x", true },
        .{ "'use strict'\n--x", true },
        .{ "'use strict'\n!x", true },
        .{ "'use strict'\ninner()", true },
        .{ "'use strict'\nin$()", true },
        .{ "'use strict'\n--> html comment\nx", true },
        .{ "'use strict'\n<!-- html comment\nx", true },
        // Later in the prologue.
        .{ "\"other\"; 'use strict'\nx", true },
        .{ "'a'\n'use strict'", true },
        .{ "'it\\'s'; 'use strict';", true },
        .{ "'a\\\r\nb'; 'use strict';", true },
        // One string literal is not the whole statement.
        .{ "'use strict' + x", false },
        .{ "'use strict'.length", false },
        .{ "'use strict', x;", false },
        .{ "'use strict' in x;", false },
        .{ "('use strict');", false },
        .{ "'use strict'\n+ x", false },
        .{ "'use strict'\n.length", false },
        .{ "'use strict'\n[0]", false },
        .{ "'use strict'\n(0)", false },
        .{ "'use strict'\n`t`", false },
        .{ "'use strict'\n/ 2", false },
        .{ "'use strict'\n!= x", false },
        .{ "'use strict'\n= x", false },
        .{ "'use strict'\n? 1 : 2", false },
        .{ "'use strict'\nin x", false },
        .{ "'use strict'\ninstanceof x", false },
        .{ "'use strict' // c\n// d\n.length", false },
        .{ "'use strict' var x;", false },
        .{ "'a' + 'b'; 'use strict';", false },
        .{ "'a'\n+ 'b'; 'use strict';", false },
        // Escaped or otherwise different text.
        .{ "'use\\u0020strict';", false },
        .{ "'use str\\\nict';", false },
        .{ "'\\x75se strict';", false },
        .{ "'use  strict';", false },
        .{ "'Use strict';", false },
        // Not in the prologue, or not a string at all.
        .{ "x; 'use strict';", false },
        .{ "; 'use strict';", false },
        .{ "// 'use strict'", false },
        .{ "'use strict", false },
        .{ "'use strict\n'", false },
        .{ "`use strict`;", false },
        .{ "", false },
    };
    for (cases) |case| expectEqual(case[1], plan.hasStrictDirective(case[0])) catch |err| {
        std.debug.print("source: {s}\n", .{case[0]});
        return err;
    };
}

fn judged(arena: std.mem.Allocator, m: meta.Meta, response: wire.Response) !judge.Outcome {
    const v = try judge.judge(arena, &m, .{ .response = response });
    try expect((v.outcome == .pass) == (v.reason.len == 0));
    return v.outcome;
}

fn threw(stage: wire.Stage, name: ?[]const u8) wire.Response {
    return .{ .result = .{ .thrown = .{ .stage = stage, .type = name } } };
}

test "judging: ordinary files" {
    var arena: Arena = .{};
    defer arena.state.deinit();
    const a = arena.alloc();
    const m = withFlags(&.{});
    try expectEqual(.pass, try judged(a, m, .{ .result = .completed }));
    try expectEqual(.fail, try judged(a, m, threw(.runtime, "Test262Error")));
    try expectEqual(.fail, try judged(a, m, threw(.runtime, null)));
    // An engine that cannot parse a valid file fails it.
    try expectEqual(.fail, try judged(a, m, threw(.parse, "SyntaxError")));
    try expectEqual(.fail, try judged(a, m, .{ .result = .{ .refused = .{ .stage = .parse, .reason = "UnsupportedSyntax" } } }));
    try expectEqual(.timeout, (try judge.judge(a, &m, .{ .timeout = "t" })).outcome);
    try expectEqual(.crash, (try judge.judge(a, &m, .{ .crash = "c" })).outcome);
    try expectEqual(.unsupported, (try judge.judge(a, &m, .{ .unsupported = "u" })).outcome);
}

test "judging: negative files need the right phase and the right type" {
    var arena: Arena = .{};
    defer arena.state.deinit();
    const a = arena.alloc();
    var m = withFlags(&.{});
    m.negative = .{ .phase = .parse, .type = "SyntaxError" };
    try expectEqual(.pass, try judged(a, m, threw(.parse, "SyntaxError")));
    try expectEqual(.fail, try judged(a, m, threw(.runtime, "SyntaxError")));
    try expectEqual(.fail, try judged(a, m, threw(.resolution, "SyntaxError")));
    try expectEqual(.fail, try judged(a, m, threw(.harness, "SyntaxError")));
    try expectEqual(.fail, try judged(a, m, threw(.parse, "ReferenceError")));
    try expectEqual(.fail, try judged(a, m, .{ .result = .completed }));
    try expectEqual(.fail, try judged(a, m, .{ .result = .{ .refused = .{ .stage = .parse, .reason = "UnsupportedSyntax" } } }));
    m.negative = .{ .phase = .runtime, .type = "Test262Error" };
    try expectEqual(.pass, try judged(a, m, threw(.runtime, "Test262Error")));
    try expectEqual(.fail, try judged(a, m, threw(.runtime, "TypeError")));
    try expectEqual(.unsupported, try judged(a, m, threw(.runtime, null)));
}

test "judging: async files pass only on the completion message" {
    var arena: Arena = .{};
    defer arena.state.deinit();
    const a = arena.alloc();
    const m = withFlags(&.{.async});
    const done = "Test262:AsyncTestComplete";
    const bad = "Test262:AsyncTestFailure:Test262Error: no";
    try expectEqual(.pass, try judged(a, m, .{ .result = .completed, .prints = &.{ "note", done } }));
    try expectEqual(.fail, try judged(a, m, .{ .result = .completed }));
    try expectEqual(.fail, try judged(a, m, .{ .result = .completed, .prints = &.{"note"} }));
    try expectEqual(.fail, try judged(a, m, .{ .result = .completed, .prints = &.{ done, bad } }));
    var late = threw(.runtime, "TypeError");
    late.prints = &.{done};
    try expectEqual(.fail, try judged(a, m, late));
}

test "only the clean pinned checkout is accepted" {
    const pinned = test262.checkout.pinned_commit;
    try test262.checkout.verify(pinned ++ "\n", "");
    try expectError(error.WrongCommit, test262.checkout.verify(&@as([40]u8, @splat('0')), ""));
    try expectError(error.WrongCommit, test262.checkout.verify(pinned[0..12], ""));
    try expectError(error.ModifiedCheckout, test262.checkout.verify(pinned, " M harness/assert.js\n"));
}

test "every file of the pinned tree must be present and unchanged" {
    var arena: Arena = .{};
    defer arena.state.deinit();
    const a = arena.alloc();
    // `git hash-object` of "hello\n".
    const blob = "ce013625030ba8dba906f756967f9e9ca394464a";
    const entries = try test262.checkout.parseTree(a, "100644 blob " ++ blob ++ "\ttest/a b.js\x00100644 blob " ++ blob ++ "\tharness/x.js\x00");
    try expectEqual(2, entries.len);
    try expectEqualStrings("test/a b.js", entries[0].path);
    try expectEqualStrings("harness/x.js", entries[1].path);
    try entries[0].verify("hello\n");
    try expectError(error.MissingFile, entries[0].verify(null));
    try expectError(error.ModifiedFile, entries[0].verify("hello\r\n"));
    try expectError(error.MalformedTree, test262.checkout.parseTree(a, "120000 blob " ++ blob ++ "\tlink\x00"));
    try expectError(error.MalformedTree, test262.checkout.parseTree(a, "100644 blob ce01"));
}

fn record(path: []const u8, variant: plan.Variant, v4: judge.Outcome, v2: judge.Outcome, chrome: judge.Outcome) report.Record {
    return .{ .path = path, .variant = variant, .verdicts = .init(.{
        .v4 = .{ .outcome = v4, .reason = "r" },
        .v2 = .{ .outcome = v2 },
        .chrome = .{ .outcome = chrome },
    }) };
}

test "report: order, line format, counts and hash" {
    var arena: Arena = .{};
    defer arena.state.deinit();
    const a = arena.alloc();
    var records = [_]report.Record{
        record("b.js", .default, .fail, .pass, .pass),
        record("a.js", .strict, .fail, .pass, .pass),
        record("a.js", .default, .pass, .fail, .pass),
        record("c.js", .raw, .crash, .pass, .fail),
        record("d.js", .raw, .timeout, .unsupported, .unsupported),
    };
    std.mem.sort(report.Record, &records, {}, report.Record.lessThan);
    try expectEqualStrings("a.js", records[0].path);
    try expectEqual(plan.Variant.default, records[0].variant);
    try expectEqualStrings("b.js", records[2].path);

    var line: std.Io.Writer.Allocating = .init(a);
    try records[1].write(&line.writer);
    try expectEqualStrings(
        \\{"path":"a.js","variant":"strict","v4":{"outcome":"fail","reason":"r"},"v2":{"outcome":"pass","reason":""},"chrome":{"outcome":"pass","reason":""}}
        \\
    , line.written());

    const v2 = report.totals(&records, .v2);
    try expectEqual(3, v2.get(.pass));
    try expectEqual(1, v2.get(.unsupported));
    // a.js passes in its last variant only, so the file does not count as passed.
    try expectEqual(report.Files{ .total = 4, .passed = 2 }, report.files(&records, .v2));
    try expectEqual(report.Versus{ .both_pass = 2, .only_chrome = 1, .only_engine = 1, .neither = 1 }, report.Versus.of(&records, .v2));

    const before = try report.resultsHash(a, &records);
    try expectEqualStrings(&before, &try report.resultsHash(a, &records));
    records[3].verdicts.getPtr(.chrome).outcome = .pass;
    try expect(!std.mem.eql(u8, &before, &try report.resultsHash(a, &records)));
}

test "engine text is bounded, printable and valid UTF-8" {
    var arena: Arena = .{};
    defer arena.state.deinit();
    const a = arena.alloc();
    try expectEqualStrings("a b ? \u{e9}", try wire.clip(a, "a\nb \xff \u{e9}"));
    const long = try wire.clip(a, &@as([600]u8, @bitCast(@as([200][3]u8, @splat("\u{20ac}".*)))));
    try expect(long.len <= wire.max_text + 3 and std.unicode.utf8ValidateSlice(long));
    try expect(std.mem.endsWith(u8, long, "..."));
}

test "DevTools messages are split at NUL across reads" {
    var splitter: cdp.Splitter = .{ .gpa = std.testing.allocator };
    defer splitter.deinit();
    try splitter.push("{\"id\"");
    try expectEqual(null, splitter.next());
    try splitter.push(":1}\x00{}\x00{");
    try expectEqualStrings("{\"id\":1}", splitter.next().?);
    try expectEqualStrings("{}", splitter.next().?);
    try expectEqual(null, splitter.next());
    try splitter.push("}\x00");
    try expectEqualStrings("{}", splitter.next().?);
}

const PageFixture = struct {
    arena: std.mem.Allocator,
    page: cdp.Page = .{ .session = "S", .frame = "F" },

    fn accept(self: *PageFixture, message: []const u8) !cdp.Page.Event {
        return self.page.accept(self.arena, try std.json.parseFromSliceLeaky(std.json.Value, self.arena, message, .{}));
    }

    fn context(self: *PageFixture, comptime session: []const u8, comptime frame: []const u8, comptime id: []const u8) !void {
        _ = try self.accept("{\"method\":\"Runtime.executionContextCreated\",\"sessionId\":\"" ++ session ++
            "\",\"params\":{\"context\":{\"id\":" ++ id ++ ",\"auxData\":{\"isDefault\":true,\"frameId\":\"" ++ frame ++ "\"}}}}");
    }

    fn print(self: *PageFixture, comptime session: []const u8, comptime id: []const u8) !void {
        _ = try self.accept("{\"method\":\"Runtime.bindingCalled\",\"sessionId\":\"" ++ session ++
            "\",\"params\":{\"name\":\"__test262_print\",\"payload\":\"Test262:AsyncTestComplete\",\"executionContextId\":" ++ id ++ "}}");
    }
};

test "a completion message counts only from the current page" {
    var arena: Arena = .{};
    defer arena.state.deinit();
    var f: PageFixture = .{ .arena = arena.alloc() };
    // The previous page reports while its successor is still loading.
    try f.print("S", "4");
    try f.context("S", "F", "5");
    try f.print("S", "4");
    try f.print("other", "5");
    // A child frame's context does not replace the page's own.
    try f.context("S", "child", "6");
    try f.context("other", "F", "7");
    try f.print("S", "6");
    try expect(!f.page.finished);
    try expectEqual(0, f.page.prints.items.len);
    try f.print("S", "5");
    try expect(f.page.finished);
    try expectEqual(1, f.page.prints.items.len);
    _ = try f.accept("{\"method\":\"Runtime.executionContextsCleared\",\"sessionId\":\"S\",\"params\":{}}");
    try expectEqual(null, f.page.context);
}

test "load, module and crash events are tied to the current page" {
    var arena: Arena = .{};
    defer arena.state.deinit();
    var f: PageFixture = .{ .arena = arena.alloc() };
    _ = try f.accept("{\"method\":\"Page.lifecycleEvent\",\"sessionId\":\"S\",\"params\":{\"name\":\"load\",\"frameId\":\"child\",\"loaderId\":\"L1\"}}");
    _ = try f.accept("{\"method\":\"Page.lifecycleEvent\",\"sessionId\":\"S\",\"params\":{\"name\":\"init\",\"frameId\":\"F\",\"loaderId\":\"L2\"}}");
    try expectEqualStrings("", f.page.loaded);
    _ = try f.accept("{\"method\":\"Page.lifecycleEvent\",\"sessionId\":\"S\",\"params\":{\"name\":\"load\",\"frameId\":\"F\",\"loaderId\":\"L2\"}}");
    try expectEqualStrings("L2", f.page.loaded);

    try f.context("S", "F", "5");
    f.page.module_url = "u";
    _ = try f.accept("{\"method\":\"Debugger.scriptFailedToParse\",\"sessionId\":\"S\",\"params\":{\"url\":\"u\",\"executionContextId\":4}}");
    _ = try f.accept("{\"method\":\"Debugger.scriptFailedToParse\",\"sessionId\":\"S\",\"params\":{\"url\":\"v\",\"executionContextId\":5}}");
    try expect(!f.page.module_rejected);
    _ = try f.accept("{\"method\":\"Debugger.scriptFailedToParse\",\"sessionId\":\"S\",\"params\":{\"url\":\"u\",\"executionContextId\":5}}");
    try expect(f.page.module_rejected);

    try expect(try f.accept("{\"method\":\"Inspector.targetCrashed\",\"sessionId\":\"other\",\"params\":{}}") == .none);
    try expect(try f.accept("{\"method\":\"Inspector.targetCrashed\",\"sessionId\":\"S\",\"params\":{}}") == .crashed);
}

test "only the pinned Chrome version is accepted" {
    try expect(cdp.isPinned("HeadlessChrome/158.0.8127.107"));
    try expect(!cdp.isPinned("HeadlessChrome/158.0.8127.108"));
    try expect(!cdp.isPinned("158.0.8127.107"));
}

test "exceptions in Runtime replies" {
    var arena: Arena = .{};
    defer arena.state.deinit();
    const a = arena.alloc();
    const Case = struct { []const u8, ?cdp.Exception };
    for ([_]Case{
        .{ "{\"result\":{}}", null },
        .{
            \\{"exceptionDetails":{"text":"Uncaught","exception":{"type":"object","className":"TypeError","description":"TypeError: no\n    at x.js:1:1"}}}
            ,
            .{ .type = "TypeError", .message = "no", .has_frame = true },
        },
        .{
            \\{"exceptionDetails":{"text":"Uncaught","exception":{"type":"string","value":"plain"}}}
            ,
            .{ .type = "string", .message = "plain", .has_frame = false },
        },
    }) |case| {
        const got = cdp.exception(try std.json.parseFromSliceLeaky(std.json.Value, a, case[0], .{}));
        if (case[1]) |want| {
            try expectEqualStrings(want.type, got.?.type);
            try expectEqualStrings(want.message, got.?.message);
            try expectEqual(want.has_frame, got.?.has_frame);
        } else try expectEqual(null, got);
    }
}
